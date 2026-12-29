import Foundation
import Observation
import SwiftUI
#if canImport(Vision)
import Vision
#endif
import UserNotifications
import WidgetKit
import Security
import EventKit
import PaketKern
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Zustand der App: Zugang, Sendungen (aus Home Assistant und direkt verfolgt), Aktionen. Gemeinsam für iPhone und Mac.
@MainActor
@Observable
final class Kern {
    static let shared = Kern()

    /// Testlauf für die Bildschirmfotos (GitHub Actions): `--vorschau` mit PB_ADRESSE, PB_TOKEN
    let vorschau = CommandLine.arguments.contains("--vorschau")
    let einstellungen: Einstellungen
    /// Stand aus Home Assistant
    private(set) var daten: Uebersicht?
    /// Direkt verfolgte Sendungen, Notizen
    private(set) var direkt = DirektListe.laden()
    /// Archiv: Zugestellte nach x Tagen und von Hand Weggelegte (auf dem Gerät)
    private(set) var archiv = Archiv.laden()
    /// Besitzer für Sendungen, die nicht aus dem Paket Tracker kommen (Sendungs-ID → person.… bzw. „all“) – nur auf diesem Gerät
    private(set) var besitzerLokal: [String: String] = UserDefaults.standard.dictionary(forKey: "besitzerLokal") as? [String: String] ?? [:]
    var archivOffen = false
    /// Mehrfachauswahl (Mac: ⌘/⇧-Klick; iPhone/iPad: „Auswählen“)
    var mehrfach: Set<String> = []
    var auswahlModus = false
    /// Neuer Absender für diesen Brief (Blatt mit Name und Kategorie)
    var absenderNeu: Brief?
    /// Brief-ID → Ergebnis der Absender-Erkennung (nur auf dem Gerät)
    private(set) var erkennungen: [String: AbsenderErgebnis] = [:]
    /// Erkannte Zeilen je Brief (für neue Regeln noch einmal auswerten) und gesehene Empfänger-PLZ (eigene PLZ lernen)
    @ObservationIgnored private var zeilen: [String: [TextZeile]] = [:]
    @ObservationIgnored private var plzZaehler: [String: Int] = [:]
    /// Gelernte Absender-Regeln (über Home Assistant mit den anderen Geräten abgeglichen; gelöschte bleiben als „gelöscht“)
    private(set) var regeln: [AbsenderRegel] = Speicher.lesen("regeln.json") ?? []
    var aktiveRegeln: [AbsenderRegel] { regeln.filter { !$0.geloescht && !$0.istNie } }
    /// Texte, die nie Absender sind
    var nieRegeln: [AbsenderRegel] { regeln.filter { !$0.geloescht && $0.istNie } }
    private(set) var laedt = false
    private(set) var fehler = ""
    /// Fehler der Anbieter beim letzten direkten Abruf (Anbieter → Text)
    private(set) var anbieterFehler: [String: String] = [:]
    /// Mehr von DHL mit der Postleitzahl (Sendungsnummer → Absender, Empfänger, Orte)
    private(set) var mehr: [String: DHLMitPLZ.Mehr] = [:]
    @ObservationIgnored private var mehrZeit: [String: Date] = [:]
    /// Amazon-Konto: letzter Stand („Zuletzt geholt 10:44“ oder Fehler) und wann zuletzt nachgesehen
    private(set) var amazonStand = ""
    @ObservationIgnored private var amazonZeit = Date.distantPast
    /// Die Anmeldeseite ist offen: dann nicht im Hintergrund abfragen – jede Abfrage ohne Anmeldung startet bei Amazon eine
    /// neue Anmeldung und macht den gerade geschickten Zwei-Schritt-Code ungültig
    @ObservationIgnored var amazonAnmeldungOffen = false
    /// Kurze Meldung (z. B. „Hinzugefügt“ oder ein Fehler bei einer Aktion)
    var meldung = ""
    /// Gewählte Sendung (Liste → Detail; auch aus Widgets und Mitteilungen)
    var auswahl: String?
    var hinzufuegenOffen = false
    /// Vorgabe fürs Hinzufügen (aus Teilen-Menü, Scanner, Ziehen auf den Mac)
    var hinzufuegenNummer = ""
    var einstellungenOffen = false
    var statistikOffen = false
    /// Wird nach jedem Laden aufgerufen (iPhone: Live-Aktivitäten, Uhr)
    @ObservationIgnored var nachLaden: (Kern) -> Void = { _ in }

    var ha: HomeAssistant {
        var h = HomeAssistant(adresse: einstellungen.adresse, token: einstellungen.token, konto: einstellungen.konto)
        h.paketQuelle = einstellungen.paketQuelle
        return h
    }
    var verfolgung: Verfolgung { Verfolgung(schluessel: einstellungen.schluessel) }
    /// Alle Sendungen: aus Home Assistant und direkt verfolgt (gleiche Nummer nur einmal)
    var alle: [Sendung] {
        zusammenfuehren(ha: daten?.sendungen ?? [], direkt: direkt.sendungen).map { s in
            guard s.besitzer.isEmpty, let b = besitzerLokal[s.id] else { return s }
            var x = s; x.besitzer = b; return x
        }
    }
    /// Was in der Liste steht: ohne Archiviertes
    var ohneArchiv: [Sendung] { alle.filter { !archiv.enthaelt($0) } }
    /// Personen aus Home Assistant (Paket Tracker) für „Für wen?“
    var personen: [Person] { daten?.personen ?? [] }
    /// Mit „Nur meine“: Pakete anderer Personen ausblenden (für alle bzw. ohne Besitzer bleiben sichtbar)
    var sichtbar: [Sendung] {
        let ich = einstellungen.meinePerson
        guard einstellungen.nurMeine, !ich.isEmpty else { return ohneArchiv }
        return ohneArchiv.filter { $0.besitzer.isEmpty || $0.besitzer == "all" || $0.besitzer == ich }
    }
    // Zugestellte bleiben stehen, bis sie (nach den eingestellten Tagen oder von Hand) ins Archiv wandern
    var gruppen: Gruppen { Gruppen(sichtbar, tage: 3650) }
    /// Angekündigte Briefe (nur mit Home Assistant)
    /// Briefe – ohne Absender aus der Mail mit dem vom Umschlag erkannten
    var alleBriefe: [Brief] {
        let erkannt = erkannteAbsender, e = erkennungen, nie = nieRegeln
        return (daten?.briefe ?? []).map { brief in
            var b = brief
            if AbsenderErkennung.ausgeschlossen(b.absender, nie) { b.absender = "" }
            var x = b
            if let r = e[b.id], r.quelle == "hand" || (b.absender.isEmpty && r.sicher) { x.absender = r.name }
            else if b.absender.isEmpty, let a = erkannt[b.id], !AbsenderErkennung.ausgeschlossen(a, nie) { x.absender = a }
            return x
        }
    }
    /// Briefe in der Liste: ohne Archivierte
    var briefe: [Brief] { alleBriefe.filter { !archiv.enthaelt($0) } }
    /// Titel mit „vermutlich: …“, wenn die Erkennung unsicher ist
    func briefTitel(_ b: Brief) -> String {
        if !b.absender.isEmpty { return b.absender }
        if let e = erkennungen[b.id], !e.name.isEmpty { return T("vermutlich: %1", e.name) }
        if einstellungen.werbungKennzeichnen && erkennungen[b.id]?.werbung == true { return T("Werbung") }
        return b.titel
    }
    /// Kategorie (aus der Erkennung, sonst aus dem Absender)
    func briefKategorie(_ b: Brief) -> BriefKategorie? {
        // Der angezeigte Name kann aus Home Assistant kommen und von der Erkennung hier abweichen – dann zählt der Name
        let quelle = erkennungen[b.id]?.quelle
        if quelle != "hand", quelle != "regel", let k = BriefKategorie.aus(b.absender) { return k }
        if let e = erkennungen[b.id], !e.name.isEmpty || e.werbung { return e.werbung && einstellungen.werbungKennzeichnen && e.kategorie == .sonstiges ? .werbung : e.kategorie }
        return BriefKategorie.aus(b.absender)
    }
    func istWerbung(_ b: Brief) -> Bool { einstellungen.werbungKennzeichnen && erkennungen[b.id]?.werbung == true }
    /// Für „Absender zuordnen“: gelernte und schon gesehene Absender
    var bekannteAbsender: [String] {
        var namen: [String] = []
        for n in aktiveRegeln.map(\.name) + alleBriefe.map(\.absender) + archiv.briefe.map(\.absender)
        where !n.isEmpty && !namen.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { namen.append(n) }
        return Array(namen.prefix(12))
    }
    /// Eigene PLZ: aus den Einstellungen und gelernt (≥ 3 Briefe mit dieser PLZ im Empfängerfeld)
    var eigenePLZ: Set<String> {
        var p = Set(plzZaehler.filter { $0.value >= 3 }.map(\.key))
        if einstellungen.plz.count == 5 { p.insert(einstellungen.plz) }
        return p
    }
    /// Gewählt: mehrere oder die eine
    var gewaehlt: Set<String> { auswahlModus || mehrfach.count > 1 ? mehrfach : Set([auswahl].compactMap { $0 }) }
    /// Brief-ID → vom Umschlagbild gelesener Absender (auf dem Gerät gemerkt)
    private(set) var erkannteAbsender: [String: String] = UserDefaults.standard.dictionary(forKey: "erkannteAbsender") as? [String: String] ?? [:]
    /// Briefe, die schon gescannt in Paperless liegen (von Hand abgehakt)
    // shortcut: nur auf diesem Gerät, Abgleich braucht ein Feld in der Integration
    private(set) var gescannt: [String] = UserDefaults.standard.stringArray(forKey: "gescannt") ?? []
    func gescanntSetzen(_ b: Brief, _ ja: Bool) {
        gescannt = Array(((ja ? [b.id] : []) + gescannt.filter { $0 != b.id }).prefix(2000))
        UserDefaults.standard.set(gescannt, forKey: "gescannt")
    }
    var briefGruppen: BriefGruppen { BriefGruppen(briefe) }
    func brief(_ id: String?) -> Brief? { alleBriefe.first { $0.id == id } ?? archiv.briefe.first { $0.id == id } }
    var mehrereKonten: Bool { daten?.mehrereKonten ?? false }
    /// Ist überhaupt etwas eingerichtet (Home Assistant oder direkt verfolgen)?
    var bereit: Bool { einstellungen.eingerichtet || !direkt.sendungen.isEmpty || einstellungen.direktModus }

    func sendung(_ id: String?) -> Sendung? { alle.first { $0.id == id } }
    func notiz(_ id: String) -> String { direkt.notizen[id] ?? "" }

    private init() {
        Sprache.laden()
        einstellungen = Einstellungen(vorschau: vorschau)
        if vorschau {
            let env = ProcessInfo.processInfo.environment
            einstellungen.adresse = env["PB_ADRESSE"] ?? "http://127.0.0.1:8123"
            einstellungen.token = env["PB_TOKEN"] ?? "test-token"
            direkt = DirektListe()
            var d = DirektListe()
            var s = d.hinzufuegen(nummer: "1Z999AA10123456784", dienst: "ups", name: "Rücksendung Jacke", ruecksendung: true)
            var spur = Spur()
            spur.stand = "unterwegs"; spur.quelle = "UPS"; spur.erwartet = Texte.isoTag(Date().addingTimeInterval(3 * 86400))
            spur.ereignisse = [Ereignis(zeit: Date().addingTimeInterval(-7200), text: "Abholung erfolgt", ort: "Hamburg")]
            s.uebernehmen(spur)
            d.sendungen[0] = s
            d.notizen[s.id] = "Etikett liegt im Flur"
            direkt = d
        } else {
            daten = Ablage.lesen()
            if let e: ErkennungsSpeicher = Speicher.lesen("erkennung.json") { erkennungen = e.ergebnisse; zeilen = e.zeilen; plzZaehler = e.plz }
            // Erkennung wurde verbessert (3.4.2): gespeicherte Zeilen einmal neu auswerten
            if UserDefaults.standard.integer(forKey: "erkennungStand") < 1 {
                neuBewerten()
                Speicher.schreiben(ErkennungsSpeicher(ergebnisse: erkennungen, zeilen: zeilen, plz: plzZaehler), "erkennung.json")
                UserDefaults.standard.set(1, forKey: "erkennungStand")
            }
        }
    }

    /// Neu laden (Home Assistant und direkt verfolgte); meldet neue Stände und schreibt den Stand für die Widgets
    /// hintergrund: vom Hintergrundabruf (iOS gibt ~30 s) – kürzere Fristen, ohne Texterkennung auf Umschlägen
    func laden(still: Bool = false, hintergrund: Bool = false) async {
        if !still { laedt = true }
        defer { laedt = false }
        let vorher = alle
        let vorherBriefe = Set(briefe.map(\.id))
        let ersterAbruf = daten == nil
        if einstellungen.eingerichtet {
            do {
                daten = try await ha.laden(zeit: hintergrund ? 10 : 20)
                fehler = ""
            } catch let e as HAFehler {
                fehler = e.text
            } catch {
                fehler = error.localizedDescription
            }
        } else {
            fehler = ""
        }
        if !vorschau { await ablageAbgleichen() }
        if !vorschau {
            // Kopie abfragen, danach in den dann aktuellen Stand übernehmen (Hinzufügen/Entfernen während des Abrufs geht nicht verloren)
            var liste = direkt
            let vorherIds = Set(liste.sendungen.map(\.id))
            // Sendungen aus Home Assistant ohne Verlauf selbst mitverfolgen (z. B. DHL ohne Schlüssel in Home Assistant)
            for s in (daten?.sendungen ?? []).prefix(30) where s.ereignisse.isEmpty && !s.fertig && !s.nummer.isEmpty && !Dienst.istBestellnummer(s.nummer) && !archiv.enthaelt(s)
                && !liste.sendungen.contains(where: { $0.nummer == s.nummer.uppercased() }) && !verfolgung.moeglich(s.dienst).isEmpty {
                liste.hinzufuegen(nummer: s.nummer, dienst: s.dienst, name: s.name.isEmpty ? s.absender : s.name, ruecksendung: s.ruecksendung)
            }
            await amazonHolen(in: &liste)
            if !liste.sendungen.isEmpty {
                let ohne = Set(liste.sendungen.filter { archiv.enthaelt($0) }.map(\.id))
                _ = await liste.aktualisieren(verfolgung, ohne: ohne)
            }
            direkt = direkt.mitStaenden(von: liste, vorher: vorherIds)
            direkt.speichern()
            await abgleichen()
        }
        if einstellungen.mitteilungen && !vorher.isEmpty { await melden(alt: vorher, neu: ohneArchiv) }
        if einstellungen.mitteilungen && !ersterAbruf { await briefeMelden(neu: briefGruppen.heute.filter { !vorherBriefe.contains($0.id) }) }
        Umschlaege.aufraeumen(behalten: Set(alleBriefe.map(\.id)).union(archiv.briefe.map(\.id)))
        if einstellungen.rueckgabeErinnern && !vorschau { await rueckgabenErinnern() }
        if einstellungen.mitteilungen && !vorschau { await hinweiseMelden() }
        if !vorschau && !hintergrund { await absenderErkennen() }
        widgetsSchreiben()
        nachLaden(self)
    }

    /// Bestellungen aus dem Amazon-Konto (höchstens alle 10 Minuten; [sofort] nach der Anmeldung oder „Jetzt holen“)
    private func amazonHolen(in liste: inout DirektListe, sofort: Bool = false) async {
        guard einstellungen.amazon, !amazonAnmeldungOffen, sofort || Date().timeIntervalSince(amazonZeit) > 600 else { return }
        #if os(iOS)
        // im Hintergrund (Abruf per Hintergrundaufgabe) laden Web-Ansichten nicht zuverlässig
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        amazonZeit = Date()
        switch await AmazonKonto().holen() {
        case .ok(let l):
            // archivierte und von Hand gelöschte Bestellungen nicht wieder anlegen
            let ohne = archiv.nummern.union(liste.sendungen.filter { archiv.enthaelt($0) }.map(\.nummer)).union(Self.amazonEntfernt)
            Amazon.uebernehmen(l, in: &liste, ohne: ohne)
            amazonStand = T("Zuletzt geholt: %1", Date().formatted(date: .omitted, time: .shortened))
        case .abgemeldet:
            // nicht weiter im Hintergrund an der Anmeldeseite rütteln – erst wieder nach einer neuen Anmeldung
            einstellungen.amazon = false
            amazonStand = T("Abgemeldet – bitte neu anmelden.")
        case .fehler: amazonStand = T("Amazon war nicht erreichbar.")
        }
    }

    /// Ist gerade etwas unterwegs (dann öfter im Hintergrund nachsehen)?
    var etwasUnterwegs: Bool { ohneArchiv.contains { !$0.fertig && $0.stand != "abholbereit" } }

    /// Pakete mit Live-Aktivität (gemeinsam für App und Detail-Schalter)
    var livePakete: [Sendung] {
        let e = einstellungen
        return LiveAuswahl.auswahl(heute: gruppen.heute, alle: ohneArchiv, modus: e.liveModus, an: e.liveAn, aus: e.liveAus)
    }

    /// Je Paket: Live-Aktivität an/aus (überstimmt den Modus) und gleich abgleichen
    func liveSetzen(_ s: Sendung, _ an: Bool) {
        let e = einstellungen
        // nur IDs behalten, die es noch gibt
        let da = Set(alle.map(\.id))
        e.liveAn = e.liveAn.intersection(da); e.liveAus = e.liveAus.intersection(da)
        if an { e.liveAus.remove(s.id); e.liveAn.insert(s.id) } else { e.liveAn.remove(s.id); e.liveAus.insert(s.id) }
        nachLaden(self)
    }

    /// Von Hand gelöschte Amazon-Bestellungen (Bestellnummern, die letzten 100)
    static var amazonEntfernt: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "amazonEntfernt") ?? []) }
    private static func amazonEntfernen(_ nummer: String) {
        let l = (UserDefaults.standard.stringArray(forKey: "amazonEntfernt") ?? []).filter { $0 != nummer } + [nummer]
        UserDefaults.standard.set(Array(l.suffix(100)), forKey: "amazonEntfernt")
    }

    /// Nach der Anmeldung oder auf Knopfdruck gleich holen
    func amazonJetzt() async {
        amazonZeit = .distantPast
        await laden()
    }

    /// Eigene Sendungen samt Stand an Home Assistant geben – so tauchen sie auf den anderen Geräten (Linux, Mac, iPhone) auf
    private func abgleichen() async {
        guard einstellungen.eingerichtet, einstellungen.auchInHA, let ha = daten?.sendungen else { return }
        var gesendet = UserDefaults.standard.dictionary(forKey: "abgleichGesendet") as? [String: String] ?? [:]
        let offen = Abgleich.offen(ha: ha, direkt: direkt.sendungen, gesendet: gesendet)
        guard !offen.isEmpty else { return }
        let verbindung = self.ha
        for d in offen.prefix(20) {
            gesendet[d.nummer] = d.signatur
            _ = try? await verbindung.hinzufuegen(nummer: d.nummer, dienst: d.dienst, name: d.name.isEmpty ? d.absender : d.name, standInfo: d.standInfo)
        }
        // nur Nummern behalten, die es noch gibt
        let nummern = Set(direkt.sendungen.map(\.nummer))
        UserDefaults.standard.set(gesendet.filter { nummern.contains($0.key) }, forKey: "abgleichGesendet")
        if let neu = try? await verbindung.laden() { daten = neu }
    }

    /// Stand für Widgets (App-Gruppe bzw. Ersatzweg) und Neuzeichnen
    func widgetsSchreiben() {
        var u = daten ?? Uebersicht()
        u.sendungen = ohneArchiv
        u.briefe = briefe
        u.geholt = Date()
        Ablage.schreiben(u)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Eine Aktion ausführen, danach neu laden; Fehler als Meldung
    private func aktion(erfolg: String = "", _ arbeit: @escaping () async throws -> Void) async -> Bool {
        do {
            try await arbeit()
            if !erfolg.isEmpty { meldung = erfolg }
            await laden(still: true)
            return true
        } catch let e as HAFehler {
            meldung = e.text
        } catch {
            meldung = error.localizedDescription
        }
        return false
    }

    /// Sendung verfolgen: auf dem Gerät (direkt) und – wenn eingerichtet – auch in Home Assistant
    func hinzufuegen(nummer: String, dienst: String, name: String, ruecksendung: Bool = false) async -> Bool {
        var liste = direkt
        let neu = liste.hinzufuegen(nummer: nummer, dienst: dienst, name: name, ruecksendung: ruecksendung)
        direkt = liste
        liste.speichern()
        auswahl = neu.id
        if einstellungen.eingerichtet && einstellungen.auchInHA {
            let ha = ha
            // Home Assistant kennt die Nummer dann auch (Widgets, andere Geräte, Mitteilungen)
            _ = await aktion(erfolg: T("Hinzugefügt")) { try await ha.hinzufuegen(nummer: nummer, dienst: dienst, name: name) }
        } else {
            meldung = T("Hinzugefügt")
            await laden(still: true)
        }
        return true
    }

    /// Sofort einmal abfragen (beim Öffnen einer direkt verfolgten Sendung)
    func jetztAbfragen(_ s: Sendung) async {
        guard s.quelle == "direkt" || s.ereignisse.isEmpty, !s.nummer.isEmpty else { return }
        let (spur, f) = await verfolgung.abfragen(s.nummer, dienst: s.dienst)
        anbieterFehler = f.mapValues(Self.fehlerText)
        guard let spur, var liste = Optional(direkt) else {
            if f.isEmpty && verfolgung.moeglich(s.dienst).isEmpty { anbieterFehler["–"] = T("Kein Anbieter für %1 eingerichtet.", s.dienstName) }
            return
        }
        if let i = liste.sendungen.firstIndex(where: { $0.nummer == s.nummer }) {
            liste.sendungen[i].uebernehmen(spur)
        } else {
            // Sendung aus Home Assistant ohne Verlauf: direkt mitverfolgen
            var n = liste.hinzufuegen(nummer: s.nummer, dienst: s.dienst, name: s.name)
            n.uebernehmen(spur)
            liste.sendungen[0] = n
        }
        direkt = liste
        liste.speichern()
        widgetsSchreiben()
    }

    /// Notiz merken und – bei Sendungen aus Home Assistant – mit allen Geräten im Haushalt teilen (Integration ≥ 1.9)
    func notizTeilen(_ s: Sendung, _ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notizSetzen(s.id, t)
        guard s.quelle == "ha", einstellungen.eingerichtet, t != s.notiz, !vorschau else { return }
        do {
            try await ha.notiz(s.id, t)
            await laden()
        } catch {
            meldung = T("Notiz nur auf diesem Gerät – zum Teilen die Integration auf 1.9 aktualisieren.")
        }
    }

    /// DHL mit Postleitzahl fragen (höchstens alle 10 Minuten je Sendung); Gemerktes gleich zeigen
    func mehrLaden(_ s: Sendung) async {
        guard s.dienst == "dhl", !s.nummer.isEmpty, !vorschau else { return }
        if mehr[s.nummer] == nil, let g = DHLMitPLZ.gemerkt(s.nummer) { mehr[s.nummer] = g }
        let plz = einstellungen.plz
        // am Zustelltag mit Live-Verfolgung alle 2 Minuten, sonst höchstens alle 10
        let abstand: TimeInterval = (mehr[s.nummer]?.live.isEmpty == false || s.stand == "heute") ? 110 : 600
        guard plz.count == 5, Date().timeIntervalSince(mehrZeit[s.nummer] ?? .distantPast) > abstand else { return }
        mehrZeit[s.nummer] = Date()
        let dhl = DHLMitPLZ()
        if let m = await dhl.abfragen(nummer: s.nummer, plz: plz) { mehr[s.nummer] = m }
    }

    static func fehlerText(_ f: AnbieterFehler) -> String {
        switch f {
        case .keinSchluessel: T("kein Schlüssel")
        case .unbekannt: T("kennt die Nummer (noch) nicht")
        case .abgelehnt: T("Schlüssel abgelehnt")
        case .kontingent: T("Kontingent aufgebraucht")
        case .netz: T("nicht erreichbar")
        case .antwort(let t): T("unerwartete Antwort (%1)", t)
        }
    }

    func entfernen(_ s: Sendung) async {
        if auswahl == s.id { auswahl = nil }
        var liste = direkt
        let nummer = s.nummer
        // Bestellungen ohne Sendungsnummer nie über die (leere) Nummer zuordnen – sonst trifft es ein anderes Paket
        let gleich: (Sendung) -> Bool = { $0.id == s.id || (!nummer.isEmpty && $0.nummer == nummer) }
        if s.dienst == "amazon" && Dienst.istBestellnummer(nummer) { Self.amazonEntfernen(nummer) }
        liste.sendungen.removeAll(where: gleich)
        direkt = liste
        liste.speichern()
        if s.quelle == "ha" || daten?.sendungen.contains(where: { gleich($0) && $0.manuell }) == true {
            let ha = ha
            let id = daten?.sendungen.first(where: { $0.id == s.id })?.id ?? daten?.sendungen.first(where: gleich)?.id ?? s.id
            _ = await aktion { try await ha.entfernen(id) }
        } else {
            widgetsSchreiben()
        }
    }

    func umbenennen(_ s: Sendung, _ name: String) async {
        var liste = direkt
        for i in liste.sendungen.indices where liste.sendungen[i].id == s.id || (!s.nummer.isEmpty && liste.sendungen[i].nummer == s.nummer) {
            liste.sendungen[i].name = name
        }
        direkt = liste
        liste.speichern()
        if s.quelle == "ha" {
            let ha = ha
            _ = await aktion { try await ha.umbenennen(s.id, name) }
        } else {
            widgetsSchreiben()
        }
    }

    // MARK: Paket Tracker: Besitzer, Geschenk, Sendungsnummer einer Bestellung

    func besitzerSetzen(_ s: Sendung, _ person: String) async {
        // nicht aus dem Paket Tracker (direkt verfolgt, Briefankündigung): nur auf diesem Gerät merken
        guard PaketTracker.nummer(s.id) != nil, einstellungen.eingerichtet else {
            besitzerLokal[s.id] = person.isEmpty ? nil : person
            UserDefaults.standard.set(besitzerLokal, forKey: "besitzerLokal")
            meldung = T("Gespeichert.")
            widgetsSchreiben()
            return
        }
        let ha = ha
        _ = await aktion(erfolg: T("Gespeichert.")) { try await ha.besitzerSetzen(s.id, person: person) }
    }

    // MARK: Archiv (Pakete und Briefe; Stand über Home Assistant auf allen Geräten)

    /// Abgleich mit Home Assistant (ab Integration 1.11): erst übernehmen, dann automatisch archivieren, dann Neues schicken
    private func ablageAbgleichen() async {
        guard einstellungen.eingerichtet else { archivieren(); return }
        let ha = ha
        guard let server = try? await ha.ablage() else { archivieren(); return } // ältere Integration: nur auf diesem Gerät
        var a = archiv
        _ = a.abgleichen(mit: server.archiv)
        archiv = a
        let (r, sendenR) = RegelAbgleich.abgleichen(lokal: regeln, server: server.regeln)
        if r != regeln { regeln = r; Speicher.schreiben(r, "regeln.json") }
        archivieren()
        let sendenA = archiv.staende.filter { id, st in (server.archiv[id]?.zeit ?? .distantPast) < st.zeit }
        if !sendenA.isEmpty || !sendenR.isEmpty { _ = try? await ha.ablageSenden(archiv: sendenA, regeln: sendenR) }
    }

    /// Zugestellte Pakete und Briefe nach den eingestellten Tagen ins Archiv (abschaltbar); auf anderen Geräten Archiviertes nachziehen
    func archivieren() {
        var a = archiv
        let vorher = a
        if einstellungen.autoArchiv && !vorschau {
            let neu = a.automatisch(alle, briefe: alleBriefe, tage: einstellungen.tageZugestellt)
            if neu > 0 { paketTrackerErhalten(alle.filter { a.enthaelt($0) && !vorher.enthaelt($0) }) }
        }
        a.nachziehen(alle, briefe: alleBriefe)
        if a != vorher { archiv = a; a.speichern() }
    }

    /// Paket Tracker fragt selbst ab: Zugestellte beim Archivieren dort auf „erhalten“ setzen (dann fragt er nicht mehr)
    private func paketTrackerErhalten(_ liste: [Sendung]) {
        let ziel = liste.filter { PaketTracker.nummer($0.id) != nil && $0.stand == "zugestellt" && !$0.erledigt }
        guard !ziel.isEmpty, einstellungen.eingerichtet, !vorschau else { return }
        let ha = ha
        Task { for s in ziel { try? await ha.erledigt(s.id, true) } }
    }

    /// Stände sofort an Home Assistant (klappt es nicht, holt es der nächste Abgleich nach)
    private func ablageSenden(_ ids: [String], regeln neueRegeln: [AbsenderRegel] = []) {
        guard einstellungen.eingerichtet, !vorschau else { return }
        let st = archiv.staende.filter { ids.contains($0.key) }, ha = ha
        Task { _ = try? await ha.ablageSenden(archiv: st, regeln: neueRegeln) }
    }

    /// Ins Archiv: Pakete und Briefe (IDs aus Liste, Mehrfachauswahl oder Tastenkürzel)
    func insArchiv(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var a = archiv
        var pakete: [Sendung] = []
        for id in ids {
            if let s = sendung(id) { a.aufnehmen(s); pakete.append(s) }
            else if let b = alleBriefe.first(where: { $0.id == id }) { a.aufnehmen(b) }
        }
        archiv = a; a.speichern()
        if let w = auswahl, ids.contains(w) { auswahl = nil }
        mehrfach = []; auswahlModus = false
        paketTrackerErhalten(pakete)
        ablageSenden(Array(ids))
        meldung = ids.count == 1 ? T("Im Archiv.") : T("%1 im Archiv.", "\(ids.count)")
        widgetsSchreiben()
    }
    func insArchiv(_ s: Sendung) { insArchiv([s.id]) }
    func insArchiv(_ b: Brief) { insArchiv([b.id]) }

    /// Zurück in die Liste (steht wieder dort, solange die Quelle sie noch kennt – sonst nur im Archiv löschen)
    func ausArchiv(_ e: Abgelegt) {
        var a = archiv
        switch e {
        case .sendung(let s): a.zurueckholen(s)
        case .brief(let b): a.zurueckholen(b)
        }
        archiv = a; a.speichern()
        ablageSenden([e.id])
        meldung = T("Wieder in der Liste.")
        widgetsSchreiben()
    }
    func ausArchiv(_ s: Sendung) { ausArchiv(.sendung(s)) }
    func archivLoeschen(_ e: Abgelegt) {
        var a = archiv
        switch e {
        case .sendung(let s):
            a.entfernen(s)
            if s.dienst == "amazon" && Dienst.istBestellnummer(s.nummer) { Self.amazonEntfernen(s.nummer) }
            if s.manuell && s.quelle == "direkt" { var l = direkt; l.sendungen.removeAll { $0.id == s.id }; direkt = l; l.speichern() }
        case .brief(let b): a.entfernen(b)
        }
        archiv = a; a.speichern()
    }
    func archivLoeschen(_ s: Sendung) { archivLoeschen(.sendung(s)) }

    // MARK: Absender von Briefen

    /// Von Hand zuordnen: gilt sofort, wird als Regel gelernt (Wörter, PLZ, Postfach) und über Home Assistant geteilt
    func absenderZuordnen(_ b: Brief, name: String, kategorie: BriefKategorie) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let alt = erkennungen[b.id]
        erkennungen[b.id] = AbsenderErgebnis(name: n, kategorie: kategorie, vertrauen: 1, werbung: alt?.werbung ?? false, quelle: "hand",
                                             merkmale: alt?.merkmale ?? BriefMerkmale(), vorschlaege: alt?.vorschlaege ?? [])
        var regel = AbsenderRegel.lernen(name: n, kategorie: kategorie, merkmale: alt?.merkmale)
        var liste = regeln
        if let i = liste.firstIndex(where: { !$0.geloescht && $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            let v = liste[i]
            regel.id = v.id
            regel.woerter = Array(Self.vereint(v.woerter, regel.woerter).prefix(8))
            regel.plz = Array(Self.vereint(v.plz, regel.plz).prefix(4))
            regel.postfach = Array(Self.vereint(v.postfach, regel.postfach).prefix(4))
            liste[i] = regel
        } else {
            liste.insert(regel, at: 0)
        }
        regeln = liste
        Speicher.schreiben(liste, "regeln.json")
        if archiv.enthaelt(b) { var a = archiv; var x = b; x.absender = n; a.kopieren(x); archiv = a; a.speichern() }
        let neuSicher = neuBewerten()
        erkennungSpeichern()
        meldung = T("Zugeordnet – ähnliche Briefe erkennt die App ab jetzt selbst.")
        widgetsSchreiben()
        guard einstellungen.eingerichtet, !vorschau else { return }
        let ha = ha
        _ = try? await ha.ablageSenden(archiv: [:], regeln: [regel])
        for (id, name) in [(b.id, n)] + neuSicher { try? await ha.briefAbsender(id, name) }
    }

    private static func vereint(_ a: [String], _ b: [String]) -> [String] { a + b.filter { !a.contains($0) } }

    /// Regel aus den Einstellungen (neu oder geändert): gilt sofort für alle Briefe, auch auf den anderen Geräten
    func regelSichern(_ r: AbsenderRegel) async {
        var neu = r
        neu.zeit = Date()
        regeln = [neu] + regeln.filter { $0.id != neu.id }
        Speicher.schreiben(regeln, "regeln.json")
        var namen = neuBewerten()
        erkennungSpeichern()
        widgetsSchreiben()
        guard einstellungen.eingerichtet, !vorschau else { return }
        // Ausgeschlossene Namen auch in Home Assistant ersetzen (Absender aus der Mail lässt die Integration stehen)
        for b in daten?.briefe ?? [] where AbsenderErkennung.ausgeschlossen(b.absender, nieRegeln) {
            let e = erkennungen[b.id]
            namen.append((b.id, e?.sicher == true ? e?.name ?? "" : ""))
        }
        let ha = ha
        _ = try? await ha.ablageSenden(archiv: [:], regeln: [neu])
        for (id, name) in namen { try? await ha.briefAbsender(id, name) }
    }

    /// Gelernte Regel löschen (auch auf den anderen Geräten)
    func regelLoeschen(_ r: AbsenderRegel) {
        guard let i = regeln.firstIndex(where: { $0.id == r.id }) else { return }
        var weg = regeln[i]; weg.geloescht = true; weg.zeit = Date()
        regeln[i] = weg
        Speicher.schreiben(regeln, "regeln.json")
        neuBewerten()
        erkennungSpeichern()
        widgetsSchreiben()
        let ha = ha
        if einstellungen.eingerichtet && !vorschau { Task { _ = try? await ha.ablageSenden(archiv: [:], regeln: [weg]) } }
    }

    /// Nach einer neuen Regel: gespeicherte Zeilen der übrigen Briefe noch einmal auswerten. Rückgabe: jetzt sicher erkannte (ID, Name)
    @discardableResult
    private func neuBewerten() -> [(String, String)] {
        var neu: [(String, String)] = []
        let r = regeln, plz = eigenePLZ
        for (id, z) in zeilen where erkennungen[id]?.quelle != "hand" {
            guard let e = AbsenderErkennung.erkennen(z, regeln: r, eigenePLZ: plz) else { erkennungen[id] = nil; continue }
            if e.sicher && erkennungen[id]?.sicher != true && daten?.briefe.first(where: { $0.id == id })?.absender.isEmpty == true { neu.append((id, e.name)) }
            erkennungen[id] = e
        }
        return neu
    }

    private func erkennungSpeichern() {
        let ids = Set((daten?.briefe ?? []).map(\.id)).union(archiv.briefe.prefix(200).map(\.id))
        erkennungen = erkennungen.filter { ids.contains($0.key) }
        zeilen = zeilen.filter { ids.contains($0.key) }
        Speicher.schreiben(ErkennungsSpeicher(ergebnisse: erkennungen, zeilen: zeilen, plz: plzZaehler), "erkennung.json")
    }

    func geschenkSetzen(_ s: Sendung, _ ja: Bool) async {
        let ha = ha
        _ = await aktion { try await ha.geschenkSetzen(s.id, ja) }
    }
    func sendungsnummerSetzen(_ s: Sendung, _ nummer: String) async {
        let ha = ha, n = nummer.replacingOccurrences(of: " ", with: "").uppercased()
        _ = await aktion(erfolg: T("Sendungsnummer eingetragen.")) { try await ha.sendungsnummerSetzen(s.id, nummer: n, dienst: Dienst.vonNummer(n)) }
    }

    func erledigt(_ s: Sendung, _ ja: Bool) async {
        if s.quelle == "direkt" {
            var liste = direkt
            if let i = liste.sendungen.firstIndex(where: { $0.id == s.id }) { liste.sendungen[i].erledigt = ja }
            direkt = liste
            liste.speichern()
            widgetsSchreiben()
            return
        }
        // sofort zeigen, dann speichern
        if var d = daten, let i = d.sendungen.firstIndex(where: { $0.id == s.id }) {
            d.sendungen[i].erledigt = ja
            daten = d
        }
        let ha = ha
        _ = await aktion { try await ha.erledigt(s.id, ja) }
    }

    func notizSetzen(_ id: String, _ text: String) {
        var liste = direkt
        liste.notizen[id] = text.isEmpty ? nil : String(text.prefix(500))
        direkt = liste
        liste.speichern()
    }

    /// Home Assistant jetzt ins Postfach schauen lassen, ein paar Mal nachladen
    func jetztNachsehen() async {
        let ha = ha
        guard await aktion({ try await ha.abrufen() }) else { return }
        for _ in 0..<4 {
            try? await Task.sleep(for: .seconds(5))
            await laden(still: true)
        }
    }

    // MARK: Mitteilungen (lokal, wenn die App bzw. ihr Hintergrundabruf etwas Neues sieht)

    func mitteilungenErlauben() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Neue Briefe von heute (eine Mitteilung; wichtige zuerst)
    private func briefeMelden(neu: [Brief]) async {
        guard !neu.isEmpty else { return }
        let inhalt = UNMutableNotificationContent()
        let wichtig = neu.contains(where: \.wichtig)
        inhalt.title = (wichtig ? "⚠️ " : "✉️ ") + (neu.count == 1 ? T("Brief angekündigt") : T("%1 angekündigt", Texte.briefe(neu.count)))
        inhalt.body = neu.map { ($0.wichtig ? "⚠️ " : "") + $0.titel }.joined(separator: ", ")
        inhalt.threadIdentifier = "briefe"
        inhalt.userInfo = ["sendung": neu[0].id]
        inhalt.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "briefe-" + neu.map(\.id).joined(), content: inhalt, trigger: nil))
    }

    /// Brief als angekommen markieren (gilt über Home Assistant auf allen Geräten)
    func briefErledigt(_ b: Brief, _ ja: Bool) async {
        if var d = daten, let i = d.briefe.firstIndex(where: { $0.id == b.id }) {
            d.briefe[i].erledigt = ja
            daten = d
        }
        let ha = ha
        _ = await aktion { try await ha.erledigt(b.id, ja) }
    }

    /// Link öffnen (Route, Paketsteuerung)
    func oeffnen(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    /// Erinnerung an die Rücksendefrist (zwei Tage vorher, morgens)
    func rueckgabeErinnern(_ s: Sendung, bis: Date) async {
        let vorher = Calendar.current.date(byAdding: .day, value: -2, to: bis) ?? bis
        let tage = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: vorher).day ?? 0)
        await erinnern(titel: T("Rückgabe: %1", s.titel), notiz: T("Rücksendefrist bis %1 (laut Shop, ohne Gewähr).", Texte.kurzTag(bis))
                       + (s.nummer.isEmpty ? "" : "\n" + T("Sendung %1", s.nummer)), in: tage)
    }

    /// Frisch zugestellte Pakete mit bekannter Rücksendefrist: einmal automatisch erinnern
    private func rueckgabenErinnern() async {
        let d = UserDefaults.standard
        var erledigt = Set(d.stringArray(forKey: "rueckgabeErinnert") ?? [])
        let erstesMal = d.object(forKey: "rueckgabeErinnert") == nil
        for s in ohneArchiv where s.stand == "zugestellt" && Date().timeIntervalSince(s.datum) < 3 * 86400 && !erledigt.contains(s.id) {
            guard let bis = s.rueckgabeBis, bis > Date() else { continue }
            erledigt.insert(s.id)
            // beim ersten Start nicht für alle alten Pakete auf einmal
            if !erstesMal { await rueckgabeErinnern(s, bis: bis) }
        }
        d.set(Array(erledigt.suffix(300)), forKey: "rueckgabeErinnert")
    }

    /// Morgen-Überblick (nächster Morgen 7 Uhr), Abholfrist (Vortag 18 Uhr), hängt fest und Zoll (je einmal) – lokale Mitteilungen
    private func hinweiseMelden() async {
        let zentrale = UNUserNotificationCenter.current(), e = einstellungen, d = UserDefaults.standard
        let k = Calendar.current, jetzt = Date()
        func senden(_ id: String, _ titel: String, _ text: String, sendung: String = "", um: Date? = nil) async {
            let c = UNMutableNotificationContent()
            c.title = titel; c.body = text; c.threadIdentifier = "pakete"; c.sound = .default
            if !sendung.isEmpty { c.userInfo = ["sendung": sendung] }
            let ausloeser = um.map { UNCalendarNotificationTrigger(dateMatching: k.dateComponents([.year, .month, .day, .hour, .minute], from: $0), repeats: false) }
            try? await zentrale.add(UNNotificationRequest(identifier: id, content: c, trigger: ausloeser))
        }
        let offen = sichtbar.filter { !$0.fertig }
        // geplante Mitteilungen werden bei jedem Laden neu angelegt – alte weg (abgeholt, Schalter aus, Paket entfernt)
        let geplant = await zentrale.pendingNotificationRequests().map(\.identifier).filter { $0 == "morgen" || $0.hasPrefix("abhol-") }
        zentrale.removePendingNotificationRequests(withIdentifiers: geplant)
        // Morgen-Überblick: für den nächsten 7-Uhr-Termin mit dem, was dann ansteht
        if e.morgenUeberblick, let sieben = k.nextDate(after: jetzt, matching: DateComponents(hour: 7, minute: 0), matchingPolicy: .nextTime),
           let text = Hinweise.morgen(offen, jetzt: sieben) {
            await senden("morgen", T("Heute kommt Post"), text, um: sieben)
        }
        var gemeldet = Set(d.stringArray(forKey: "hinweiseGemeldet") ?? [])
        let erstesMal = d.object(forKey: "hinweiseGemeldet") == nil
        for s in offen {
            let titel = Hinweise.titel(s, geschenkeVerbergen: e.geschenkeVerbergen)
            if e.abholErinnern, let um = Hinweise.abholErinnerung(s, jetzt: jetzt) {
                let ort = s.abholort.isEmpty ? s.abholadresse : s.abholort
                await senden("abhol-\(s.id)", T("Morgen letzter Tag zum Abholen"), ort.isEmpty ? titel : "\(titel) – \(ort)", sendung: s.id, um: um)
            }
            if e.stocktHinweis, let tage = Hinweise.stocktSeit(s, jetzt: jetzt), gemeldet.insert("stockt-\(s.id)").inserted, !erstesMal {
                await senden("stockt-\(s.id)", T("Paket hängt fest"), T("%1: seit %2 Tagen keine neue Meldung.", titel, "\(tage)"), sendung: s.id)
            }
            if !s.zoll.isEmpty, s.kommtHeute(jetzt: jetzt), gemeldet.insert("zoll-\(s.id)").inserted {
                await senden("zoll-\(s.id)", T("Zoll fällig: %1", s.zoll), s.zollBar ? T("%1 – bitte bar bereithalten.", titel) : titel, sendung: s.id)
            }
        }
        d.set(Array(gemeldet.suffix(300)), forKey: "hinweiseGemeldet")
    }

    /// Umschlagbild da: Text auf dem Gerät erkennen (Vision, Deutsch – kein Bild verlässt das Gerät), Absender, Kategorie, Werbung.
    /// Je Brief einmal, höchstens 8 je Durchgang; sicher Erkanntes geht als Name an Home Assistant (für Widgets und andere Geräte)
    private func absenderErkennen() async {
        #if canImport(Vision)
        let d = UserDefaults.standard
        var versucht = Set(d.stringArray(forKey: "absenderVersucht3") ?? [])
        let offen = (daten?.briefe ?? []).filter { $0.bild && !versucht.contains($0.id) && erkennungen[$0.id] == nil }.prefix(8)
        guard !offen.isEmpty else { return }
        let ha = ha
        for b in offen {
            versucht.insert(b.id)
            guard let bild = await Umschlaege.laden(b.id, ha: ha) else { continue }
            let z = await Task.detached(priority: .utility, operation: { AbsenderErkennung.zeilen(ausBild: bild) }).value
            guard !z.isEmpty else { continue }
            zeilen[b.id] = z
            guard let e = AbsenderErkennung.erkennen(z, regeln: regeln, eigenePLZ: eigenePLZ) else { continue }
            if let p = e.empfaengerPLZ { plzZaehler[p, default: 0] += 1 }
            erkennungen[b.id] = e
            if b.absender.isEmpty && e.sicher { try? await ha.briefAbsender(b.id, e.name) }
        }
        erkennungSpeichern()
        d.set(Array(versucht.suffix(500)), forKey: "absenderVersucht3")
        widgetsSchreiben()
        #endif
    }

    /// Erinnerung in der Erinnerungen-App (z. B. „Brief vom Finanzamt beantworten“)
    func erinnern(titel: String, notiz: String, in tage: Int) async {
        let ek = EKEventStore()
        do {
            guard try await ek.requestFullAccessToReminders() else {
                meldung = T("Kein Zugriff auf die Erinnerungen – in den Systemeinstellungen erlauben.")
                return
            }
            let r = EKReminder(eventStore: ek)
            r.title = titel
            r.notes = notiz
            r.calendar = ek.defaultCalendarForNewReminders()
            let tag = Calendar.current.date(byAdding: .day, value: tage, to: Date()) ?? Date()
            var k = Calendar.current.dateComponents([.year, .month, .day], from: tag)
            k.hour = tage == 0 ? 18 : 9
            r.dueDateComponents = k
            r.addAlarm(EKAlarm(absoluteDate: Calendar.current.date(from: k) ?? tag))
            try ek.save(r, commit: true)
            meldung = T("Erinnerung angelegt")
        } catch {
            meldung = T("Erinnerung nicht möglich: %1", error.localizedDescription)
        }
    }

    private func melden(alt: [Sendung], neu: [Sendung]) async {
        let vorher = Dictionary(alt.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for s in neu {
            guard let m = Texte.mitteilung(alt: vorher[s.id], neu: s) else { continue }
            let inhalt = UNMutableNotificationContent()
            inhalt.title = m.titel
            inhalt.body = m.text
            inhalt.threadIdentifier = "pakete"
            inhalt.userInfo = ["sendung": s.id]
            inhalt.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(s.id)-\(s.stand)", content: inhalt, trigger: nil))
        }
    }
}

/// Einstellungen: Adresse, Postfach, Anzeige in den Benutzereinstellungen; Token und Schlüssel im Schlüsselbund
@MainActor
@Observable
final class Einstellungen {
    @ObservationIgnored private let d = Ablage.einstellungen
    @ObservationIgnored private let vorschau: Bool

    var adresse: String { didSet { if !vorschau { d.set(adresse, forKey: "adresse") } } }
    var konto: String { didSet { if !vorschau { d.set(konto, forKey: "konto") } } }
    var mitteilungen: Bool { didSet { d.set(mitteilungen, forKey: "mitteilungen") } }
    var tageZugestellt: Int { didSet { d.set(tageZugestellt, forKey: "tageZugestellt") } }
    /// Direkt verfolgte Sendungen auch in Home Assistant eintragen
    var auchInHA: Bool { didSet { d.set(auchInHA, forKey: "auchInHA") } }
    /// Ohne Home Assistant benutzen (nur direkt verfolgen)
    var direktModus: Bool { didSet { d.set(direktModus, forKey: "direktModus") } }
    /// Live-Aktivität für Pakete, die heute kommen (iPhone)
    var liveModus: String { didSet { d.set(liveModus, forKey: "liveModus") } }
    /// Je Paket von Hand: Live-Aktivität immer bzw. nie (Sendungs-IDs)
    var liveAn: Set<String> { didSet { d.set(Array(liveAn), forKey: "liveAn") } }
    var liveAus: Set<String> { didSet { d.set(Array(liveAus), forKey: "liveAus") } }
    /// Was die Liste zeigt: "alle" | "briefe" | "pakete"
    var bereich: String { didSet { d.set(bereich, forKey: "bereich") } }
    /// Nach der Zustellung automatisch an die Rücksendefrist erinnern
    var rueckgabeErinnern: Bool { didSet { d.set(rueckgabeErinnern, forKey: "rueckgabeErinnern") } }
    /// Neue Versionen selbst suchen (Mac: auch installieren; iPhone: Bescheid geben)
    var autoUpdate: Bool { didSet { d.set(autoUpdate, forKey: "autoUpdate") } }
    /// Eigene Postleitzahl: DHL zeigt damit mehr (Absender, Empfänger, Orte im Verlauf)
    var plz: String { didSet { if !vorschau { d.set(plz, forKey: "plz") } } }
    /// Geschenke in Liste, Widgets und Mitteilungen nur als „🎁 Geschenk“ zeigen
    var geschenkeVerbergen: Bool { didSet { d.set(geschenkeVerbergen, forKey: "geschenkeVerbergen") } }
    /// Ich (person.… aus Home Assistant) und ob nur meine Pakete (plus die für alle) gezeigt werden
    var meinePerson: String { didSet { d.set(meinePerson, forKey: "meinePerson") } }
    var nurMeine: Bool { didSet { d.set(nurMeine, forKey: "nurMeine") } }
    /// Mitteilungen: Überblick um 7 Uhr, Abholfrist läuft ab, Paket hängt fest
    var morgenUeberblick: Bool { didSet { d.set(morgenUeberblick, forKey: "morgenUeberblick") } }
    var abholErinnern: Bool { didSet { d.set(abholErinnern, forKey: "abholErinnern") } }
    var stocktHinweis: Bool { didSet { d.set(stocktHinweis, forKey: "stocktHinweis") } }
    /// Etappen des Paketdienstes in Liste und Detail zeigen (abschaltbar, wenn es mehr verwirrt als hilft)
    var etappenZeigen: Bool { didSet { d.set(etappenZeigen, forKey: "etappenZeigen") } }
    /// Zugestelltes nach [tageZugestellt] Tagen von selbst archivieren
    var autoArchiv: Bool { didSet { d.set(autoArchiv, forKey: "autoArchiv") } }
    /// Briefe mit „Infopost“/„Dialogpost“ und Werbewörtern als Werbung kennzeichnen
    var werbungKennzeichnen: Bool { didSet { d.set(werbungKennzeichnen, forKey: "werbungKennzeichnen") } }
    /// Woher die Pakete kommen (siehe HomeAssistant.paketQuelle)
    var paketQuelle: String { didSet { d.set(paketQuelle, forKey: "paketQuelle") } }
    /// Bei Amazon angemeldet: Bestellungen selbst holen
    var amazon: Bool { didSet { d.set(amazon, forKey: "amazon") } }
    var token: String {
        didSet {
            guard !vorschau else { return }
            Schluesselbund.speichern(token, konto: "token")
            #if os(iOS)
            // klappt die App-Gruppe, dürfen die Widgets selbst bei Home Assistant nachfragen
            if Ablage.gruppeDa { d.set(token, forKey: "token") }
            #endif
        }
    }
    var schluessel: Schluessel {
        didSet { if !vorschau, let j = try? JSONEncoder().encode(schluessel) { Schluesselbund.speichern(String(decoding: j, as: UTF8.self), konto: "schluessel") } }
    }

    init(vorschau: Bool) {
        self.vorschau = vorschau
        d.register(defaults: ["mitteilungen": true, "tageZugestellt": 7, "autoArchiv": true, "werbungKennzeichnen": true, "auchInHA": true, "direktModus": false, "liveAktivitaet": true, "rueckgabeErinnern": true, "autoUpdate": true,
                                "geschenkeVerbergen": true, "nurMeine": false, "morgenUeberblick": true, "abholErinnern": true, "stocktHinweis": true, "etappenZeigen": true])
        adresse = vorschau ? "" : d.string(forKey: "adresse") ?? ""
        konto = vorschau ? "" : d.string(forKey: "konto") ?? ""
        mitteilungen = d.bool(forKey: "mitteilungen")
        tageZugestellt = d.integer(forKey: "tageZugestellt")
        auchInHA = d.bool(forKey: "auchInHA")
        direktModus = d.bool(forKey: "direktModus")
        // bis 3.2 nur an/aus
        liveModus = d.string(forKey: "liveModus") ?? (d.bool(forKey: "liveAktivitaet") ? "alle" : "aus")
        liveAn = Set(d.stringArray(forKey: "liveAn") ?? [])
        liveAus = Set(d.stringArray(forKey: "liveAus") ?? [])
        bereich = d.string(forKey: "bereich") ?? "alle"
        rueckgabeErinnern = d.bool(forKey: "rueckgabeErinnern")
        autoUpdate = d.bool(forKey: "autoUpdate")
        plz = vorschau ? "" : d.string(forKey: "plz") ?? ""
        geschenkeVerbergen = d.bool(forKey: "geschenkeVerbergen")
        meinePerson = d.string(forKey: "meinePerson") ?? ""
        nurMeine = d.bool(forKey: "nurMeine")
        morgenUeberblick = d.bool(forKey: "morgenUeberblick")
        abholErinnern = d.bool(forKey: "abholErinnern")
        stocktHinweis = d.bool(forKey: "stocktHinweis")
        etappenZeigen = d.bool(forKey: "etappenZeigen")
        autoArchiv = d.bool(forKey: "autoArchiv")
        werbungKennzeichnen = d.bool(forKey: "werbungKennzeichnen")
        amazon = !vorschau && d.bool(forKey: "amazon")
        paketQuelle = d.string(forKey: "paketQuelle") ?? "auto"
        // bis 1.0 lag der Token auf dem iPhone in den Einstellungen
        let alt = d.string(forKey: "token") ?? ""
        token = vorschau ? "" : Schluesselbund.lesen(konto: "token") ?? alt
        schluessel = vorschau ? Schluessel() : Schluesselbund.lesen(konto: "schluessel").flatMap { try? JSONDecoder().decode(Schluessel.self, from: Data($0.utf8)) } ?? Schluessel()
        if !vorschau && !alt.isEmpty && Schluesselbund.lesen(konto: "token") == nil { Schluesselbund.speichern(alt, konto: "token") }
    }

    var eingerichtet: Bool { !adresse.isEmpty && !token.isEmpty }
}

/// Token und Schlüssel im Schlüsselbund (iPhone und Mac)
enum Schluesselbund {
    static let dienst = "de.teyro.paketbote"

    static func basis(_ konto: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst, kSecAttrAccount as String: konto]
    }

    static func lesen(konto: String) -> String? {
        var q = basis(konto)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var e: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &e) == errSecSuccess, let d = e as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func speichern(_ wert: String, konto: String) {
        guard !wert.isEmpty else { SecItemDelete(basis(konto) as CFDictionary); return }
        let daten = Data(wert.utf8)
        if SecItemUpdate(basis(konto) as CFDictionary, [kSecValueData as String: daten] as CFDictionary) == errSecItemNotFound {
            var neu = basis(konto)
            neu[kSecValueData as String] = daten
            neu[kSecAttrLabel as String] = "Post & Pakete – " + konto
            #if os(iOS)
            neu[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            #endif
            SecItemAdd(neu as CFDictionary, nil)
        }
    }
}

/// Was die Erkennung auf dem Gerät behält (Ordner der App, nicht in der Cloud)
struct ErkennungsSpeicher: Codable {
    var ergebnisse: [String: AbsenderErgebnis]
    var zeilen: [String: [TextZeile]]
    var plz: [String: Int]
}

/// Kleine JSON-Dateien im Ordner der App
enum Speicher {
    static func lesen<T: Decodable>(_ name: String) -> T? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: DirektListe.ordner.appendingPathComponent(name))).flatMap { try? dec.decode(T.self, from: $0) }
    }
    static func schreiben<T: Encodable>(_ wert: T, _ name: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? FileManager.default.createDirectory(at: DirektListe.ordner, withIntermediateDirectories: true)
        try? enc.encode(wert).write(to: DirektListe.ordner.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
