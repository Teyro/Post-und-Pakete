import Foundation

/// Fehler beim Gespräch mit Home Assistant – mit Text für die Anzeige
public struct HAFehler: Error, Equatable, Sendable {
    public let status: Int
    public let text: String

    public init(status: Int, adresse: String = "") {
        self.status = status
        switch status {
        case 401, 403: text = T("Zugriff verweigert – bitte den Token prüfen.")
        case 404: text = T("Die Integration „Briefankündigung“ fehlt in Home Assistant (HACS, ab Version 1.4).")
        case 400: text = T("Sendungsnummer oder Paketdienst nicht erkannt.")
        case 405: text = T("Dafür die Integration in Home Assistant aktualisieren.")
        case 0: text = T("Home Assistant ist nicht erreichbar (%1).", adresse)
        case -1: text = T("Noch nicht eingerichtet.")
        case -2: text = T("Unerwartete Antwort von Home Assistant.")
        default: text = T("Fehler %1 von Home Assistant.", "\(status)")
        }
    }
}

/// Zugang zur Integration „Briefankündigung“ in Home Assistant (nur mit langlebigem Zugriffstoken).
public struct HomeAssistant: Sendable {
    public let basis: String
    public let token: String
    public var konto: String
    /// Woher die Pakete kommen: "auto" = Paket Tracker, wenn eingerichtet, sonst Briefankündigung · "beide" = Paket Tracker zuerst,
    /// dazu Pakete der Briefankündigung mit Nummern, die Paket Tracker nicht kennt · "briefankuendigung" = nur Briefankündigung
    public var paketQuelle = "auto"

    public init(adresse: String, token: String, konto: String = "") {
        basis = Texte.adresse(adresse)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.konto = konto
    }

    public var eingerichtet: Bool { !basis.isEmpty && !token.isEmpty }

    func anfrage(_ pfad: String, methode: String = "GET", koerper: [String: Any]? = nil, zeit: TimeInterval = 20) async throws -> Data {
        guard eingerichtet, let url = URL(string: basis + pfad) else { throw HAFehler(status: -1) }
        var r = URLRequest(url: url)
        r.httpMethod = methode
        r.timeoutInterval = zeit
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let koerper { r.httpBody = try? JSONSerialization.data(withJSONObject: koerper) }
        let (d, a): (Data, URLResponse)
        do { (d, a) = try await URLSession.shared.data(for: r) } catch { throw HAFehler(status: 0, adresse: basis) }
        let status = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw HAFehler(status: status, adresse: basis) }
        return d
    }

    /// Alle Sendungen (des gewählten Postfachs)
    /// zeit: höchstens so lange warten (Widgets haben nur wenige Sekunden)
    /// Mit „Paket Tracker“: Pakete von dort, aus „Briefankündigung“ nur noch die Briefe (fehlt sie, eben ohne Briefe)
    public func laden(zeit: TimeInterval = 20) async throws -> Uebersicht {
        let ptVorher = PaketTrackerMerker.da(basis)
        async let pt: (PaketTracker.Stand?, Error?) = { do { return (try await paketTracker(zeit: zeit), nil) } catch { return (nil, error) } }()
        var brief: Uebersicht?
        var fehler: Error?
        do {
            let d = try await anfrage("/api/briefankuendigung/briefe", zeit: zeit)
            guard let j = JSON.lesen(d), let u = Uebersicht.aus(j) else { throw HAFehler(status: -2) }
            brief = u.nur(konto: konto)
        } catch { fehler = error }
        let (ptStand, ptFehler) = await pt
        // Paket Tracker ist da, antwortet aber gerade nicht: nicht auf die Pakete der Briefankündigung umspringen
        // (andere IDs → doppelte Mitteilungen, Widgets zeigen Altes) – lieber Fehler, der letzte Stand bleibt stehen
        let mitPT = paketQuelle != "briefankuendigung"
        if mitPT, let ptFehler, ptVorher == true { throw ptFehler }
        if mitPT, let stand = ptStand {
            var u = brief ?? Uebersicht(version: 4)
            // eigene Sendungen der App („direkt“) bleiben; Pakete der Briefankündigung (aus den Postfächern, mit Besitzer je Postfach)
            // nur, wenn Paket Tracker die Nummer nicht schon kennt – sonst doppelt (andere IDs)
            u.sendungen = stand.sendungen + Self.dazu(u.sendungen, zu: stand.sendungen, beide: paketQuelle == "beide")
            if !stand.personen.isEmpty { u.personen = stand.personen }
            return u
        }
        if let brief { return brief }
        throw fehler ?? HAFehler(status: -2)
    }

    /// Was neben den Paketen aus Paket Tracker von der Briefankündigung bleibt: eigene der App („direkt“) und – bei „beide“ –
    /// Pakete mit einer Nummer, die Paket Tracker nicht kennt (gleiche Nummer = dasselbe Paket, Paket Tracker gewinnt)
    static func dazu(_ brief: [Sendung], zu pt: [Sendung], beide: Bool) -> [Sendung] {
        let bekannt = Set(pt.map { $0.nummer.uppercased() }.filter { !$0.isEmpty })
        return brief.filter { $0.quelle == "direkt" || (beide && !$0.nummer.isEmpty && !bekannt.contains($0.nummer.uppercased())) }
    }

    /// Sendung von Hand verfolgen; dienst "" = an der Nummer erkennen
    @discardableResult
    /// standInfo (ab Integration 1.8): Stand, den dieses Gerät kennt – siehe Abgleich
    public func hinzufuegen(nummer: String, dienst: String, name: String, standInfo: [String: Any]? = nil) async throws -> String {
        if await paketTrackerDa() {
            var d: [String: Any] = ["number": nummer, "carrier": PaketTracker.carrier(dienst)]
            if !name.isEmpty { d["name"] = name }
            try await paketTrackerDienst("add_parcel", d)
            return "pt:" + nummer
        }
        var k: [String: Any] = ["nummer": nummer, "dienst": dienst, "name": name, "konto": konto]
        if let standInfo { k["stand_info"] = standInfo }
        let d = try await anfrage("/api/briefankuendigung/sendung", methode: "POST", koerper: k)
        return JSON.lesen(d)?["id"]?.text ?? ""
    }

    /// Vom Umschlag erkannten Absender eintragen (ab Integration 1.10; ältere antworten 404/405 – dann bleibt er nur auf dem Gerät)
    public func briefAbsender(_ id: String, _ absender: String) async throws {
        _ = try await anfrage("/api/briefankuendigung/brief/absender", methode: "POST", koerper: ["id": id, "absender": absender], zeit: 10)
    }

    /// Archivstand und gelernte Absender-Regeln aller Geräte (ab Integration 1.11; ältere: 404)
    public func ablage() async throws -> AblageStand {
        AblageStand.aus(JSON.lesen(try await anfrage("/api/briefankuendigung/ablage", zeit: 10)))
    }

    /// Geänderte Archivstände und Regeln schicken; zurück kommt der Gesamtstand
    public func ablageSenden(archiv: [String: ArchivStand], regeln: [AbsenderRegel]) async throws -> AblageStand {
        let k: [String: Any] = ["archiv": archiv.mapValues(\.json), "regeln": Dictionary(regeln.map { ($0.id, $0.json) }, uniquingKeysWith: { a, _ in a })]
        return AblageStand.aus(JSON.lesen(try await anfrage("/api/briefankuendigung/ablage", methode: "POST", koerper: k, zeit: 10)))
    }

    public func entfernen(_ id: String) async throws {
        if let n = PaketTracker.nummer(id) { try await paketTrackerDienst("remove_parcel", ["number": n]); return }
        _ = try await anfrage("/api/briefankuendigung/sendung/entfernen", methode: "POST", koerper: ["id": id])
    }

    public func umbenennen(_ id: String, _ name: String) async throws {
        if let n = PaketTracker.nummer(id) { try await paketTrackerDienst("rename_parcel", ["number": n, "name": name]); return }
        _ = try await anfrage("/api/briefankuendigung/sendung/name", methode: "POST", koerper: ["id": id, "name": name])
    }

    /// Gemeinsame Notiz zu einer Sendung ("" = löschen; ab Integration 1.9)
    public func notiz(_ id: String, _ text: String) async throws {
        if PaketTracker.nummer(id) != nil { throw HAFehler(status: 405) } // Paket Tracker kennt keine Notizen
        _ = try await anfrage("/api/briefankuendigung/notiz", methode: "POST", koerper: ["id": id, "notiz": text])
    }

    /// Bericht eines Widgets an Home Assistant (ab Integration 1.9) – wirft nie, wartet höchstens [zeit] Sekunden
    public func diagnose(quelle: String, bericht: String, zeit: TimeInterval = 4) async {
        _ = try? await anfrage("/api/briefankuendigung/diagnose", methode: "POST", koerper: ["quelle": quelle, "bericht": bericht], zeit: zeit)
    }

    /// Berichte der Widgets (neueste zuerst)
    public func diagnoseBerichte() async throws -> [(zeit: Date?, quelle: String, bericht: String)] {
        let d = try await anfrage("/api/briefankuendigung/diagnose")
        return (JSON.lesen(d)?["berichte"]?.liste ?? []).map { b in
            (b["zeit"]?.zahl.map { Date(timeIntervalSince1970: $0 / 1000) }, b["quelle"]?.text ?? "", b["bericht"]?.text ?? "")
        }
    }

    public func erledigt(_ id: String, _ erledigt: Bool) async throws {
        // Paket Tracker: „Erhalten“ (lässt sich nicht zurücknehmen)
        if let n = PaketTracker.nummer(id) { if erledigt { try await paketTrackerDienst("mark_delivered", ["number": n]) }; return }
        _ = try await anfrage("/api/briefankuendigung/erledigt", methode: "POST", koerper: ["id": id, "erledigt": erledigt])
    }

    /// Home Assistant jetzt ins Postfach schauen lassen
    public func abrufen() async throws {
        let pt = await paketTrackerDa()
        if pt { try? await paketTrackerDienst("refresh", [:]) }
        let k = konto.isEmpty ? "" : "?konto=" + (konto.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        do { _ = try await anfrage("/api/briefankuendigung/abrufen" + k, methode: "POST", koerper: [:]) }
        catch let f as HAFehler where pt && f.status == 404 { /* nur Paket Tracker, keine Briefankündigung */ }
    }
}

/// Antwort von /api/briefankuendigung/ablage
public struct AblageStand: Sendable, Equatable {
    public var archiv: [String: ArchivStand] = [:]
    public var regeln: [String: AbsenderRegel] = [:]
    public init(archiv: [String: ArchivStand] = [:], regeln: [String: AbsenderRegel] = [:]) { self.archiv = archiv; self.regeln = regeln }

    public static func aus(_ j: JSON?) -> AblageStand {
        AblageStand(archiv: (j?["archiv"]?.objekt ?? [:]).compactMapValues(ArchivStand.aus),
                    regeln: Dictionary(uniqueKeysWithValues: (j?["regeln"]?.objekt ?? [:]).compactMap { k, v in AbsenderRegel.aus(id: k, v).map { (k, $0) } }))
    }
}

/// Gemeinsame Ablage von App und Widgets: Zugang und letzter Stand.
/// iPhone: App-Gruppe; Mac: Ordner unter „Application Support“ (die Widgets lesen ihn über eine Ausnahme in ihrer Sandbox).
public enum Ablage {
    public static let gruppe = "group.de.teyro.paketbote"

    public static var ordner: URL {
        #if os(iOS)
        if let g = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: gruppe) { return g }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #elseif os(macOS)
        // in der Sandbox der Widgets zeigt das Benutzerverzeichnis in den Container – dort den echten Pfad nehmen
        let echt = URL(fileURLWithPath: "/Users/\(NSUserName())/Library/Application Support/Paketbote", isDirectory: true)
        return echt
        #else
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
    }

    /// Funktioniert die App-Gruppe? (ohne sie sehen die iPhone-Widgets nichts)
    public static var gruppeDa: Bool {
        #if os(iOS)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: gruppe) != nil
        #else
        true
        #endif
    }

    /// Einstellungen, die auch die Widgets brauchen
    public static var einstellungen: UserDefaults { UserDefaults(suiteName: gruppe) ?? .standard }

    static var datei: URL { ordner.appendingPathComponent("sendungen.json") }

    public static func lesen() -> Uebersicht? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        if let d = try? Data(contentsOf: datei), let u = try? dec.decode(Uebersicht.self, from: d) { return u }
        return nil
    }

    public static func schreiben(_ u: Uebersicht) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(u) else { return }
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        try? d.write(to: datei, options: .atomic)
    }

    /// Zugang für Widgets und Kurzbefehle auf dem iPhone (in der App-Gruppe; auf dem Mac im Schlüsselbund der App)
    public static var zugang: HomeAssistant {
        let e = einstellungen
        return HomeAssistant(adresse: e.string(forKey: "adresse") ?? "", token: e.string(forKey: "token") ?? "", konto: e.string(forKey: "konto") ?? "")
    }
}
