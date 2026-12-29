import Foundation

/// Ein Eintrag im Verlauf einer Sendung („Die Sendung ist im Verteilzentrum.“, Ketzin, 20.10. 18:00)
public struct Ereignis: Codable, Hashable, Sendable, Identifiable {
    public var zeit: Date?
    public var text: String
    public var ort: String
    public var id: String { "\(zeit?.timeIntervalSince1970 ?? 0)|\(text)" }

    public init(zeit: Date?, text: String, ort: String = "") {
        self.zeit = zeit; self.text = text; self.ort = ort
    }
}

/// Eine Sendung, wie sie die Home-Assistant-Integration „Briefankündigung“ (ab 1.4) liefert.
public struct Sendung: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Zeit der letzten Meldung
    public var datum: Date
    /// Shop bzw. Artikel (bei Amazon)
    public var absender: String
    /// Eigener Name (umbenannt)
    public var name: String
    public var nummer: String
    /// dhl, hermes, dpd, gls, ups, amazon
    public var dienst: String
    public var dienstName: String
    /// unterwegs | heute | abholbereit | zugestellt
    public var stand: String
    /// "2026-10-23" oder ""
    public var erwartet: String
    public var zeitfenster: String
    public var kundenkonto: String
    public var verfolgen: String
    public var manuell: Bool
    public var statusText: String
    public var problem: Bool
    public var erledigt: Bool
    public var kontoId: String
    public var kontoName: String
    public var ereignisse: [Ereignis]
    /// "ha" (aus Home Assistant) oder "direkt" (die App verfolgt selbst)
    public var quelle: String = "ha"
    /// Wer zuletzt geantwortet hat (Direkt: "DHL", "17TRACK" …)
    public var anbieter: String = ""
    /// Rücksendung (eigenes Etikett)
    public var ruecksendung: Bool = false
    /// Abholen: Code (Packstation, Locker …), Abholstelle, Adresse, Frist ("2026-11-07") – aus den Mails
    public var abholcode: String = ""
    public var abholort: String = ""
    public var abholadresse: String = ""
    public var abholfrist: String = ""
    /// Rücksendefrist von Home Assistant ("" = selbst ausrechnen)
    public var ruecksendefrist: String = ""
    /// Gemeinsame Notiz aus Home Assistant („Beim Nachbarn Nr. 12“) – wer und wann
    public var notiz: String = ""
    public var notizVon: String = ""
    public var notizZeit: Date?
    /// Aus „Paket Tracker“: Zoll (fertig formatiert, „12,40 €“), bar bereithalten, Geschenk, ausgehend (ich verschicke),
    /// Besitzer (person.… / all / ""), kommt vielleicht heute
    public var zoll: String = ""
    public var zollBar: Bool = false
    public var geschenk: Bool = false
    public var ausgehend: Bool = false
    public var besitzer: String = ""
    public var vielleichtHeute: Bool = false
    /// Zustellcode (Einmalpasswort, z. B. bei Amazon): nur gegen diesen Code gibt der Fahrer das Paket heraus
    public var zustellcode: String = ""

    enum CodingKeys: String, CodingKey {
        case id, datum, absender, name, nummer, dienst, dienstName, stand, erwartet, zeitfenster, kundenkonto, verfolgen, manuell, statusText,
             problem, erledigt, kontoId, kontoName, ereignisse, quelle, anbieter, ruecksendung, abholcode, abholort, abholadresse, abholfrist,
             ruecksendefrist, notiz, notizVon, notizZeit, zoll, zollBar, geschenk, ausgehend, besitzer, vielleichtHeute, zustellcode
    }

    // gespeicherte Sendungen älterer Versionen kennen nicht alle Felder – fehlende bleiben leer
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func t(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil ?? "" }
        func j(_ k: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? nil ?? false }
        id = try c.decode(String.self, forKey: .id)
        datum = try c.decode(Date.self, forKey: .datum)
        absender = t(.absender); name = t(.name); nummer = t(.nummer); dienst = t(.dienst).isEmpty ? "dhl" : t(.dienst)
        dienstName = t(.dienstName).isEmpty ? Dienst.name(dienst) : t(.dienstName)
        stand = t(.stand).isEmpty ? "unterwegs" : t(.stand)
        erwartet = t(.erwartet); zeitfenster = t(.zeitfenster); kundenkonto = t(.kundenkonto); verfolgen = t(.verfolgen)
        manuell = j(.manuell); statusText = t(.statusText); problem = j(.problem); erledigt = j(.erledigt)
        kontoId = t(.kontoId); kontoName = t(.kontoName)
        ereignisse = (try? c.decodeIfPresent([Ereignis].self, forKey: .ereignisse)) ?? nil ?? []
        quelle = t(.quelle).isEmpty ? "ha" : t(.quelle); anbieter = t(.anbieter); ruecksendung = j(.ruecksendung)
        abholcode = t(.abholcode); abholort = t(.abholort); abholadresse = t(.abholadresse); abholfrist = t(.abholfrist)
        ruecksendefrist = t(.ruecksendefrist)
        notiz = t(.notiz); notizVon = t(.notizVon)
        notizZeit = (try? c.decodeIfPresent(Date.self, forKey: .notizZeit)) ?? nil
        zoll = t(.zoll); zollBar = j(.zollBar); geschenk = j(.geschenk); ausgehend = j(.ausgehend); besitzer = t(.besitzer); vielleichtHeute = j(.vielleichtHeute)
        zustellcode = t(.zustellcode)
    }

    /// Bis wann zurückschicken (von Home Assistant, sonst aus Shop und Zustelltag) – nil, wenn unbekannt
    public var rueckgabeBis: Date? {
        guard stand == "zugestellt" || erledigt, !ruecksendung else { return nil }
        if let d = Texte.tagAus(ruecksendefrist) { return d }
        let zugestellt = ereignisse.compactMap(\.zeit).max() ?? datum
        return Rueckgabe.frist(shop: name.isEmpty ? absender : name, dienst: dienst, zugestellt: zugestellt)
    }

    /// Code, den man gerade braucht: Abholcode an der Abholstelle, sonst Zustellcode für den Fahrer (nil = keiner)
    public var code: String? {
        if zumAbholen && !abholcode.isEmpty { return abholcode }
        return !fertig && !zustellcode.isEmpty ? zustellcode : nil
    }

    /// Paket wartet auf Abholung (mit Code oder Abholstelle)
    public var zumAbholen: Bool { stand == "abholbereit" && !erledigt && (!abholcode.isEmpty || !abholort.isEmpty || !abholadresse.isEmpty) }

    public init(id: String, datum: Date = Date(), absender: String = "", name: String = "", nummer: String = "", dienst: String = "dhl",
                dienstName: String = "", stand: String = "unterwegs", erwartet: String = "", zeitfenster: String = "", kundenkonto: String = "",
                verfolgen: String = "", manuell: Bool = false, statusText: String = "", problem: Bool = false, erledigt: Bool = false,
                kontoId: String = "", kontoName: String = "", ereignisse: [Ereignis] = [], quelle: String = "ha", ruecksendung: Bool = false) {
        self.id = id; self.datum = datum; self.absender = absender; self.name = name; self.nummer = nummer; self.dienst = dienst
        self.dienstName = dienstName.isEmpty ? Dienst.name(dienst) : dienstName; self.stand = stand; self.erwartet = erwartet
        self.zeitfenster = zeitfenster; self.kundenkonto = kundenkonto; self.verfolgen = verfolgen; self.manuell = manuell
        self.statusText = statusText; self.problem = problem; self.erledigt = erledigt; self.kontoId = kontoId; self.kontoName = kontoName
        self.ereignisse = ereignisse; self.quelle = quelle; self.ruecksendung = ruecksendung
    }

    /// Stand eines Anbieters übernehmen (Direkt verfolgen); true, wenn sich etwas geändert hat
    @discardableResult
    public mutating func uebernehmen(_ spur: Spur, jetzt: Date = Date()) -> Bool {
        let vorher = self
        if spur.stand != stand || !spur.ereignisse.isEmpty { stand = spur.stand }
        if !spur.erwartet.isEmpty { erwartet = spur.erwartet }
        if !spur.zeitfenster.isEmpty { zeitfenster = spur.zeitfenster }
        if !spur.text.isEmpty { statusText = spur.text }
        problem = spur.problem
        var alle = spur.ereignisse
        for e in ereignisse where !alle.contains(where: { $0.id == e.id }) { alle.append(e) }
        ereignisse = alle.sorted { ($0.zeit ?? .distantPast) > ($1.zeit ?? .distantPast) }
        anbieter = spur.quelle
        if self != vorher { datum = jetzt }
        return self != vorher
    }

    /// Was angezeigt wird – Geschenke überall (Widgets, Uhr, Mitteilungen, Siri) nur als „🎁 Geschenk“; echterTitel nur, wenn erlaubt
    public var titel: String { geschenk ? T("🎁 Geschenk") : echterTitel }

    /// Eigener Name, sonst Absender, sonst die Nummer
    public var echterTitel: String {
        if !name.isEmpty { return name }
        if !absender.isEmpty { return absender }
        return nummer.isEmpty ? T("Paket") : nummer
    }

    /// Zugestellt oder abgehakt
    public var fertig: Bool { stand == "zugestellt" || erledigt }

    /// Kommt heute: Stand „heute“/„abholbereit“ oder heute erwartet
    public func kommtHeute(jetzt: Date = Date(), kalender: Calendar = .current) -> Bool {
        !fertig && !ausgehend && (stand == "heute" || stand == "abholbereit" || vielleichtHeute || (!erwartet.isEmpty && erwartet == Texte.isoTag(jetzt, kalender: kalender)))
    }

    /// Fortschritt 1…4: angekündigt/unterwegs · in Zustellung bzw. abholbereit · zugestellt
    public var stufe: Int {
        switch stand {
        case "zugestellt": 4
        case "heute", "abholbereit": 3
        default: ereignisse.isEmpty ? 1 : 2
        }
    }

    /// Termin als Datum (Tagesbeginn) oder nil
    public func erwartetTag(kalender: Calendar = .current) -> Date? {
        let t = erwartet.split(separator: "-").compactMap { Int($0) }
        guard t.count == 3 else { return nil }
        return kalender.date(from: DateComponents(year: t[0], month: t[1], day: t[2]))
    }

    /// Link zur Sendungsverfolgung (von der Integration; sonst aus Dienst und Nummer)
    public var verfolgenURL: URL? {
        if let u = URL(string: verfolgen), u.scheme == "https" { return u }
        return Dienst.verfolgen(dienst, nummer)
    }
}

/// Ein Postfach (Konto) der Integration
public struct Konto: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var fehler: String
    public var stand: Date?
    public var siebzehn: Bool
    public var siebzehnRest: Int?
    public var dhlLive: Bool

    public init(id: String, name: String, fehler: String = "", stand: Date? = nil, siebzehn: Bool = false, siebzehnRest: Int? = nil, dhlLive: Bool = false) {
        self.id = id; self.name = name; self.fehler = fehler; self.stand = stand; self.siebzehn = siebzehn; self.siebzehnRest = siebzehnRest; self.dhlLive = dhlLive
    }
}

/// Alles, was Home Assistant liefert: Sendungen (nur Pakete) und Postfächer
public struct Uebersicht: Codable, Hashable, Sendable {
    public var sendungen: [Sendung]
    /// Angekündigte Briefe (Deutsche Post, aus Home Assistant)
    public var briefe: [Brief] = []
    public var konten: [Konto]
    /// Personen aus Home Assistant (für „Für wen?“) – nur mit Paket Tracker
    public var personen: [Person] = []
    /// Wann die Integration zuletzt ins Postfach geschaut hat
    public var stand: Date?
    public var fehler: String
    /// Version der Schnittstelle (4 = mit Verlauf, 17TRACK, Umbenennen)
    public var version: Int
    public var geholt: Date

    public init(sendungen: [Sendung] = [], briefe: [Brief] = [], konten: [Konto] = [], stand: Date? = nil, fehler: String = "", version: Int = 0,
                geholt: Date = Date()) {
        self.sendungen = sendungen; self.briefe = briefe; self.konten = konten; self.stand = stand; self.fehler = fehler; self.version = version
        self.geholt = geholt
    }

    enum CodingKeys: String, CodingKey { case sendungen, briefe, konten, stand, fehler, version, geholt, personen }

    // gespeicherte Stände älterer Versionen haben keine Briefe
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sendungen = try c.decode([Sendung].self, forKey: .sendungen)
        briefe = try c.decodeIfPresent([Brief].self, forKey: .briefe) ?? []
        konten = try c.decode([Konto].self, forKey: .konten)
        stand = try c.decodeIfPresent(Date.self, forKey: .stand)
        fehler = try c.decode(String.self, forKey: .fehler)
        version = try c.decode(Int.self, forKey: .version)
        geholt = try c.decode(Date.self, forKey: .geholt)
        personen = (try? c.decodeIfPresent([Person].self, forKey: .personen)) ?? nil ?? []
    }

    private static func zeit(_ j: JSON?) -> Date? {
        guard let ms = j?.zahl, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// ISO-Zeit aus DHL bzw. 17TRACK („2026-10-21T07:12:00+02:00“, auch ohne Zeitzone)
    public static func isoZeit(_ s: String) -> Date? {
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for muster in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "dd.MM.yyyy HH:mm:ss", "dd.MM.yyyy, HH:mm", "dd.MM.yyyy HH:mm", "yyyy-MM-dd", "dd.MM.yyyy"] {
            f.dateFormat = muster
            if let d = f.date(from: String(s.prefix(muster.replacingOccurrences(of: "'", with: "").count))) { return d }
        }
        return nil
    }

    /// Antwort von GET /api/briefankuendigung/briefe – nur die Pakete
    public static func aus(_ j: JSON, geholt: Date = Date()) -> Uebersicht? {
        guard let briefe = j["briefe"]?.liste else { return nil }
        let sendungen: [Sendung] = briefe.compactMap { b in
            guard b["art"]?.text == "paket", let id = b["id"]?.text, let d = zeit(b["datum"]) else { return nil }
            let ereignisse: [Ereignis] = (b["ereignisse"]?.liste ?? []).compactMap { e in
                guard let text = e["text"]?.text, !text.isEmpty else { return nil }
                return Ereignis(zeit: e["zeit"]?.text.flatMap(isoZeit), text: text, ort: e["ort"]?.text ?? "")
            }
            let dienst = b["dienst"]?.text ?? "dhl"
            var s = Sendung(id: id, datum: d, absender: b["absender"]?.text ?? "", name: b["name"]?.text ?? "", nummer: b["sendung"]?.text ?? "",
                           dienst: dienst, dienstName: b["dienst_name"]?.text ?? "", stand: b["stand"]?.text ?? "unterwegs",
                           erwartet: b["erwartet"]?.text ?? "", zeitfenster: b["zeitfenster"]?.text ?? "", kundenkonto: b["kundenkonto"]?.text ?? "",
                           verfolgen: b["verfolgen"]?.text ?? "", manuell: b["manuell"]?.bool ?? false, statusText: b["status_text"]?.text ?? "",
                           problem: b["problem"]?.bool ?? false, erledigt: b["erledigt"]?.bool ?? false,
                           kontoId: b["konto"]?.text ?? "", kontoName: b["konto_name"]?.text ?? "", ereignisse: ereignisse)
            s.abholcode = b["abholcode"]?.text ?? ""
            s.abholort = b["abholort"]?.text ?? ""
            s.abholadresse = b["abholadresse"]?.text ?? ""
            s.abholfrist = b["abholfrist"]?.text ?? ""
            s.ruecksendefrist = b["ruecksendefrist"]?.text ?? ""
            s.notiz = b["notiz"]?.text ?? ""
            s.notizVon = b["notiz_von"]?.text ?? ""
            s.notizZeit = zeit(b["notiz_zeit"])
            s.besitzer = b["besitzer"]?.text ?? ""   // Integration ≥ 1.12: je Postfach
            return s
        }
        let konten: [Konto] = (j["konten"]?.liste ?? []).compactMap { k in
            guard let id = k["id"]?.text else { return nil }
            return Konto(id: id, name: k["name"]?.text ?? id, fehler: k["fehler"]?.text ?? "", stand: zeit(k["stand"]),
                         siebzehn: k["siebzehn"]?.bool ?? false, siebzehnRest: k["siebzehn_rest"]?.zahl.map { Int($0) },
                         dhlLive: k["dhl_live"]?.bool ?? false)
        }
        let briefListe: [Brief] = briefe.compactMap { b in
            guard (b["art"]?.text ?? "brief") == "brief", let id = b["id"]?.text, let d = zeit(b["datum"]) else { return nil }
            // bis 3.4.1 landeten Frankiercodes als „Absender“ in Home Assistant
            let absender = b["absender"]?.text ?? ""
            return Brief(id: id, datum: d, absender: AbsenderErkennung.istCode(absender) ? "" : absender, bild: b["bild"]?.bool ?? false, wichtig: b["wichtig"]?.bool ?? false,
                         erledigt: b["erledigt"]?.bool ?? false, kontoId: b["konto"]?.text ?? "", kontoName: b["konto_name"]?.text ?? "")
        }.sorted { $0.datum > $1.datum }
        var u = Uebersicht(sendungen: sendungen, briefe: briefListe, konten: konten, stand: zeit(j["stand"]), fehler: j["fehler"]?.text ?? "",
                           version: Int(j["version"]?.zahl ?? 1), geholt: geholt)
        u.personen = (j["personen"]?.liste ?? []).compactMap { p in p["id"]?.text.map { Person(id: $0, name: p["name"]?.text ?? $0) } }
        return u
    }

    /// Nur ein Postfach (Name oder ID; "" = alle)
    public func nur(konto: String) -> Uebersicht {
        let k = konto.trimmingCharacters(in: .whitespaces).lowercased()
        guard !k.isEmpty else { return self }
        var u = self
        u.sendungen = sendungen.filter { $0.kontoId.lowercased() == k || $0.kontoName.lowercased() == k }
        u.briefe = briefe.filter { $0.kontoId.lowercased() == k || $0.kontoName.lowercased() == k }
        return u
    }

    public var mehrereKonten: Bool { konten.count > 1 }
}

/// Sendungen für die Anzeige: Heute · Unterwegs (nach Termin) · Zugestellt
public struct Gruppen: Equatable, Sendable {
    public var heute: [Sendung] = []
    public var unterwegs: [Sendung] = []
    public var zugestellt: [Sendung] = []
    /// Was ich verschicke (Retouren, ausgehende Pakete), solange es unterwegs ist
    public var ausgehend: [Sendung] = []
    public var aktiv: [Sendung] { heute + unterwegs + ausgehend }

    public init() {}

    /// zugestellte nur der letzten `tage` Tage
    public init(_ sendungen: [Sendung], jetzt: Date = Date(), kalender: Calendar = .current, tage: Int = 14) {
        let grenze = jetzt.addingTimeInterval(-Double(tage) * 86400)
        for s in sendungen {
            if s.fertig { if s.datum >= grenze { zugestellt.append(s) } }
            else if s.ausgehend || s.ruecksendung { ausgehend.append(s) }
            else if s.kommtHeute(jetzt: jetzt, kalender: kalender) { heute.append(s) }
            else { unterwegs.append(s) }
        }
        let nachTermin: (Sendung, Sendung) -> Bool = { a, b in
            let x = a.erwartet.isEmpty ? "9999" : a.erwartet, y = b.erwartet.isEmpty ? "9999" : b.erwartet
            return x != y ? x < y : a.datum > b.datum
        }
        // Heute: abholbereit zuletzt (liegt ja schon da), sonst nach Termin
        heute.sort { a, b in (a.stand == "abholbereit") != (b.stand == "abholbereit") ? b.stand == "abholbereit" : nachTermin(a, b) }
        unterwegs.sort(by: nachTermin)
        ausgehend.sort { $0.datum > $1.datum }
        zugestellt.sort { $0.datum > $1.datum }
    }
}

/// Eine Person aus Home Assistant (person.anna, „Anna“)
/// Welche Pakete eine Live-Aktivität (Sperrbildschirm, Dynamic Island) bekommen: Modus "alle" (alle, die heute kommen) ·
/// "code" (nur mit Abhol-/Zustellcode) · "aus"; je Paket von Hand an (auch an anderen Tagen) bzw. aus
public enum LiveAuswahl {
    public static func zeigt(_ s: Sendung, heute: Bool, modus: String, an: Set<String>, aus: Set<String>) -> Bool {
        if s.fertig || aus.contains(s.id) { return false }
        if an.contains(s.id) { return true }
        switch modus {
        case "alle": return heute
        case "code": return heute && s.code != nil
        default: return false
        }
    }

    public static func auswahl(heute: [Sendung], alle: [Sendung], modus: String, an: Set<String>, aus: Set<String>) -> [Sendung] {
        let heuteIds = Set(heute.map(\.id))
        var gesehen = Set<String>()
        return (heute + alle.filter { an.contains($0.id) }).filter {
            gesehen.insert($0.id).inserted && zeigt($0, heute: heuteIds.contains($0.id), modus: modus, an: an, aus: aus)
        }
    }
}

public struct Person: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}
