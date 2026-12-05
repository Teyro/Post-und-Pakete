import Foundation

/// Pakete aus der Home-Assistant-Integration „Paket Tracker“ (parcel_tracker, HACS) – ersetzt die Pakete aus
/// „Briefankündigung“, die dann nur noch Briefe liefert. Gelesen wird über die normalen Zustände
/// (sensor.paket_<nummer>), geändert über die Dienste parcel_tracker.*.
public enum PaketTracker {
    /// Zustand → Stand der App
    static func stand(_ zustand: String, tageBis: Int?) -> String {
        switch zustand {
        case "out_for_delivery": return "heute"
        case "awaiting_pickup": return "abholbereit"
        case "delivered": return "zugestellt"
        default: return tageBis == 0 ? "heute" : "unterwegs"
        }
    }

    static func datum(_ t: Any?) -> Date? {
        guard let s = t as? String, !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// Antwort von GET /api/states → Sendungen
    public static func sendungen(_ zustaende: [[String: Any]]) -> [Sendung] {
        zustaende.compactMap { z -> Sendung? in
            guard let id = z["entity_id"] as? String, id.hasPrefix("sensor.paket_"), let a = z["attributes"] as? [String: Any],
                  let nummer = a["number"] as? String, !nummer.isEmpty, let dienst = a["carrier"] as? String else { return nil }
            let zustand = z["state"] as? String ?? ""
            let tage = (a["days_until"] as? NSNumber)?.intValue
            let von = a["eta_from"] as? String ?? "", bis = a["eta_to"] as? String ?? ""
            var s = Sendung(id: "pt:" + nummer, datum: datum(a["last_update"]) ?? datum(z["last_changed"]) ?? Date(),
                            absender: a["name"] as? String ?? "", nummer: (a["tracking_ref"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? nummer, dienst: dienst)
            s.dienstName = (a["carrier_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Dienst.name(dienst)
            s.stand = stand(zustand, tageBis: tage)
            s.erwartet = a["eta_date"] as? String ?? ""
            s.zeitfenster = von.isEmpty ? "" : (bis.isEmpty ? von : "\(von)–\(bis)")
            s.verfolgen = a["tracking_url"] as? String ?? ""
            s.statusText = a["status_text"] as? String ?? ""
            s.problem = zustand == "exception"
            s.abholort = a["pickup_point"] as? String ?? ""
            s.abholfrist = a["pickup_until"] as? String ?? ""
            s.anbieter = "Paket Tracker"
            s.ereignisse = (a["events"] as? [[String: Any]] ?? []).map { e in
                Ereignis(zeit: datum(e["timestamp"]), text: e["text"] as? String ?? "", ort: e["location"] as? String ?? "")
            }
            return s
        }
        .sorted { $0.datum > $1.datum }
    }

    /// Nummer aus der App-Kennung („pt:<nummer>“) oder nil, wenn die Sendung nicht vom Paket Tracker kommt
    public static func nummer(_ id: String) -> String? { id.hasPrefix("pt:") ? String(id.dropFirst(3)) : nil }

    /// Paketdienst der App → parcel_tracker (unbekannt = an der Nummer erkennen)
    static func carrier(_ dienst: String) -> String { ["dhl", "dpd", "gls", "hermes", "ups"].contains(dienst) ? dienst : "auto" }
}

public extension HomeAssistant {
    /// Nur die Paket-Sensoren rendern lassen – ein paar Kilobyte statt der ganzen /api/states (MB, alle Geräte).
    /// „da“ = Paket Tracker eingerichtet. Braucht einen Admin-Token; sonst fällt die App auf /api/states zurück.
    static let paketVorlage = #"{%- set ns = namespace(l=[]) -%}{%- for s in states.sensor -%}{%- if s.entity_id.startswith('sensor.paket_') and s.attributes.number is defined -%}{%- set ns.l = ns.l + [{'entity_id': s.entity_id, 'state': s.state, 'last_changed': s.last_changed.isoformat(), 'attributes': s.attributes}] -%}{%- endif -%}{%- endfor -%}{{ {'da': states.sensor.pakete_heute is not none, 'pakete': ns.l} | to_json }}"#

    /// Pakete aus „Paket Tracker“; nil = nicht eingerichtet (dann kommen die Pakete aus der Briefankündigung)
    func paketTracker(zeit: TimeInterval = 20) async throws -> [Sendung]? {
        let merk = basis + "|" + String(token.suffix(6)) // neuer Token kann Admin sein
        if PaketTrackerMerker.vorlageGeht(merk) {
            do {
                let d = try await anfrage("/api/template", methode: "POST", koerper: ["template": Self.paketVorlage], zeit: zeit)
                guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw HAFehler(status: -2) }
                let da = j["da"] as? Bool ?? false
                PaketTrackerMerker.setze(basis, da: da)
                return da ? PaketTracker.sendungen(j["pakete"] as? [[String: Any]] ?? []) : nil
            } catch let f as HAFehler where [400, 401, 403, 404, 405, -2].contains(f.status) {
                PaketTrackerMerker.vorlageGehtNicht(merk) // kein Admin-Token o. Ä.: ab jetzt der alte Weg
            }
        }
        let d = try await anfrage("/api/states", zeit: zeit)
        guard let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw HAFehler(status: -2) }
        let da = l.contains { $0["entity_id"] as? String == "sensor.pakete_heute" }
        PaketTrackerMerker.setze(basis, da: da)
        return da ? PaketTracker.sendungen(l) : nil
    }

    /// Ist „Paket Tracker“ eingerichtet? Aus dem letzten Abruf gemerkt, sonst einmal nachfragen
    func paketTrackerDa(zeit: TimeInterval = 8) async -> Bool {
        if let da = PaketTrackerMerker.da(basis) { return da }
        let da = (try? await anfrage("/api/states/sensor.pakete_heute", zeit: zeit)) != nil
        PaketTrackerMerker.setze(basis, da: da)
        return da
    }

    func paketTrackerDienst(_ name: String, _ daten: [String: Any]) async throws {
        _ = try await anfrage("/api/services/parcel_tracker/" + name, methode: "POST", koerper: daten)
    }
}

/// Merkt sich je Home-Assistant-Adresse, ob Paket Tracker da ist und ob /api/template geht (Prozess-weit, 10 Minuten)
enum PaketTrackerMerker {
    private static let schloss = NSLock()
    nonisolated(unsafe) private static var daSeit: [String: (Bool, Date)] = [:]
    nonisolated(unsafe) private static var ohneVorlage: Set<String> = []

    static func da(_ basis: String) -> Bool? {
        schloss.lock(); defer { schloss.unlock() }
        guard let (da, seit) = daSeit[basis], Date().timeIntervalSince(seit) < 600 else { return nil }
        return da
    }
    static func setze(_ basis: String, da: Bool) { schloss.lock(); daSeit[basis] = (da, Date()); schloss.unlock() }
    static func vorlageGeht(_ basis: String) -> Bool { schloss.lock(); defer { schloss.unlock() }; return !ohneVorlage.contains(basis) }
    static func vorlageGehtNicht(_ basis: String) { schloss.lock(); ohneVorlage.insert(basis); schloss.unlock() }
}
