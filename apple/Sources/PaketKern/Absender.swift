import Foundation

/// Art des Absenders eines Briefs (wird automatisch gesetzt, lässt sich beim Zuordnen ändern)
public enum BriefKategorie: String, Codable, CaseIterable, Sendable, Identifiable {
    case behoerde, bank, versicherung, gesundheit, telekommunikation, energie, werbung, sonstiges
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .behoerde: T("Behörde")
        case .bank: T("Bank")
        case .versicherung: T("Versicherung")
        case .gesundheit: T("Gesundheit")
        case .telekommunikation: T("Telekommunikation")
        case .energie: T("Energie")
        case .werbung: T("Werbung")
        case .sonstiges: T("Sonstiges")
        }
    }

    public var symbol: String {
        switch self {
        case .behoerde: "building.columns"
        case .bank: "banknote"
        case .versicherung: "umbrella"
        case .gesundheit: "cross.case"
        case .telekommunikation: "antenna.radiowaves.left.and.right"
        case .energie: "bolt"
        case .werbung: "megaphone"
        case .sonstiges: "envelope"
        }
    }

    /// Stichwörter (klein, Wortanfang) → Kategorie
    static let stichwoerter: [(String, BriefKategorie)] = [
        ("finanzamt", .behoerde), ("bezirksamt", .behoerde), ("landesamt", .behoerde), ("bundesamt", .behoerde), ("bundeszentralamt", .behoerde),
        ("hauptzollamt", .behoerde), ("zollamt", .behoerde), ("amtsgericht", .behoerde), ("landgericht", .behoerde), ("gericht", .behoerde),
        ("rentenversicherung", .behoerde), ("agentur für arbeit", .behoerde), ("bundesagentur", .behoerde), ("jobcenter", .behoerde),
        ("familienkasse", .behoerde), ("beitragsservice", .behoerde), ("polizei", .behoerde), ("bußgeld", .behoerde), ("bussgeld", .behoerde),
        ("standesamt", .behoerde), ("einwohner", .behoerde), ("stadtverwaltung", .behoerde), ("landkreis", .behoerde), ("kreisverwaltung", .behoerde),
        ("hansestadt", .behoerde), ("behörde", .behoerde), ("ministerium", .behoerde), ("senat", .behoerde), ("kfz-steuer", .behoerde),
        ("krankenkasse", .gesundheit), ("techniker", .gesundheit), ("aok", .gesundheit), ("barmer", .gesundheit), ("dak", .gesundheit),
        ("ikk", .gesundheit), ("bkk", .gesundheit), ("knappschaft", .gesundheit), ("hkk", .gesundheit), ("praxis", .gesundheit),
        ("zahnarzt", .gesundheit), ("klinik", .gesundheit), ("krankenhaus", .gesundheit), ("labor", .gesundheit), ("apotheke", .gesundheit),
        ("pflegekasse", .gesundheit), ("ärzt", .gesundheit),
        ("versicherung", .versicherung), ("allianz", .versicherung), ("huk", .versicherung), ("ergo", .versicherung), ("axa", .versicherung),
        ("debeka", .versicherung), ("generali", .versicherung), ("hansemerkur", .versicherung), ("signal iduna", .versicherung),
        ("devk", .versicherung), ("provinzial", .versicherung), ("r+v", .versicherung), ("zurich", .versicherung), ("gothaer", .versicherung),
        ("bank", .bank), ("sparkasse", .bank), ("volksbank", .bank), ("raiffeisen", .bank), ("ing-diba", .bank), ("comdirect", .bank),
        ("dkb", .bank), ("postbank", .bank), ("paypal", .bank), ("schufa", .bank), ("bausparkasse", .bank), ("visa", .bank), ("mastercard", .bank),
        ("telekom", .telekommunikation), ("vodafone", .telekommunikation), ("telefónica", .telekommunikation), ("telefonica", .telekommunikation),
        ("o2", .telekommunikation), ("1&1", .telekommunikation), ("congstar", .telekommunikation), ("kabel", .telekommunikation),
        ("mobilfunk", .telekommunikation), ("aldi talk", .telekommunikation),
        ("stadtwerke", .energie), ("vattenfall", .energie), ("e.on", .energie), ("eon", .energie), ("energie", .energie), ("strom", .energie),
        ("gasversorg", .energie), ("wasserwerk", .energie), ("hamburg wasser", .energie), ("enbw", .energie), ("rwe", .energie),
    ]

    /// Kategorie aus einem Text (Name oder Zeilen) – nil, wenn nichts passt
    public static func aus(_ text: String) -> BriefKategorie? {
        let k = text.lowercased()
        return stichwoerter.first { AbsenderErkennung.wortAnfang(k, $0.0) }?.1
    }
}

/// Eine Textzeile vom Umschlag mit Lage (0…1, y von oben)
public struct TextZeile: Codable, Hashable, Sendable {
    public var text: String
    public var x: Double
    public var y: Double
    public var breite: Double
    public var hoehe: Double
    public init(_ text: String, x: Double = 0.1, y: Double, breite: Double = 0.4, hoehe: Double = 0.03) {
        self.text = text; self.x = x; self.y = y; self.breite = breite; self.hoehe = hoehe
    }
}

/// Merkmale eines Briefs, aus denen beim Zuordnen eine Regel wird
public struct BriefMerkmale: Codable, Hashable, Sendable {
    public var woerter: [String] = []
    public var plz: [String] = []
    public var postfach: [String] = []
    public init(woerter: [String] = [], plz: [String] = [], postfach: [String] = []) { self.woerter = woerter; self.plz = plz; self.postfach = postfach }
}

/// Gelernt (beim Zuordnen von Hand) – wird über Home Assistant mit den anderen Geräten abgeglichen
public struct AbsenderRegel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kategorie: String
    public var woerter: [String]
    public var plz: [String]
    public var postfach: [String]
    public var zeit: Date
    public var geloescht = false

    public init(id: String = UUID().uuidString.lowercased(), name: String, kategorie: String, woerter: [String] = [], plz: [String] = [],
                postfach: [String] = [], zeit: Date = Date(), geloescht: Bool = false) {
        self.id = id; self.name = name; self.kategorie = kategorie; self.woerter = woerter; self.plz = plz; self.postfach = postfach
        self.zeit = zeit; self.geloescht = geloescht
    }

    /// Aus einem von Hand zugeordneten Brief: Namenswörter plus Merkmale vom Umschlag
    public static func lernen(name: String, kategorie: BriefKategorie, merkmale: BriefMerkmale?, zeit: Date = Date()) -> AbsenderRegel {
        let ausName = AbsenderErkennung.woerter(name)
        var w: [String] = []
        for x in ausName + (merkmale?.woerter ?? []) where !w.contains(x) { w.append(x) }
        return AbsenderRegel(name: name.trimmingCharacters(in: .whitespacesAndNewlines), kategorie: kategorie.rawValue, woerter: Array(w.prefix(6)),
                             plz: merkmale?.plz ?? [], postfach: merkmale?.postfach ?? [], zeit: zeit)
    }

    /// Kategorie für „nie als Absender“: der Name ist dann der Text, der nicht zählt (so geht der Abgleich ohne neue Integration)
    static let nie = "ignorieren"
    public static func nieAbsender(_ text: String) -> AbsenderRegel { AbsenderRegel(name: text.trimmingCharacters(in: .whitespacesAndNewlines), kategorie: nie) }
    public var istNie: Bool { kategorie == Self.nie }

    /// Für Home Assistant (POST /api/briefankuendigung/ablage)
    public var json: [String: Any] {
        let ms = Int(zeit.timeIntervalSince1970 * 1000)
        if geloescht { return ["geloescht": true, "zeit": ms] }
        return ["name": name, "kategorie": kategorie, "woerter": woerter, "plz": plz, "postfach": postfach, "zeit": ms]
    }

    public static func aus(id: String, _ j: JSON) -> AbsenderRegel? {
        guard let ms = j["zeit"]?.zahl else { return nil }
        let zeit = Date(timeIntervalSince1970: ms / 1000)
        if j["geloescht"]?.bool == true { return AbsenderRegel(id: id, name: "", kategorie: "", zeit: zeit, geloescht: true) }
        guard let name = j["name"]?.text, !name.isEmpty else { return nil }
        let liste: (String) -> [String] = { k in (j[k]?.liste ?? []).compactMap(\.text) }
        return AbsenderRegel(id: id, name: name, kategorie: j["kategorie"]?.text ?? "", woerter: liste("woerter"), plz: liste("plz"),
                             postfach: liste("postfach"), zeit: zeit)
    }
}

/// Ergebnis der Erkennung für einen Brief
public struct AbsenderErgebnis: Codable, Hashable, Sendable {
    /// Unter diesem Vertrauen steht „vermutlich: …“ statt eines festen Absenders
    public static let schwelle = 0.7

    public var name: String
    public var kategorie: BriefKategorie
    /// 0…1
    public var vertrauen: Double
    public var werbung: Bool
    /// absenderzeile · vermerk · regel · bekannt · firma · logo · hand
    public var quelle: String
    public var merkmale = BriefMerkmale()
    /// Weitere mögliche Namen fürs schnelle Zuordnen
    public var vorschlaege: [String] = []
    /// PLZ im Empfängerfeld (zum Lernen der eigenen PLZ)
    public var empfaengerPLZ: String?

    public init(name: String, kategorie: BriefKategorie, vertrauen: Double, werbung: Bool = false, quelle: String, merkmale: BriefMerkmale = BriefMerkmale(),
                vorschlaege: [String] = [], empfaengerPLZ: String? = nil) {
        self.name = name; self.kategorie = kategorie; self.vertrauen = vertrauen; self.werbung = werbung; self.quelle = quelle
        self.merkmale = merkmale; self.vorschlaege = vorschlaege; self.empfaengerPLZ = empfaengerPLZ
    }

    public var sicher: Bool { !name.isEmpty && vertrauen >= Self.schwelle }
    public var prozent: Int { Int((vertrauen * 100).rounded()) }
}

extension AbsenderErkennung {
    /// Großempfänger-Postleitzahlen (eigene PLZ einer Einrichtung)
    static let grossPLZ: [String: (String, BriefKategorie)] = [
        "50656": ("ARD ZDF Deutschlandradio Beitragsservice", .behoerde),
        "10704": ("Deutsche Rentenversicherung Bund", .behoerde),
        "53221": ("Bundeszentralamt für Steuern", .behoerde),
        "20907": ("Techniker Krankenkasse", .gesundheit),
    ]
    static let werbewoerter = ["werbung", "gewinnspiel", "gutschein", "rabatt", "sonderangebot", "angebot", "jetzt bestellen", "gratis", "kostenlos testen",
                               "nur für kurze zeit", "aktion", "katalog", "%"]
    static let vermerk = ["bei unzustellbarkeit", "if undeliverable", "rücksendung an", "zurück an", "rücksendeadresse", "absender:", "abs.:", "abs:"]
    static let stoppwoerter: Set<String> = ["gmbh", "mbh", "und", "der", "die", "das", "des", "für", "fuer", "von", "postfach", "straße", "strasse", "deutsche",
                                           "post", "entgelt", "bezahlt", "herrn", "frau", "familie", "co", "kg", "ag", "e.v.", "ihre", "ihr", "mit", "zum", "zur",
                                           "dialogpost", "infopost", "premiumadress", "service", "kundenservice", "postzentrum", "briefzentrum"]
    static let anrede = #"^(herrn?|frau|familie|fam\.|an |firma)\b"#

    /// Wort am Wortanfang („bank“ in „Hausbank“ nein, in „Bank Hamburg“ ja; „ärzt“ in „Ärztekammer“ ja)
    static func wortAnfang(_ text: String, _ w: String) -> Bool {
        text.range(of: "(^|[^a-zäöüß0-9])" + NSRegularExpression.escapedPattern(for: w), options: .regularExpression) != nil
    }

    /// Frankier-/Sortiercode statt Name („*12345/678901/P1/B234*“): mehr Ziffern als Buchstaben, mindestens drei („1&1“ bleibt ein Name)
    public static func istCode(_ text: String) -> Bool {
        let ziffern = text.filter(\.isNumber).count
        return ziffern >= 3 && ziffern > text.filter(\.isLetter).count
    }

    /// Fünfstellige Teile von Frankiercodes („*12345/…“) sind keine PLZ
    static func plzListe(_ text: String) -> [String] {
        let r = try? NSRegularExpression(pattern: #"(?<![\d/*])\d{5}(?![\d/*])"#)
        let ns = text as NSString
        return (r?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []).map { ns.substring(with: $0.range) }
    }

    static func postfaecher(_ text: String) -> [String] {
        let r = try? NSRegularExpression(pattern: #"(?i)postfach\s*(\d[\d ]{2,10}\d)"#)
        let ns = text as NSString
        return (r?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []).map {
            ns.substring(with: $0.range(at: 1)).replacingOccurrences(of: " ", with: "")
        }
    }

    /// Markante Wörter (klein, ≥ 3 Buchstaben, ohne Füllwörter, Straßen und Orte hinter einer PLZ)
    public static func woerter(_ text: String) -> [String] {
        let ohneOrt = text.replacingOccurrences(of: #"\d{5}\s+\p{L}[\p{L}\-]*"#, with: " ", options: .regularExpression)
        var erg: [String] = []
        for teil in ohneOrt.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "&+-.")).inverted) {
            let w = teil.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
            guard w.count >= 3, !istCode(w), w.rangeOfCharacter(from: .letters) != nil, !stoppwoerter.contains(w),
                  w.range(of: #"(str\.?|straße|strasse|weg|allee|platz|damm|ring|gasse)$"#, options: .regularExpression) == nil,
                  !erg.contains(w) else { continue }
            erg.append(w)
        }
        return erg
    }

    /// Steht im Text etwas, das laut Einstellungen nie Absender ist?
    public static func ausgeschlossen(_ text: String, _ regeln: [AbsenderRegel]) -> Bool {
        regeln.contains { !$0.geloescht && $0.istNie && text.localizedCaseInsensitiveContains($0.name) }
    }

    static func istPorto(_ k: String) -> Bool { porto.contains { k.contains($0) } }

    /// Name aus einer Absenderzeile: Teil vor dem ersten Trenner, ohne „Abs.:“; nil, wenn es nur Straße/Postfach/PLZ ist
    static func nameAus(_ zeile: String) -> String? {
        var z = zeile.replacingOccurrences(of: #"(?i)^\s*(absender|abs\.?)\s*:?\s*"#, with: "", options: .regularExpression)
        z = vorTrenner(z)
        let k = z.lowercased()
        guard z.count >= 3, !istCode(z), z.rangeOfCharacter(from: .letters) != nil, z.range(of: #"^\d"#, options: .regularExpression) == nil,
              !k.hasPrefix("postfach"), k.range(of: #"(str\.?|straße|strasse|weg|allee|platz)\s*\d"#, options: .regularExpression) == nil,
              !istPorto(k) else { return nil }
        return String(z.prefix(60))
    }

    /// Absender aus Zeilen mit Lage. Reihenfolge: a) Absenderzeile über dem Empfänger (kleine Schrift, PLZ ≠ eigene, Postfach),
    /// b) Rücksendeadresse/Vermerk, bekannte Absender, Firmenzusatz, Logo-Text, c) gelernte Regeln. Eigene Adresse zählt nie.
    public static func erkennen(_ eingabe: [TextZeile], regeln: [AbsenderRegel] = [], eigenePLZ: Set<String> = []) -> AbsenderErgebnis? {
        let zeilen = eingabe.map { var z = $0; z.text = z.text.trimmingCharacters(in: .whitespacesAndNewlines); return z }
            .filter { $0.text.count >= 2 }.sorted { $0.y < $1.y }
        guard !zeilen.isEmpty else { return nil }
        let klein = zeilen.map { $0.text.lowercased() }

        // Empfängerfeld: letzte Zeile „PLZ Ort“ (bzw. mit eigener PLZ) und bis zu 4 Zeilen direkt darüber in gleicher Spalte
        var eigen = Set<Int>()
        let ortZeile: Int? = zeilen.indices.last { i in
            let p = plzListe(zeilen[i].text)
            return p.contains { eigenePLZ.contains($0) } || (eigenePLZ.isEmpty && zeilen[i].text.range(of: #"^\d{5}\s+\p{L}"#, options: .regularExpression) != nil)
        }
        var empfaengerPLZ: String?
        var oben = 1.0
        if let o = ortZeile {
            eigen.insert(o)
            empfaengerPLZ = plzListe(zeilen[o].text).first
            oben = zeilen[o].y
            var i = o - 1
            while i >= 0, eigen.count < 5 {
                let z = zeilen[i], unten = zeilen[i + 1]
                // gleiche Spalte, dicht darüber, ähnlich groß, ohne (fremde) PLZ – die kleine Absenderzeile gehört nicht dazu
                // 0.65: Namen ohne Unterlängen („Kim Muster“) sind deutlich niedriger als „22111 Hamburg“
                guard abs(z.x - zeilen[o].x) < 0.08, unten.y - z.y < max(z.hoehe, unten.hoehe) * 2.6, z.hoehe >= zeilen[o].hoehe * 0.65,
                      plzListe(z.text).isEmpty else { break }
                eigen.insert(i); oben = z.y; i -= 1
            }
        }
        // Anrede und Zeilen mit eigener PLZ gehören auch zum Empfänger
        for i in zeilen.indices where klein[i].range(of: anrede, options: .regularExpression) != nil || plzListe(zeilen[i].text).contains(where: { eigenePLZ.contains($0) }) {
            eigen.insert(i)
        }
        let empfHoehe = eigen.isEmpty ? 0 : eigen.map { zeilen[$0].hoehe }.reduce(0, +) / Double(eigen.count)
        let fremd = zeilen.indices.filter { !eigen.contains($0) }
        let alles = fremd.map { klein[$0] }.joined(separator: "\n")

        // Werbung: Dialogpost/Infopost ist der Werbetarif der Post
        let werbePost = alles.contains("infopost") || alles.contains("dialogpost")
        let werbeTreffer = werbewoerter.filter { alles.contains($0) }.count
        let werbung = werbePost || werbeTreffer >= 2 || alles.contains("werbung")

        var kandidaten: [(name: String, vertrauen: Double, quelle: String, zeile: Int?)] = []
        // a) Absenderzeile direkt über dem Empfängerfeld, kleiner geschrieben – sonst irgendeine Zeile „Name · Straße · PLZ Ort“
        for i in fremd where !istPorto(klein[i]) {
            let z = zeilen[i]
            let ueber = ortZeile != nil && z.y < oben && oben - z.y < 0.3
            let kleiner = empfHoehe > 0 && z.hoehe < empfHoehe * 0.9
            let fremdePLZ = plzListe(z.text).contains { !eigenePLZ.contains($0) }
            let mitTrenner = trenner.contains { z.text.contains($0) }
            guard fremdePLZ || klein[i].contains("postfach") || (ueber && kleiner && mitTrenner), let name = nameAus(z.text) else { continue }
            let v = ueber && kleiner ? 0.82 : ueber ? 0.74 : mitTrenner && fremdePLZ ? 0.68 : 0.55
            kandidaten.append((name, v, "absenderzeile", i))
        }
        // b) Rücksendeadresse: Zeile nach „Bei Unzustellbarkeit zurück an“
        for i in fremd where vermerk.contains(where: { klein[i].contains($0) }) {
            if let r = klein[i].range(of: ":"), let name = nameAus(String(zeilen[i].text[r.upperBound...])) { kandidaten.append((name, 0.72, "vermerk", i)); continue }
            if let n = fremd.first(where: { $0 > i }), let name = nameAus(zeilen[n].text) { kandidaten.append((name, 0.72, "vermerk", n)) }
        }
        // bekannte Absender (Stichwort) und Großempfänger-PLZ
        for i in fremd where !istPorto(klein[i]) {
            if let name = bekannt.first(where: { wort(klein[i], $0.0) })?.1 {
                let teil = vorTrenner(zeilen[i].text)
                let erster = name.lowercased().split(separator: " ").first.map(String.init) ?? ""
                kandidaten.append((teil.count <= 45 && teil.lowercased().contains(erster) ? teil : name, 0.8, "bekannt", i))
            }
            for p in plzListe(zeilen[i].text) where !eigenePLZ.contains(p) {
                if let g = grossPLZ[p] { kandidaten.append((g.0, 0.76, "bekannt", i)) }
            }
        }
        // Firmenzusatz (GmbH, AG, Amt, Kasse …) und Logo-Text (größte Schrift oben, nicht Empfänger/Porto)
        for i in fremd where zeilen[i].text.count <= 60 && !istPorto(klein[i]) && zeilen[i].text.range(of: zusatz, options: .regularExpression) != nil {
            if let name = nameAus(zeilen[i].text) { kandidaten.append((name, 0.62, "firma", i)) }
        }
        if let logo = fremd.filter({ zeilen[$0].y < 0.45 && !istPorto(klein[$0]) && zeilen[$0].text.count <= 40 && plzListe(zeilen[$0].text).isEmpty })
            .max(by: { zeilen[$0].hoehe < zeilen[$1].hoehe }), empfHoehe == 0 || zeilen[logo].hoehe > empfHoehe * 1.2, let name = nameAus(zeilen[logo].text) {
            kandidaten.append((name, 0.5, "logo", logo))
        }
        kandidaten.removeAll { k in ausgeschlossen(k.name, regeln) || k.zeile.map { ausgeschlossen(zeilen[$0].text, regeln) } == true }
        // c) gelernte Regeln
        let fremdePLZ = Set(fremd.flatMap { plzListe(zeilen[$0].text) }).subtracting(eigenePLZ)
        let fremdePostfaecher = Set(fremd.flatMap { postfaecher(zeilen[$0].text) })
        let fremdeWoerter = Set(woerter(alles))
        var regelKategorie: BriefKategorie?
        var besteRegel: (AbsenderRegel, Double)?
        for r in regeln where !r.geloescht {
            let treffer = r.woerter.filter { fremdeWoerter.contains($0) }.count
            let anteil = r.woerter.isEmpty ? 0 : Double(treffer) / Double(r.woerter.count)
            var v = 0.0
            if r.postfach.contains(where: fremdePostfaecher.contains) { v = 0.96 }
            else if r.plz.contains(where: fremdePLZ.contains) && treffer >= 1 { v = 0.92 }
            else if treffer >= 2 && anteil >= 0.5 { v = 0.86 }
            else if treffer >= 1 && r.woerter.count == 1 { v = 0.8 }
            else if r.plz.contains(where: fremdePLZ.contains) { v = 0.55 }
            else if treffer >= 1 { v = 0.45 + 0.2 * anteil }
            if v > (besteRegel?.1 ?? 0) { besteRegel = (r, v) }
        }
        if let beste = besteRegel {
            kandidaten.append((beste.0.name, beste.1, "regel", nil))
            regelKategorie = BriefKategorie(rawValue: beste.0.kategorie)
        }

        // Auswahl: höchstes Vertrauen; stimmen zwei Wege überein, steigt es
        let sortiert = kandidaten.enumerated().sorted { a, b in
            a.element.vertrauen != b.element.vertrauen ? a.element.vertrauen > b.element.vertrauen : a.offset < b.offset
        }.map { $0.element }
        guard let bester = sortiert.first else {
            // kein Name – Merkmale trotzdem merken (daraus wird beim Zuordnen eine Regel)
            let m = BriefMerkmale(woerter: Array(woerter(alles).prefix(6)), plz: Array(fremdePLZ.sorted().prefix(3)), postfach: Array(fremdePostfaecher.sorted().prefix(2)))
            guard werbung || !m.plz.isEmpty || !m.postfach.isEmpty || !m.woerter.isEmpty else { return nil }
            return AbsenderErgebnis(name: "", kategorie: werbung ? .werbung : .sonstiges, vertrauen: 0, werbung: werbung, quelle: "", merkmale: m,
                                    empfaengerPLZ: empfaengerPLZ)
        }
        let b = bester.name.lowercased()
        let bestaetigt = sortiert.dropFirst().contains { k in
            let x = k.name.lowercased()
            return k.quelle != bester.quelle && (x.contains(b) || b.contains(x))
        }
        let vertrauen = min(0.98, bester.vertrauen + (bestaetigt ? 0.1 : 0))
        // Kategorie: Regel > Name > übrige Zeilen > Werbung
        let kategorie = (bester.quelle == "regel" ? regelKategorie : nil) ?? BriefKategorie.aus(bester.name) ?? BriefKategorie.aus(alles)
            ?? (werbung ? .werbung : .sonstiges)
        var vorschlaege: [String] = []
        for k in sortiert where !vorschlaege.contains(where: { $0.lowercased() == k.name.lowercased() }) { vorschlaege.append(k.name) }
        // Merkmale für eine spätere Regel: PLZ/Postfach der Absenderzeile (sonst aller fremden Zeilen), Wörter aus Name und dieser Zeile
        let quelle = bester.zeile.map { zeilen[$0].text } ?? ""
        let merkmale = BriefMerkmale(
            woerter: Array(woerter(bester.name + " " + quelle).prefix(6)),
            plz: Array((plzListe(quelle).filter { !eigenePLZ.contains($0) }.nilWennLeer ?? Array(fremdePLZ).sorted()).prefix(3)),
            postfach: Array((postfaecher(quelle).nilWennLeer ?? Array(fremdePostfaecher).sorted()).prefix(2)))
        return AbsenderErgebnis(name: bester.name, kategorie: kategorie, vertrauen: vertrauen, werbung: werbung, quelle: bester.quelle,
                                merkmale: merkmale, vorschlaege: Array(vorschlaege.prefix(4)), empfaengerPLZ: empfaengerPLZ)
    }

    /// Nur Text (ohne Lage, z. B. ältere Aufrufer): Zeilen untereinander
    public static func erkennen(text zeilen: [String], regeln: [AbsenderRegel] = [], eigenePLZ: Set<String> = []) -> AbsenderErgebnis? {
        erkennen(zeilen.enumerated().map { TextZeile($0.element, y: 0.1 + Double($0.offset) * 0.06) }, regeln: regeln, eigenePLZ: eigenePLZ)
    }
}

extension Array {
    var nilWennLeer: [Element]? { isEmpty ? nil : self }
}
