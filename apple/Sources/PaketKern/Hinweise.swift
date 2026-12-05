import Foundation

/// Hinweise zu Sendungen: hängt fest, Abholfrist läuft ab, Morgen-Überblick, Geschenk, Nachforschung – ohne Netz, getestet
public enum Hinweise {
    /// Ab so vielen Tagen ohne neue Meldung gilt ein Paket als „hängt fest“
    public static let stocktAbTagen = 3

    /// Letzte echte Bewegung (jüngstes Ereignis); ohne Verlauf nil
    public static func letzteBewegung(_ s: Sendung) -> Date? { s.ereignisse.compactMap(\.zeit).max() }

    /// Seit wie vielen ganzen Tagen sich ein unterwegs-Paket nicht bewegt hat – nil, wenn es nicht festhängt
    public static func stocktSeit(_ s: Sendung, jetzt: Date = Date()) -> Int? {
        guard !s.fertig, s.stand == "unterwegs", let b = letzteBewegung(s) else { return nil }
        let tage = Int(jetzt.timeIntervalSince(b) / 86400)
        return tage >= stocktAbTagen ? tage : nil
    }

    /// Nachforschungsauftrag bzw. Kontakt beim Paketdienst
    public static func nachforschung(_ dienst: String) -> URL? {
        let adresse: String? = switch dienst {
        case "dhl": "https://www.dhl.de/de/privatkunden/kundenservice/nachforschungsauftrag.html"
        case "hermes", "hes": "https://www.myhermes.de/empfangen/sendungsverfolgung/sendungsinformation/"
        case "dpd": "https://www.dpd.com/de/de/support/"
        case "gls": "https://gls-group.com/DE/de/service-kontakt/"
        case "ups": "https://www.ups.com/de/de/support/file-a-claim.page"
        case "amazon": "https://www.amazon.de/gp/css/order-history"
        default: nil
        }
        return adresse.flatMap(URL.init(string:))
    }

    /// Abholfrist endet heute oder morgen (Paket liegt bereit)
    public static func abholfristBald(_ s: Sendung, jetzt: Date = Date(), kalender: Calendar = .current) -> Bool {
        guard s.stand == "abholbereit", !s.erledigt, let frist = Texte.tagAus(s.abholfrist, kalender: kalender) else { return false }
        let tage = kalender.dateComponents([.day], from: kalender.startOfDay(for: jetzt), to: kalender.startOfDay(for: frist)).day ?? 99
        return (0...1).contains(tage)
    }

    /// Zeitpunkt für die Abhol-Erinnerung: am Vortag der Frist um 18 Uhr (liegt der schon zurück: nil)
    public static func abholErinnerung(_ s: Sendung, jetzt: Date = Date(), kalender: Calendar = .current) -> Date? {
        guard s.stand == "abholbereit", !s.erledigt, let frist = Texte.tagAus(s.abholfrist, kalender: kalender),
              let vortag = kalender.date(byAdding: .day, value: -1, to: frist),
              let zeit = kalender.date(bySettingHour: 18, minute: 0, second: 0, of: vortag), zeit > jetzt else { return nil }
        return zeit
    }

    /// Titel unter Berücksichtigung von Geschenken: verborgen nur „🎁 Geschenk“
    public static func titel(_ s: Sendung, geschenkeVerbergen: Bool) -> String {
        geschenkeVerbergen ? s.titel : s.echterTitel
    }

    /// Morgen-Überblick: „2 Pakete heute: DHL 10–13 Uhr, Hermes · 1 liegt zur Abholung“ – nil, wenn heute nichts ansteht
    public static func morgen(_ sendungen: [Sendung], jetzt: Date = Date(), kalender: Calendar = .current, geschenkeVerbergen: Bool = true) -> String? {
        let heute = sendungen.filter { $0.kommtHeute(jetzt: jetzt, kalender: kalender) && $0.stand != "abholbereit" }
        let abholen = sendungen.filter { $0.stand == "abholbereit" && !$0.erledigt }
        var teile: [String] = []
        if !heute.isEmpty {
            let liste = heute.map { s in
                [s.dienstName, s.zeitfenster.isEmpty ? "" : T("%1 Uhr", s.zeitfenster), s.zoll.isEmpty ? "" : T("Zoll %1", s.zoll)]
                    .filter { !$0.isEmpty }.joined(separator: " ")
            }
            teile.append((heute.count == 1 ? T("1 Paket heute") : T("%1 Pakete heute", "\(heute.count)")) + ": " + liste.joined(separator: ", "))
        }
        if !abholen.isEmpty { teile.append(abholen.count == 1 ? T("1 liegt zur Abholung") : T("%1 liegen zur Abholung", "\(abholen.count)")) }
        return teile.isEmpty ? nil : teile.joined(separator: " · ")
    }

    /// Zoll aus Paket Tracker („12.4“, „EUR“) → „12,40 €“
    public static func zoll(_ betrag: Any?, _ waehrung: String?) -> String {
        let wert: Double? = (betrag as? NSNumber)?.doubleValue ?? (betrag as? String).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard let wert, wert > 0 else { return "" }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "de_DE")
        f.currencyCode = (waehrung ?? "").isEmpty ? "EUR" : waehrung
        return f.string(from: NSNumber(value: wert)) ?? String(format: "%.2f %@", wert, waehrung ?? "EUR")
    }
}
