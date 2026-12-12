import Foundation

/// Archivstand einer Sendung bzw. eines Briefs – wird über Home Assistant zwischen den Geräten abgeglichen (neuere Zeit gewinnt)
public struct ArchivStand: Codable, Hashable, Sendable {
    public var archiv: Bool
    public var zeit: Date
    public var nummer: String = ""
    public init(archiv: Bool, zeit: Date, nummer: String = "") { self.archiv = archiv; self.zeit = zeit; self.nummer = nummer }

    /// Für Home Assistant (POST /api/briefankuendigung/ablage)
    public var json: [String: Any] {
        var j: [String: Any] = ["archiv": archiv, "zeit": Int(zeit.timeIntervalSince1970 * 1000)]
        if !nummer.isEmpty { j["nummer"] = nummer }
        return j
    }

    public static func aus(_ j: JSON) -> ArchivStand? {
        guard let ms = j["zeit"]?.zahl else { return nil }
        return ArchivStand(archiv: j["archiv"]?.bool ?? false, zeit: Date(timeIntervalSince1970: ms / 1000), nummer: j["nummer"]?.text ?? "")
    }
}

/// Ein Eintrag der Archiv-Ansicht: Paket oder Brief
public enum Abgelegt: Identifiable, Hashable, Sendable {
    case sendung(Sendung)
    case brief(Brief)
    public var id: String { switch self { case .sendung(let s): s.id; case .brief(let b): b.id } }
    public var datum: Date { switch self { case .sendung(let s): s.datum; case .brief(let b): b.datum } }
    /// Absender (Briefe) bzw. Absender/Shop (Pakete) – für den Filter
    public var absender: String {
        switch self {
        case .sendung(let s): s.absender.isEmpty ? s.name : s.absender
        case .brief(let b): b.absender
        }
    }
    /// Dienst-Kürzel; Briefe: „brief“
    public var dienst: String { switch self { case .sendung(let s): s.dienst; case .brief: "brief" } }
}

/// Filter der Archiv-Ansicht
public struct ArchivFilter: Equatable, Sendable {
    public var text = ""
    public var absender = ""
    /// "" = alle, „brief“ = nur Briefe, sonst Dienst
    public var dienst = ""
    public var seit: Date?
    public var bis: Date?
    public init(text: String = "", absender: String = "", dienst: String = "", seit: Date? = nil, bis: Date? = nil) {
        self.text = text; self.absender = absender; self.dienst = dienst; self.seit = seit; self.bis = bis
    }
    public var aktiv: Bool { !absender.isEmpty || !dienst.isEmpty || seit != nil || bis != nil }
}

/// Archiv: zugestellte (oder von Hand weggelegte) Sendungen und Briefe – raus aus der Liste, aber weiter auffindbar.
/// Zugestelltes wandert nach einstellbaren Tagen von selbst hinein. Kopien liegen auf dem Gerät (die Quelle vergisst sie irgendwann),
/// der Archivstand je ID wird über Home Assistant abgeglichen.
public struct Archiv: Codable, Equatable, Sendable {
    public var sendungen: [Sendung] = []
    public var briefe: [Brief] = []
    /// Von Hand zurückgeholt (bis 2.8; ab 3.0 in `staende`)
    public var zurueckgeholt: [String] = []
    /// ID → archiviert ja/nein mit Zeit (für den Abgleich und damit Zurückgeholtes nicht gleich wieder automatisch wandert)
    public var staende: [String: ArchivStand] = [:]
    /// Höchstens so viele behalten (älteste fliegen raus)
    public static let hoechstens = 1000

    public init() {}

    enum CodingKeys: String, CodingKey { case sendungen, briefe, zurueckgeholt, staende }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sendungen = try c.decodeIfPresent([Sendung].self, forKey: .sendungen) ?? []
        briefe = try c.decodeIfPresent([Brief].self, forKey: .briefe) ?? []
        zurueckgeholt = try c.decodeIfPresent([String].self, forKey: .zurueckgeholt) ?? []
        staende = try c.decodeIfPresent([String: ArchivStand].self, forKey: .staende) ?? [:]
    }

    public static var datei: URL { DirektListe.ordner.appendingPathComponent("archiv.json") }

    public static func laden(aus datei: URL = Archiv.datei) -> Archiv {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? Data(contentsOf: datei)).flatMap { try? dec.decode(Archiv.self, from: $0) } ?? Archiv()
    }

    public func speichern(nach datei: URL = Archiv.datei) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? enc.encode(self).write(to: datei, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Gleiche Sendung: gleiche ID oder gleiche Nummer beim gleichen Dienst
    static func gleich(_ a: Sendung, _ b: Sendung) -> Bool {
        a.id == b.id || (!a.nummer.isEmpty && a.nummer.uppercased() == b.nummer.uppercased() && a.dienst == b.dienst)
    }

    public func enthaelt(_ s: Sendung) -> Bool {
        if let st = staende[s.id] { return st.archiv }
        let n = s.nummer.uppercased()
        if !n.isEmpty, let st = staende.values.filter({ $0.nummer == n }).max(by: { $0.zeit < $1.zeit }) { return st.archiv }
        return sendungen.contains { Self.gleich($0, s) }
    }

    public func enthaelt(_ b: Brief) -> Bool { staende[b.id]?.archiv ?? briefe.contains { $0.id == b.id } }

    /// Archiv-IDs (für Abfragen und Mitteilungen: nicht mehr nachsehen)
    public var nummern: Set<String> { Set(staende.values.filter { $0.archiv && !$0.nummer.isEmpty }.map(\.nummer)) }

    /// Ins Archiv legen (vorhandene Fassung wird ersetzt, neueste zuerst)
    public mutating func aufnehmen(_ s: Sendung, jetzt: Date = Date()) {
        kopieren(s)
        staende[s.id] = ArchivStand(archiv: true, zeit: jetzt, nummer: s.nummer.uppercased())
        zurueckgeholt.removeAll { $0 == s.id }
        kuerzen()
    }

    public mutating func aufnehmen(_ b: Brief, jetzt: Date = Date()) {
        kopieren(b)
        staende[b.id] = ArchivStand(archiv: true, zeit: jetzt)
        kuerzen()
    }

    public mutating func kopieren(_ s: Sendung) {
        sendungen.removeAll { Self.gleich($0, s) }
        sendungen.insert(s, at: 0)
        if sendungen.count > Self.hoechstens { sendungen = Array(sendungen.prefix(Self.hoechstens)) }
    }

    public mutating func kopieren(_ b: Brief) {
        briefe.removeAll { $0.id == b.id }
        briefe.insert(b, at: 0)
        if briefe.count > Self.hoechstens { briefe = Array(briefe.prefix(Self.hoechstens)) }
    }

    /// Nur die Kopie löschen (bleibt archiviert – taucht also nicht wieder in der Liste auf)
    public mutating func entfernen(_ s: Sendung) { sendungen.removeAll { Self.gleich($0, s) } }
    public mutating func entfernen(_ b: Brief) { briefe.removeAll { $0.id == b.id } }

    /// Zurück in die Liste – und dort bleiben (nicht gleich wieder automatisch archivieren)
    public mutating func zurueckholen(_ s: Sendung, jetzt: Date = Date()) {
        entfernen(s)
        let n = s.nummer.uppercased()
        for (id, st) in staende where st.archiv && !n.isEmpty && st.nummer == n { staende[id] = ArchivStand(archiv: false, zeit: jetzt, nummer: n) }
        staende[s.id] = ArchivStand(archiv: false, zeit: jetzt, nummer: n)
        zurueckgeholt = Array((zurueckgeholt.filter { $0 != s.id } + [s.id]).suffix(300))
    }

    public mutating func zurueckholen(_ b: Brief, jetzt: Date = Date()) {
        entfernen(b)
        staende[b.id] = ArchivStand(archiv: false, zeit: jetzt)
    }

    /// Zugestellte Pakete (letzte Meldung) und Briefe (angekündigt), die länger als [tage] Tage her sind, von selbst archivieren.
    /// Rückgabe: wie viele neu dazukamen
    @discardableResult
    public mutating func automatisch(_ alle: [Sendung], briefe neueBriefe: [Brief] = [], tage: Int, jetzt: Date = Date()) -> Int {
        let grenze = jetzt.addingTimeInterval(-Double(tage) * 86400)
        let neu = alle.filter { $0.fertig && $0.datum < grenze && !enthaelt($0) && staende[$0.id] == nil && !zurueckgeholt.contains($0.id) }
        let neuB = neueBriefe.filter { $0.datum < grenze && staende[$0.id] == nil }
        neu.forEach { aufnehmen($0, jetzt: jetzt) }
        neuB.forEach { aufnehmen($0, jetzt: jetzt) }
        if !neu.isEmpty { sendungen.sort { $0.datum > $1.datum } }
        if !neuB.isEmpty { briefe.sort { $0.datum > $1.datum } }
        return neu.count + neuB.count
    }

    /// Auf einem anderen Gerät Archiviertes: Kopie anlegen, sobald die Sendung bzw. der Brief hier bekannt ist
    public mutating func nachziehen(_ alle: [Sendung], briefe neueBriefe: [Brief]) {
        for s in alle where enthaelt(s) && !sendungen.contains(where: { Self.gleich($0, s) }) { kopieren(s) }
        for b in neueBriefe where enthaelt(b) && !briefe.contains(where: { $0.id == b.id }) { kopieren(b) }
    }

    /// Abgleich mit Home Assistant: neuere Stände von dort übernehmen; zurück kommt, was dort fehlt oder älter ist
    public mutating func abgleichen(mit server: [String: ArchivStand]) -> [String: ArchivStand] {
        for (id, st) in server where st.zeit > (staende[id]?.zeit ?? .distantPast) {
            staende[id] = st
            if !st.archiv {
                sendungen.removeAll { $0.id == id || (!st.nummer.isEmpty && $0.nummer.uppercased() == st.nummer) }
                briefe.removeAll { $0.id == id }
            }
        }
        kuerzen()
        return staende.filter { id, st in (server[id]?.zeit ?? .distantPast) < st.zeit }
    }

    mutating func kuerzen() {
        guard staende.count > 3000 else { return }
        staende = Dictionary(uniqueKeysWithValues: staende.sorted { $0.value.zeit > $1.value.zeit }.prefix(3000).map { ($0.key, $0.value) })
    }

    /// Suche in Name, Absender, Nummer und Dienst (nur Pakete; für Siri und ältere Aufrufer)
    public func suchen(_ text: String) -> [Sendung] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return sendungen }
        return sendungen.filter { Self.passt($0, t) }
    }

    static func passt(_ s: Sendung, _ t: String) -> Bool {
        [s.name, s.absender, s.nummer, s.dienstName, Dienst.name(s.dienst), s.notiz].contains { $0.localizedCaseInsensitiveContains(t) }
    }

    /// Pakete und Briefe mit Suche und Filter (Absender, Dienst/Briefe, Zeitraum), neueste zuerst
    public func eintraege(_ f: ArchivFilter = ArchivFilter()) -> [Abgelegt] {
        let t = f.text.trimmingCharacters(in: .whitespaces)
        let alle = sendungen.map(Abgelegt.sendung) + briefe.map(Abgelegt.brief)
        return alle.filter { e in
            if !f.dienst.isEmpty && e.dienst != f.dienst { return false }
            if !f.absender.isEmpty && e.absender.caseInsensitiveCompare(f.absender) != .orderedSame { return false }
            if let s = f.seit, e.datum < s { return false }
            if let b = f.bis, e.datum > b { return false }
            guard !t.isEmpty else { return true }
            switch e {
            case .sendung(let s): return Self.passt(s, t)
            case .brief(let b): return b.absender.localizedCaseInsensitiveContains(t) || b.kontoName.localizedCaseInsensitiveContains(t)
            }
        }.sorted { $0.datum > $1.datum }
    }

    /// Absender im Archiv (für den Filter), häufigste zuerst
    public var absenderListe: [String] {
        let namen = eintraege().map(\.absender).filter { !$0.isEmpty }
        let zahl = Dictionary(namen.map { ($0, 1) }, uniquingKeysWith: +)
        return zahl.keys.sorted { zahl[$0]! != zahl[$1]! ? zahl[$0]! > zahl[$1]! : $0.localizedCompare($1) == .orderedAscending }
    }

    /// Nach Monat gruppiert („Dezember 2026“), neueste zuerst
    public func nachMonat(_ liste: [Abgelegt], kalender: Calendar = .current) -> [(titel: String, eintraege: [Abgelegt])] {
        let g = Dictionary(grouping: liste) { e in kalender.dateComponents([.year, .month], from: e.datum) }
        return g.keys.sorted { ($0.year ?? 0, $0.month ?? 0) > ($1.year ?? 0, $1.month ?? 0) }.map { k in
            let d = kalender.date(from: k) ?? Date()
            return (d.formatted(.dateTime.month(.wide).year()), (g[k] ?? []).sorted { $0.datum > $1.datum })
        }
    }
}

/// Generischer Abgleich von Regeln (je ID gewinnt die neuere Zeit)
public enum RegelAbgleich {
    /// Ergebnis: zusammengeführte Regeln und die, die Home Assistant noch nicht (oder älter) hat
    public static func abgleichen(lokal: [AbsenderRegel], server: [String: AbsenderRegel]) -> (regeln: [AbsenderRegel], senden: [AbsenderRegel]) {
        var alle = Dictionary(lokal.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.zeit >= b.zeit ? a : b })
        for (id, r) in server where r.zeit > (alle[id]?.zeit ?? .distantPast) { alle[id] = r }
        let senden = alle.values.filter { r in (server[r.id]?.zeit ?? .distantPast) < r.zeit }
        return (alle.values.sorted { $0.zeit > $1.zeit }, senden.sorted { $0.zeit > $1.zeit })
    }
}
