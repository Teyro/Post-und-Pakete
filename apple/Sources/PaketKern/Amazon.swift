import Foundation

/// Amazon-Bestellungen aus dem eigenen Konto (die App liest „Meine Bestellungen“ in einer unsichtbaren Web-Ansicht, siehe
/// App/AmazonKonto.swift). Hier nur das Auswerten der Texte – ohne Netz, getestet.
public enum Amazon {
    /// Eine Lieferung, wie sie auf amazon.de steht
    public struct Lieferung: Codable, Hashable, Sendable {
        public var bestellung: String
        public var artikel: String
        /// Kopfzeile der Lieferung: „Ankunft heute“, „Versandt“, „Zugestellt: 17. Dezember“ …
        public var status: String
        /// Aus der Sendungsverfolgung: „Paket ist in der letzten Lieferstation angekommen“
        public var genauer: String = ""
        /// Sendungsnummer und Dienst aus der Sendungsverfolgung („DE1234567890“, „Amazon“)
        public var nummer: String = ""
        public var dienst: String = ""
        public var verfolgen: String = ""
        /// Zustellcode (Einmalpasswort), falls Amazon die Lieferung nur gegen Code herausgibt
        public var code: String = ""
        /// Zeitfenster aus der Sendungsverfolgung („14:45–17:45“; die Liste kennt es nicht)
        public var fenster: String?

        public init(bestellung: String, artikel: String, status: String, genauer: String = "", nummer: String = "", dienst: String = "", verfolgen: String = "", code: String = "") {
            self.bestellung = bestellung; self.artikel = artikel; self.status = status; self.genauer = genauer
            self.nummer = nummer; self.dienst = dienst; self.verfolgen = verfolgen; self.code = code
        }
    }

    /// Etappe aus dem Text: 1 bestellt · 2 versandt · 3 heute/abholbereit · 4 zugestellt · nil = storniert/Rücksendung (nicht zeigen)
    public static func stufe(_ text: String) -> (stufe: Int, abholen: Bool)? {
        let t = text.lowercased()
        func hat(_ w: String...) -> Bool { w.contains { t.contains($0) } }
        if hat("storniert", "erstattet", "rücksendung", "rückerstattung", "zurückgegeben", "ersetzt") { return nil }
        if hat("zugestellt", "geliefert", "abgeholt") && !hat("wird heute zugestellt", "wird zugestellt") { return (4, false) }
        if hat("abholbereit", "zur abholung", "abholen", "abholstation", "locker") { return (3, true) }
        if hat("heute", "in zustellung", "zusteller", "wird zugestellt") { return (3, false) }
        if hat("versandt", "versendet", "unterwegs", "ankunft", "lieferstation", "verteilzentrum", "transport", "verspätet") { return (2, false) }
        return (1, false)
    }

    /// Zeitfenster aus der Sendungsverfolgung: „Zustellung heute 14:45 - 17:45“ → "14:45–17:45" (sonst "")
    public static func fenster(_ text: String) -> String {
        let muster = #"(?:Zustellung|Ankunft|Lieferung|Zeitfenster)[^0-9]{0,40}?(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})"#
        guard let r = text.range(of: muster, options: [.regularExpression, .caseInsensitive]) else { return "" }
        let zeiten = text[r].components(separatedBy: CharacterSet(charactersIn: "0123456789:").inverted).filter { $0.contains(":") }.suffix(2)
        return zeiten.count == 2 ? zeiten.joined(separator: "–") : ""
    }

    /// Live-Stopps am Zustelltag: „Du bist der nächste Halt“, „3 Stopps entfernt“ (sonst "")
    public static func halt(_ text: String) -> String {
        if text.range(of: #"nächste[rn]? (Halt|Stopp)"#, options: [.regularExpression, .caseInsensitive]) != nil { return T("Du bist der nächste Halt") }
        if let r = text.range(of: #"\b\d{1,3}\s+(Stopps|Halte)\b"#, options: .regularExpression) { return T("Noch %1 Stopps", String(text[r].prefix { $0.isNumber })) }
        return ""
    }

    /// Zustellcode aus dem Text der Seite: „Einmalpasswort für die Lieferung: 123456“, „Dein Zustellcode lautet 1234“, „OTP: …“
    public static func code(_ text: String) -> String {
        let muster = #"\b(?:Einmal-?\s?passwort|Einmalcode|Einmal-Code|Zustell-?code|Liefer-?code|OTP)[^0-9\n]{0,60}?(\d{4,8})(?!\d)"#
        guard let r = text.range(of: muster, options: [.regularExpression, .caseInsensitive]) else { return "" }
        return String(text[r].reversed().drop { !$0.isNumber }.prefix { $0.isNumber }.reversed())
    }

    /// Liefertag aus „Ankunft morgen“, „Ankunft Montag“, „Lieferung 22. Dezember“, „Zugestellt: 17. Dez.“ → "2026-12-22" (sonst "")
    public static func tag(_ text: String, jetzt: Date = Date(), kalender: Calendar = .current) -> String {
        let t = text.lowercased()
        let heute = kalender.startOfDay(for: jetzt)
        func iso(_ d: Date) -> String {
            let c = kalender.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        if t.contains("übermorgen") { return kalender.date(byAdding: .day, value: 2, to: heute).map(iso) ?? "" }
        if t.contains("morgen") { return kalender.date(byAdding: .day, value: 1, to: heute).map(iso) ?? "" }
        if t.contains("heute") { return iso(heute) }
        let monate = ["jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez"]
        if let r = t.range(of: #"(\d{1,2})\.\s*([a-zä]{3})"#, options: .regularExpression) {
            let teil = String(t[r])
            let tagZahl = Int(teil.prefix { $0.isNumber }) ?? 0
            if let m = monate.firstIndex(where: { teil.hasSuffix($0) }), tagZahl > 0 {
                let jahr = kalender.component(.year, from: jetzt)
                // „Zugestellt: 30. Dezember“ im Januar gehört ins Vorjahr, „Ankunft 2. Januar“ im Dezember ins nächste
                let kandidaten = [jahr - 1, jahr, jahr + 1].compactMap { kalender.date(from: DateComponents(year: $0, month: m + 1, day: tagZahl)) }
                if let d = kandidaten.min(by: { abs($0.timeIntervalSince(heute)) < abs($1.timeIntervalSince(heute)) }) { return iso(d) }
            }
        }
        let wochentage = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
        if let w = wochentage.firstIndex(where: { t.contains($0) }) {
            let jetztW = kalender.component(.weekday, from: heute) - 1
            let plus = (w - jetztW + 7) % 7
            return kalender.date(byAdding: .day, value: plus == 0 ? 7 : plus, to: heute).map(iso) ?? ""
        }
        return ""
    }

    /// Lieferungen in die direkt verfolgten Sendungen übernehmen (eine Sendung je Bestellung, Nummer = Bestellnummer wie in
    /// Home Assistant). Neues erst ab „bestellt/versandt“, schon Zugestelltes wird nicht neu angelegt. [ohne] = archivierte Bestellnummern. Gibt zurück, ob sich etwas geändert hat.
    /// shortcut: mehrere Lieferungen einer Bestellung werden zu einer (die am wenigsten weite zählt) – reicht für die Liste.
    @discardableResult
    public static func uebernehmen(_ lieferungen: [Lieferung], in liste: inout DirektListe, ohne: Set<String> = [], jetzt: Date = Date(), kalender: Calendar = .current) -> Bool {
        var geaendert = false
        let jeBestellung = Dictionary(grouping: lieferungen.filter { stufe($0.status + " " + $0.genauer) != nil }, by: \.bestellung)
        for (bestellung, teile) in jeBestellung.sorted(by: { $0.key < $1.key }) {
            guard let l = teile.min(by: { (stufe($0.status + " " + $0.genauer)?.stufe ?? 0) < (stufe($1.status + " " + $1.genauer)?.stufe ?? 0) }),
                  let (s, abholen) = stufe(l.status + " " + l.genauer) else { continue }
            let id = DirektListe.id("amazon", bestellung)
            if ohne.contains(bestellung) { continue } // archiviert
            let artikel = teile.map(\.artikel).filter { !$0.isEmpty }
            let name = artikel.count > 1 ? "\(artikel[0]) + \(artikel.count - 1)" : (artikel.first ?? "")
            var i = liste.sendungen.firstIndex { $0.id == id }
            if i == nil {
                if s == 4 { continue }
                liste.hinzufuegen(nummer: bestellung, dienst: "amazon", name: "", jetzt: jetzt)
                i = liste.sendungen.firstIndex { $0.id == id }
                geaendert = true
            }
            guard let i else { continue }
            var neu = liste.sendungen[i]
            if !name.isEmpty { neu.absender = name }
            neu.verfolgen = "https://www.amazon.de/gp/your-account/order-details?orderID=" + bestellung
            neu.stand = s == 4 ? "zugestellt" : (s == 3 ? (abholen ? "abholbereit" : "heute") : "unterwegs")
            let termin = tag(l.status, jetzt: jetzt, kalender: kalender)
            if !termin.isEmpty && s < 4 { neu.erwartet = termin }
            let text = [l.genauer.isEmpty ? l.status : l.genauer, l.nummer.isEmpty ? "" : "\(l.dienst.isEmpty ? "" : l.dienst + " ")\(l.nummer)"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            neu.statusText = text
            // ab „versandt“ ein Ereignis, damit die Etappe weiterspringt (Stufe 2 braucht einen Verlauf) – nur bei neuem Text
            if s >= 2, neu.ereignisse.first?.text != text { neu.ereignisse.insert(Ereignis(zeit: jetzt, text: text), at: 0) }
            neu.anbieter = "Amazon-Konto"
            if s == 3, let f = l.fenster ?? teile.compactMap(\.fenster).first, !f.isEmpty { neu.zeitfenster = f }
            neu.zustellcode = s < 4 ? (teile.map(\.code).first { !$0.isEmpty } ?? neu.zustellcode) : ""
            if neu != liste.sendungen[i] { neu.datum = jetzt; liste.sendungen[i] = neu; geaendert = true }
        }
        return geaendert
    }
}
