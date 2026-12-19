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
    public struct Stand: Sendable { public var sendungen: [Sendung]; public var personen: [Person] }

    /// „possible“ aus sensor.pakete_heute: Nummern oder Einträge mit number
    public static func nummern(_ wert: Any?) -> Set<String> {
        Set((wert as? [Any] ?? []).compactMap { e in (e as? String) ?? ((e as? [String: Any])?["number"] as? String) })
    }

    public static func personen(_ l: [[String: Any]]) -> [Person] {
        l.compactMap { p in
            guard let id = p["id"] as? String, id.hasPrefix("person.") else { return nil }
            return Person(id: id, name: (p["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(id.dropFirst(7)).capitalized)
        }.sorted { $0.name < $1.name }
    }

    public static func sendungen(_ zustaende: [[String: Any]], moeglich: Set<String> = []) -> [Sendung] {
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
            s.zoll = Hinweise.zoll(a["customs_amount"], a["customs_currency"] as? String)
            s.zollBar = a["customs_cash"] as? Bool ?? false
            s.geschenk = a["gift"] as? Bool ?? false
            s.ausgehend = a["outgoing"] as? Bool ?? false
            s.besitzer = a["owner"] as? String ?? ""
            s.vielleichtHeute = moeglich.contains(nummer)
            s.ereignisse = (a["events"] as? [[String: Any]] ?? []).map { e in
                Ereignis(zeit: datum(e["timestamp"]), text: e["text"] as? String ?? "", ort: e["location"] as? String ?? "")
            }
            return s
        }
        .sorted { $0.datum > $1.datum }
    }

    /// Nummern der Pakete mit gültigem Zustellcode (has_delivery_code) – den Code selbst gibt Paket Tracker nur per WebSocket heraus
    public static func codeNummern(_ zustaende: [[String: Any]]) -> [String] {
        zustaende.compactMap { z in
            guard (z["entity_id"] as? String ?? "").hasPrefix("sensor.paket_"), let a = z["attributes"] as? [String: Any],
                  a["has_delivery_code"] as? Bool == true, let n = a["number"] as? String, !n.isEmpty else { return nil }
            return n
        }
    }

    /// Nummer aus der App-Kennung („pt:<nummer>“) oder nil, wenn die Sendung nicht vom Paket Tracker kommt
    public static func nummer(_ id: String) -> String? { id.hasPrefix("pt:") ? String(id.dropFirst(3)) : nil }

    /// Paketdienst der App → parcel_tracker (unbekannt = an der Nummer erkennen)
    static func carrier(_ dienst: String) -> String { ["dhl", "dpd", "gls", "hermes", "ups"].contains(dienst) ? dienst : "auto" }
}

public extension HomeAssistant {
    /// Nur die Paket-Sensoren rendern lassen – ein paar Kilobyte statt der ganzen /api/states (MB, alle Geräte).
    /// „da“ = Paket Tracker eingerichtet. Braucht einen Admin-Token; sonst fällt die App auf /api/states zurück.
    static let paketVorlage = #"{%- set ns = namespace(l=[]) -%}{%- for s in states.sensor -%}{%- if s.entity_id.startswith('sensor.paket_') and s.attributes.number is defined -%}{%- set ns.l = ns.l + [{'entity_id': s.entity_id, 'state': s.state, 'last_changed': s.last_changed.isoformat(), 'attributes': s.attributes}] -%}{%- endif -%}{%- endfor -%}{%- set p = namespace(l=[]) -%}{%- for x in states.person -%}{%- set p.l = p.l + [{'id': x.entity_id, 'name': x.name}] -%}{%- endfor -%}{{ {'da': states.sensor.pakete_heute is not none, 'pakete': ns.l, 'personen': p.l, 'moeglich': state_attr('sensor.pakete_heute', 'possible') or []} | to_json }}"#

    /// Pakete und Personen aus „Paket Tracker“; nil = nicht eingerichtet (dann kommen die Pakete aus der Briefankündigung)
    func paketTracker(zeit: TimeInterval = 20) async throws -> PaketTracker.Stand? {
        let merk = basis + "|" + String(token.suffix(6)) // neuer Token kann Admin sein
        if PaketTrackerMerker.vorlageGeht(merk) {
            do {
                let d = try await anfrage("/api/template", methode: "POST", koerper: ["template": Self.paketVorlage], zeit: zeit)
                guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw HAFehler(status: -2) }
                let da = j["da"] as? Bool ?? false
                PaketTrackerMerker.setze(basis, da: da)
                guard da else { return nil }
                let pakete = j["pakete"] as? [[String: Any]] ?? []
                return PaketTracker.Stand(sendungen: await mitZustellcodes(PaketTracker.sendungen(pakete, moeglich: PaketTracker.nummern(j["moeglich"])), PaketTracker.codeNummern(pakete)),
                                          personen: PaketTracker.personen(j["personen"] as? [[String: Any]] ?? []))
            } catch let f as HAFehler where [400, 401, 403, 404, 405, -2].contains(f.status) {
                PaketTrackerMerker.vorlageGehtNicht(merk) // kein Admin-Token o. Ä.: ab jetzt der alte Weg
            }
        }
        let d = try await anfrage("/api/states", zeit: zeit)
        guard let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw HAFehler(status: -2) }
        let heute = l.first { $0["entity_id"] as? String == "sensor.pakete_heute" }
        PaketTrackerMerker.setze(basis, da: heute != nil)
        guard let heute else { return nil }
        let personen = l.filter { ($0["entity_id"] as? String ?? "").hasPrefix("person.") }.map {
            ["id": $0["entity_id"] ?? "", "name": ($0["attributes"] as? [String: Any])?["friendly_name"] ?? ""] as [String: Any]
        }
        return PaketTracker.Stand(sendungen: await mitZustellcodes(PaketTracker.sendungen(l, moeglich: PaketTracker.nummern((heute["attributes"] as? [String: Any])?["possible"])), PaketTracker.codeNummern(l)),
                                  personen: PaketTracker.personen(personen))
    }

    /// Zustellcodes eintragen (nur für Pakete, die einen haben – meist keins, dann keine Verbindung)
    func mitZustellcodes(_ sendungen: [Sendung], _ nummern: [String]) async -> [Sendung] {
        guard !nummern.isEmpty else { return sendungen }
        let codes = await zustellcodes(Array(nummern.prefix(10)))
        return sendungen.map { s in
            guard let n = PaketTracker.nummer(s.id), let c = codes[n] else { return s }
            var x = s; x.zustellcode = c; return x
        }
    }

    /// Zustellcodes über die WebSocket-Schnittstelle von Home Assistant (Befehl parcel_tracker/delivery_code); Fehler = keine Codes
    func zustellcodes(_ nummern: [String]) async -> [String: String] {
        guard var u = URLComponents(string: basis + "/api/websocket") else { return [:] }
        u.scheme = u.scheme == "https" ? "wss" : "ws"
        guard let url = u.url else { return [:] }
        var r = URLRequest(url: url)
        r.timeoutInterval = 8 // antwortet niemand, bricht receive() nach 8 s ab
        let t = URLSession.shared.webSocketTask(with: r)
        t.resume()
        defer { t.cancel(with: .normalClosure, reason: nil) }
        func senden(_ o: [String: Any]) async throws {
            try await t.send(.string(String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self)))
        }
        func empfangen() async throws -> [String: Any] {
            let d: Data
            switch try await t.receive() {
            case .string(let s): d = Data(s.utf8)
            case .data(let x): d = x
            @unknown default: d = Data()
            }
            return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        }
        do {
            _ = try await empfangen() // auth_required
            try await senden(["type": "auth", "access_token": token])
            guard try await empfangen()["type"] as? String == "auth_ok" else { return [:] }
            for (i, n) in nummern.enumerated() { try await senden(["id": i + 1, "type": "parcel_tracker/delivery_code", "number": n]) }
            var erg: [String: String] = [:]
            for _ in nummern {
                let a = try await empfangen()
                if let id = a["id"] as? Int, (1...nummern.count).contains(id), let c = (a["result"] as? [String: Any])?["code"] as? String, !c.isEmpty {
                    erg[nummern[id - 1]] = c
                }
            }
            return erg
        } catch {
            return [:]
        }
    }

    /// Ist „Paket Tracker“ eingerichtet? Aus dem letzten Abruf gemerkt, sonst einmal nachfragen
    func paketTrackerDa(zeit: TimeInterval = 8) async -> Bool {
        if let da = PaketTrackerMerker.da(basis) { return da }
        let da = (try? await anfrage("/api/states/sensor.pakete_heute", zeit: zeit)) != nil
        PaketTrackerMerker.setze(basis, da: da)
        return da
    }

    /// Besitzer setzen (person.… oder all)
    func besitzerSetzen(_ id: String, person: String) async throws {
        guard let n = PaketTracker.nummer(id) else { return }
        try await paketTrackerDienst("set_owner", ["number": n, "person": person])
    }
    func geschenkSetzen(_ id: String, _ geschenk: Bool) async throws {
        guard let n = PaketTracker.nummer(id) else { return }
        try await paketTrackerDienst("set_gift", ["number": n, "gift": geschenk])
    }
    /// Bestellung aus einer Mail bekommt die Sendungsnummer des Paketdienstes ("" = wieder entfernen)
    func sendungsnummerSetzen(_ id: String, nummer: String, dienst: String = "") async throws {
        guard let n = PaketTracker.nummer(id) else { return }
        try await paketTrackerDienst("set_tracking_number", ["number": n, "tracking_number": nummer, "carrier": PaketTracker.carrier(dienst)])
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
        guard let e = daSeit[basis], Date().timeIntervalSince(e.1) < 600 else { return nil }
        return e.0
    }
    static func setze(_ basis: String, da: Bool) { schloss.lock(); daSeit[basis] = (da, Date()); schloss.unlock() }
    static func vorlageGeht(_ basis: String) -> Bool { schloss.lock(); defer { schloss.unlock() }; return !ohneVorlage.contains(basis) }
    static func vorlageGehtNicht(_ basis: String) { schloss.lock(); ohneVorlage.insert(basis); schloss.unlock() }
}
