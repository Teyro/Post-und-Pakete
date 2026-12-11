import Foundation

/// Archiv: zugestellte (oder von Hand weggelegte) Sendungen – raus aus der Liste, aber weiter auffindbar.
/// Zugestellte wandern nach einstellbaren Tagen von selbst hinein. Liegt auf dem Gerät (wie die direkt verfolgten).
public struct Archiv: Codable, Equatable, Sendable {
    public var sendungen: [Sendung] = []
    /// Von Hand zurückgeholt: nicht wieder von selbst archivieren (IDs)
    public var zurueckgeholt: [String] = []
    /// Höchstens so viele behalten (älteste fliegen raus)
    public static let hoechstens = 1000

    public init() {}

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

    public func enthaelt(_ s: Sendung) -> Bool { sendungen.contains { Self.gleich($0, s) } }

    /// Ins Archiv legen (vorhandene Fassung wird ersetzt, neueste zuerst)
    public mutating func aufnehmen(_ s: Sendung) {
        sendungen.removeAll { Self.gleich($0, s) }
        zurueckgeholt.removeAll { $0 == s.id }
        sendungen.insert(s, at: 0)
        if sendungen.count > Self.hoechstens { sendungen = Array(sendungen.prefix(Self.hoechstens)) }
    }

    public mutating func entfernen(_ s: Sendung) { sendungen.removeAll { Self.gleich($0, s) } }

    /// Zurück in die Liste – und dort bleiben (nicht gleich wieder automatisch archivieren)
    public mutating func zurueckholen(_ s: Sendung) {
        entfernen(s)
        zurueckgeholt = Array((zurueckgeholt.filter { $0 != s.id } + [s.id]).suffix(300))
    }

    /// Zugestellte, deren letzte Meldung länger als [tage] Tage her ist, von selbst archivieren. Rückgabe: wie viele neu dazukamen
    @discardableResult
    public mutating func automatisch(_ alle: [Sendung], tage: Int, jetzt: Date = Date()) -> Int {
        let grenze = jetzt.addingTimeInterval(-Double(tage) * 86400)
        let neu = alle.filter { $0.fertig && $0.datum < grenze && !enthaelt($0) && !zurueckgeholt.contains($0.id) }
        neu.forEach { aufnehmen($0) }
        if !neu.isEmpty { sendungen.sort { $0.datum > $1.datum } }
        return neu.count
    }

    /// Suche in Name, Absender, Nummer und Dienst
    public func suchen(_ text: String) -> [Sendung] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return sendungen }
        return sendungen.filter { s in
            [s.name, s.absender, s.nummer, s.dienstName, Dienst.name(s.dienst), s.notiz].contains { $0.localizedCaseInsensitiveContains(t) }
        }
    }

    /// Nach Monat gruppiert („Dezember 2026“), neueste zuerst
    public func nachMonat(_ liste: [Sendung], kalender: Calendar = .current) -> [(titel: String, sendungen: [Sendung])] {
        let g = Dictionary(grouping: liste) { s in kalender.dateComponents([.year, .month], from: s.datum) }
        return g.keys.sorted { ($0.year ?? 0, $0.month ?? 0) > ($1.year ?? 0, $1.month ?? 0) }.map { k in
            let d = kalender.date(from: k) ?? Date()
            return (d.formatted(.dateTime.month(.wide).year()), (g[k] ?? []).sorted { $0.datum > $1.datum })
        }
    }
}
