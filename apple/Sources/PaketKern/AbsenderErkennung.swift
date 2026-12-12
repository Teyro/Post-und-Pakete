import Foundation
#if canImport(Vision)
import Vision
import CoreGraphics
import ImageIO
#endif

/// Absender eines Briefs aus dem Text auf dem Umschlag (die Ankündigungs-Mails der Deutschen Post nennen ihn meist nicht).
/// Reihenfolge: bekannte Absender (Ämter, Kassen, Banken …) → Absenderzeile über dem Adressfeld („Firma · Straße · PLZ Ort“)
/// → Zeile mit Firmenzusatz (GmbH, AG, e.V., Amt …). Nichts Passendes: nil – lieber „unbekannt“ als falsch.
public enum AbsenderErkennung {
    /// Stichwort (klein) → so wird es angezeigt, wenn die Zeile selbst nichts Besseres hergibt
    static let bekannt: [(String, String)] = [
        ("finanzamt", "Finanzamt"), ("rentenversicherung", "Deutsche Rentenversicherung"), ("bundesagentur für arbeit", "Bundesagentur für Arbeit"),
        ("agentur für arbeit", "Agentur für Arbeit"), ("jobcenter", "Jobcenter"), ("familienkasse", "Familienkasse"), ("beitragsservice", "ARD ZDF Deutschlandradio Beitragsservice"),
        ("techniker krankenkasse", "Techniker Krankenkasse"), ("aok", "AOK"), ("barmer", "Barmer"), ("dak", "DAK-Gesundheit"), ("ikk", "IKK"),
        ("knappschaft", "Knappschaft"), ("krankenkasse", "Krankenkasse"), ("sparkasse", "Sparkasse"), ("volksbank", "Volksbank"), ("commerzbank", "Commerzbank"),
        ("deutsche bank", "Deutsche Bank"), ("postbank", "Postbank"), ("ing-diba", "ING"), ("telekom", "Telekom"), ("vodafone", "Vodafone"),
        ("allianz", "Allianz"), ("huk-coburg", "HUK-COBURG"), ("ergo", "ERGO"), ("debeka", "Debeka"), ("hansemerkur", "HanseMerkur"), ("signal iduna", "Signal Iduna"),
        ("vattenfall", "Vattenfall"), ("stadtwerke", "Stadtwerke"), ("e.on", "E.ON"), ("adac", "ADAC"), ("bezirksamt", "Bezirksamt"), ("amtsgericht", "Amtsgericht"),
        ("landesamt", "Landesamt"), ("bundeszentralamt", "Bundeszentralamt für Steuern"), ("kfz-steuer", "Hauptzollamt"), ("hauptzollamt", "Hauptzollamt"),
    ]
    /// Zeilen mit diesen Wörtern gehören zum Porto/Postvermerk, nicht zum Absender
    static let porto = ["deutsche post", "entgelt bezahlt", "port payé", "premiumadress", "dialogpost", "infopost", "frankit", "pressepost", "warensendung",
                        "bei unzustellbarkeit", "if undeliverable", "www.", "http"]
    /// Rechtsformen als eigenes Wort, Branchenwörter am Wortende („Krankenkasse“ ja, „Kassel“ nein; „SE“ nicht in „Seidel“)
    static let zusatz = #"(?i)(\b(gmbh|ag|kg|mbh|se|ohg|gbr|ug|kgaa)\b|\be\.\s?v\.|(versicherung|bank|kasse|amt|verwaltung|institut|praxis|kanzlei)\b)"#

    /// Zeilen in Lesereihenfolge (oben nach unten) → Absender oder nil
    public static func absender(_ zeilen: [String]) -> String? {
        let saubere = zeilen.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 3 }
            .filter { z in let k = z.lowercased(); return !porto.contains { k.contains($0) } }
        // 1. bekannte Absender: die Zeile selbst („Finanzamt Hamburg-Nord“), wenn sie kurz ist, sonst der Name
        for z in saubere {
            let k = z.lowercased()
            if let name = bekannt.first(where: { wort(k, $0.0) })?.1 {
                let teil = vorTrenner(z)
                return teil.count <= 45 && teil.lowercased().contains(name.lowercased().split(separator: " ").first.map(String.init) ?? "") ? teil : name
            }
        }
        // 2. Absenderzeile: „Muster GmbH · Hauptstr. 1 · 12345 Stadt“ – der Teil vor dem ersten Trenner
        for z in saubere where z.range(of: #"\b\d{5}\b"#, options: .regularExpression) != nil && trenner.contains(where: { z.contains($0) }) {
            let teil = vorTrenner(z)
            if teil.count >= 3, teil.rangeOfCharacter(from: .letters) != nil, teil.range(of: #"^\d"#, options: .regularExpression) == nil { return teil }
        }
        // 3. Firmenzusatz
        for z in saubere where z.count <= 60 {
            if z.range(of: zusatz, options: .regularExpression) != nil && z.range(of: #"\b\d{5}\b"#, options: .regularExpression) == nil { return vorTrenner(z) }
        }
        return nil
    }

    static let trenner = [" · ", " • ", " | ", " – ", ", "]
    static func vorTrenner(_ z: String) -> String {
        var t = z
        for s in trenner { if let r = t.range(of: s) { t = String(t[..<r.lowerBound]) } }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,·•|–-")) // Punkt bleibt („e.V.“)
    }
    /// Wort als eigenes Wort („aok“ ja, „baoka“ nein)
    static func wort(_ text: String, _ w: String) -> Bool {
        text.range(of: "(^|[^a-zäöüß])" + NSRegularExpression.escapedPattern(for: w) + "($|[^a-zäöüß])", options: .regularExpression) != nil
    }

    #if canImport(Vision)
    /// Text auf dem Umschlagbild erkennen (auf dem Gerät mit Vision, Deutsch, ohne Internet) – Zeilen mit Lage, y von oben.
    /// Blockiert, also im Hintergrund aufrufen. Das Bild verlässt das Gerät nicht.
    public static func zeilen(ausBild daten: Data) -> [TextZeile] {
        guard let quelle = CGImageSourceCreateWithData(daten as CFData, nil), let bild = CGImageSourceCreateImageAtIndex(quelle, 0, nil) else { return [] }
        let anfrage = VNRecognizeTextRequest()
        anfrage.recognitionLevel = .accurate
        anfrage.recognitionLanguages = ["de-DE", "en-US"]
        anfrage.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(cgImage: bild).perform([anfrage])) != nil else { return [] }
        return (anfrage.results ?? []).compactMap { r in
            guard let t = r.topCandidates(1).first?.string else { return nil }
            let k = r.boundingBox
            return TextZeile(t, x: Double(k.minX), y: Double(1 - k.maxY), breite: Double(k.width), hoehe: Double(k.height))
        }
    }

    /// Nur der Name (bis 2.x)
    public static func ausBild(_ daten: Data) -> String? { erkennen(zeilen(ausBild: daten))?.name }
    #endif
}
