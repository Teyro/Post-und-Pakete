import Foundation

/// Etappen einer Sendung in der Sprache des jeweiligen Paketdienstes – statt eines unbeschrifteten Balkens für alle.
/// Vier Schritte wie `Sendung.stufe` (1 angekündigt · 2 unterwegs · 3 Zustellung/Abholung · 4 zugestellt). Ohne Netz, getestet.
public enum Etappen {
    /// Namen der vier Etappen beim Dienst [dienst]; [abholen] = Paket geht in einen Shop/Automaten statt an die Tür
    public static func namen(_ dienst: String, abholen: Bool = false) -> [String] {
        let (a, b, c, d): (String, String, String, String) = switch dienst {
        case "dhl": (T("Angekündigt"), T("Im Paketzentrum"), abholen ? T("In Filiale/Packstation") : T("Zusteller unterwegs"), T("Zugestellt"))
        case "hermes", "hes": (T("Angekündigt"), T("Bei Hermes"), abholen ? T("Im PaketShop") : T("Zusteller unterwegs"), T("Zugestellt"))
        case "dpd": (T("Daten übermittelt"), T("Im Depot"), abholen ? T("Im Pickup Shop") : T("In Zustellung"), T("Zugestellt"))
        case "gls": (T("Angekündigt"), T("Im Depot"), abholen ? T("Im ParcelShop") : T("In Zustellung"), T("Zugestellt"))
        case "ups": (T("Label erstellt"), T("Unterwegs"), abholen ? T("Im Access Point") : T("Zustellung heute"), T("Zugestellt"))
        case "amazon": (T("Bestellt"), T("Versandt"), abholen ? T("In der Abholstation") : T("Wird heute zugestellt"), T("Zugestellt"))
        default: (T("Angekündigt"), T("Unterwegs"), abholen ? T("Zur Abholung") : T("In Zustellung"), T("Zugestellt"))
        }
        return [a, b, c, d]
    }

    /// Etappe, in der die Sendung gerade ist (ausgehende/zurückgeschickte: aus Sicht des Empfängers)
    public static func aktuell(_ s: Sendung) -> String {
        namen(s.dienst, abholen: s.stand == "abholbereit")[max(0, min(3, s.stufe - 1))]
    }

    /// Kurzform für die Liste: „Im Paketzentrum · 2/4“
    public static func kurz(_ s: Sendung) -> String { "\(aktuell(s)) · \(s.stufe)/4" }

    /// Sendungsnummer lesbar gruppiert, wie der Dienst sie druckt: DHL/Hermes/DPD/GLS in Vierergruppen,
    /// UPS „1Z 999 AA1 01 2345 6784“, Amazon „TBA 1234 5678 9012“; Unbekanntes bleibt, wie es ist
    public static func nummer(_ dienst: String, _ nummer: String) -> String {
        let n = nummer.replacingOccurrences(of: " ", with: "").uppercased()
        guard n.count > 6 else { return nummer }
        if dienst == "ups", n.hasPrefix("1Z"), n.count == 18 {
            // „1Z 999 AA1 01 2345 6784“ – Schritt für Schritt (sonst braucht der Compiler zu lange)
            let t = Array(n)
            var teile: [String] = []
            for (von, bis) in [(0, 2), (2, 5), (5, 8), (8, 10), (10, 14), (14, 18)] { teile.append(String(t[von..<bis])) }
            return teile.joined(separator: " ")
        }
        if n.hasPrefix("TBA") { return "TBA " + gruppen(String(n.dropFirst(3))) }
        guard n.allSatisfy({ $0.isNumber || $0.isLetter }) else { return nummer }
        return gruppen(n)
    }

    static func gruppen(_ s: String, _ breite: Int = 4) -> String {
        var t: [String] = [], rest = Substring(s)
        while !rest.isEmpty { t.append(String(rest.prefix(breite))); rest = rest.dropFirst(breite) }
        return t.joined(separator: " ")
    }

    /// „Letzte Meldung vor 3 Tagen“ / „Letzte Meldung heute, 9:41“ – nil ohne Verlauf oder wenn zugestellt
    public static func letzteMeldung(_ s: Sendung, jetzt: Date = Date(), kalender: Calendar = .current) -> String? {
        guard !s.fertig, let z = Hinweise.letzteBewegung(s) else { return nil }
        let tage = kalender.dateComponents([.day], from: kalender.startOfDay(for: z), to: kalender.startOfDay(for: jetzt)).day ?? 0
        let uhr = z.formatted(.dateTime.hour().minute())
        return switch tage {
        case ...0: T("Letzte Meldung heute, %1", uhr)
        case 1: T("Letzte Meldung gestern, %1", uhr)
        default: T("Letzte Meldung vor %1 Tagen", "\(tage)")
        }
    }
}
