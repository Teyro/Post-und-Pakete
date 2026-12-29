import XCTest
@testable import PaketKern

/// 3.0: Absender mit Lage auf dem Umschlag, eigene Adresse, Regeln, Kategorie, Vertrauen, Werbung
final class AbsenderLageTests: XCTestCase {
    /// Fensterumschlag: Logo oben, Porto, kleine Absenderzeile über dem Empfängerfeld
    let finanzamt = [
        TextZeile("Finanzamt Hamburg-Nord", x: 0.6, y: 0.05, hoehe: 0.05),
        TextZeile("Deutsche Post", x: 0.7, y: 0.08, hoehe: 0.02),
        TextZeile("Entgelt bezahlt", x: 0.7, y: 0.11, hoehe: 0.02),
        TextZeile("Finanzamt Hamburg-Nord · Postfach 601080 · 22211 Hamburg", x: 0.1, y: 0.30, hoehe: 0.015),
        TextZeile("Herrn", x: 0.1, y: 0.34, hoehe: 0.025),
        TextZeile("Kim Muster", x: 0.1, y: 0.37, hoehe: 0.025),
        TextZeile("Musterweg 1", x: 0.1, y: 0.40, hoehe: 0.025),
        TextZeile("22111 Hamburg", x: 0.1, y: 0.43, hoehe: 0.025),
    ]

    func testAbsenderzeileUeberDemEmpfaenger() throws {
        for plz in [Set(["22111"]), []] {
            let e = try XCTUnwrap(AbsenderErkennung.erkennen(finanzamt, eigenePLZ: plz))
            XCTAssertEqual(e.name, "Finanzamt Hamburg-Nord")
            XCTAssertEqual(e.quelle, "absenderzeile")
            XCTAssertEqual(e.kategorie, .behoerde)
            XCTAssertTrue(e.sicher)
            XCTAssertGreaterThan(e.vertrauen, 0.9, "Absenderzeile und bekannter Absender stimmen überein")
            XCTAssertEqual(e.empfaengerPLZ, "22111")
            XCTAssertEqual(e.merkmale.plz, ["22211"])
            XCTAssertEqual(e.merkmale.postfach, ["601080"])
            XCTAssertFalse(e.werbung)
        }
    }

    func testEigeneAdresseNieAbsender() {
        let zeilen = [TextZeile("Kim Muster · Musterweg 1 · 22111 Hamburg", y: 0.3, hoehe: 0.015), TextZeile("Kim Muster", y: 0.36, hoehe: 0.025),
                      TextZeile("Musterweg 1", y: 0.39, hoehe: 0.025), TextZeile("22111 Hamburg", y: 0.42, hoehe: 0.025)]
        XCTAssertNil(AbsenderErkennung.erkennen(zeilen, eigenePLZ: ["22111"]))
    }

    func testFrankiercodeIstKeinAbsender() throws {
        let code = "*12345/678901/P1/B234*"
        var zeilen = [TextZeile(code, y: 0.33, hoehe: 0.015), TextZeile("Kim Muster", y: 0.36, hoehe: 0.025),
                      TextZeile("Musterweg 1", y: 0.39, hoehe: 0.025), TextZeile("22111 Hamburg", y: 0.42, hoehe: 0.025)]
        XCTAssertNil(AbsenderErkennung.erkennen(zeilen, eigenePLZ: ["22111"]), "weder Name noch PLZ oder Wörter zum Lernen")
        zeilen.append(TextZeile("Muster Möbel GmbH · Hauptstr. 3 · 20095 Hamburg", y: 0.30, hoehe: 0.015))
        let e = try XCTUnwrap(AbsenderErkennung.erkennen(zeilen, eigenePLZ: ["22111"]))
        XCTAssertEqual(e.name, "Muster Möbel GmbH")
        XCTAssertEqual(e.merkmale.plz, ["20095"])
        for name in ["H&M", "1&1", "E.ON", "Kfz24 GmbH", "Freie und Hansestadt Hamburg"] { XCTAssertFalse(AbsenderErkennung.istCode(name), name) }
        XCTAssertEqual(BriefKategorie.aus("Freie und Hansestadt Hamburg"), .behoerde)
        // schon in Home Assistant gespeicherter Code zählt als unbekannt
        let j = try XCTUnwrap(JSON.lesen(try JSONSerialization.data(withJSONObject: ["briefe": [["id": "x", "art": "brief", "datum": 1_800_000_000_000, "absender": code]]])))
        XCTAssertEqual(Uebersicht.aus(j)?.briefe.first?.absender, "")
    }

    /// Maße echter Fensterumschläge: Absenderzeile, darunter Frankierung und Code, Name ohne Unterlängen (niedrigere Zeile)
    func testFrankierungZwischenAbsenderUndEmpfaenger() throws {
        for (absender, code, anrede) in [(0.505, 0.62, 0.66), (0.43, 0.57, 0.645)] {
            let zeilen = [TextZeile("Muster GmbH, Hauptstr. 12, 80331 München", x: 0.11, y: absender, hoehe: 0.022),
                          TextZeile("0D 1234 5678 1B 400D 123F", x: 0.155, y: absender + 0.025, hoehe: 0.02),
                          TextZeile("DV 12.26 0,38 Deutsche Post", x: 0.135, y: absender + 0.05, hoehe: 0.022),
                          TextZeile("*12345/678901/P1/B234*", x: 0.11, y: code, hoehe: 0.02),
                          TextZeile("Herr", x: 0.11, y: anrede, hoehe: 0.025), TextZeile("Kim Muster", x: 0.11, y: anrede + 0.04, hoehe: 0.025),
                          TextZeile("Musterweg 32", x: 0.11, y: anrede + 0.08, hoehe: 0.034), TextZeile("22111 Hamburg", x: 0.11, y: anrede + 0.12, hoehe: 0.034)]
            for plz in [Set(["22111"]), []] {
                let e = try XCTUnwrap(AbsenderErkennung.erkennen(zeilen, eigenePLZ: plz))
                XCTAssertEqual(e.name, "Muster GmbH")
                XCTAssertEqual(e.quelle, "absenderzeile")
                XCTAssertGreaterThan(e.vertrauen, 0.9)
                XCTAssertEqual(e.merkmale.plz, ["80331"])
                XCTAssertFalse(e.werbung)
                let dialog = try XCTUnwrap(AbsenderErkennung.erkennen(zeilen + [TextZeile("DIALOGPOST", x: 0.26, y: absender + 0.08, hoehe: 0.02)], eigenePLZ: plz))
                XCTAssertTrue(dialog.werbung)
                XCTAssertEqual(dialog.kategorie, .werbung)
                XCTAssertEqual(dialog.name, "Muster GmbH")
            }
        }
    }

    func testWerbung() throws {
        let zeilen = [TextZeile("Möbelhaus Beispiel GmbH", y: 0.1, hoehe: 0.04), TextZeile("Dialogpost", x: 0.7, y: 0.12, hoehe: 0.02),
                      TextZeile("Jetzt 20 % Rabatt sichern!", y: 0.2, hoehe: 0.03), TextZeile("Kim Muster", y: 0.40, hoehe: 0.025),
                      TextZeile("Musterweg 1", y: 0.43, hoehe: 0.025), TextZeile("22111 Hamburg", y: 0.46, hoehe: 0.025)]
        let e = try XCTUnwrap(AbsenderErkennung.erkennen(zeilen, eigenePLZ: ["22111"]))
        XCTAssertTrue(e.werbung)
        XCTAssertEqual(e.kategorie, .werbung)
        XCTAssertEqual(e.name, "Möbelhaus Beispiel GmbH")
    }

    func testUnsicherWirdVermutlich() throws {
        let zeilen = [TextZeile("Beispielverein", y: 0.05, hoehe: 0.05), TextZeile("Kim Muster", y: 0.40, hoehe: 0.025),
                      TextZeile("Musterweg 1", y: 0.43, hoehe: 0.025), TextZeile("22111 Hamburg", y: 0.46, hoehe: 0.025)]
        let e = try XCTUnwrap(AbsenderErkennung.erkennen(zeilen))
        XCTAssertEqual(e.name, "Beispielverein")
        XCTAssertEqual(e.quelle, "logo")
        XCTAssertFalse(e.sicher)
        XCTAssertLessThan(e.vertrauen, AbsenderErgebnis.schwelle)
    }

    func testRegelLernenUndWiedererkennen() throws {
        let brief = [TextZeile("Postfach 12 34 56 · 20097 Hamburg", y: 0.3, hoehe: 0.015), TextZeile("Kim Muster", y: 0.36, hoehe: 0.025),
                     TextZeile("Musterweg 1", y: 0.39, hoehe: 0.025), TextZeile("22111 Hamburg", y: 0.42, hoehe: 0.025)]
        let vorher = try XCTUnwrap(AbsenderErkennung.erkennen(brief, eigenePLZ: ["22111"]), "Merkmale auch ohne Namen")
        XCTAssertEqual(vorher.name, "")
        XCTAssertEqual(vorher.merkmale.postfach, ["123456"])
        XCTAssertEqual(vorher.merkmale.plz, ["20097"])
        let regel = AbsenderRegel.lernen(name: "Hausverwaltung Nord", kategorie: .sonstiges, merkmale: vorher.merkmale)
        XCTAssertEqual(regel.woerter, ["hausverwaltung", "nord"])
        let danach = try XCTUnwrap(AbsenderErkennung.erkennen(brief, regeln: [regel], eigenePLZ: ["22111"]))
        XCTAssertEqual(danach.name, "Hausverwaltung Nord")
        XCTAssertEqual(danach.quelle, "regel")
        XCTAssertTrue(danach.sicher)
        var weg = regel; weg.geloescht = true
        XCTAssertEqual(AbsenderErkennung.erkennen(brief, regeln: [weg], eigenePLZ: ["22111"])?.name, "")
        // Rundreise über Home Assistant
        let j = try XCTUnwrap(JSON.lesen(try JSONSerialization.data(withJSONObject: regel.json)))
        let zurueck = try XCTUnwrap(AbsenderRegel.aus(id: regel.id, j))
        XCTAssertEqual(zurueck.name, regel.name)
        XCTAssertEqual(zurueck.postfach, ["123456"])
    }

    func testNieAlsAbsender() throws {
        let nie = AbsenderRegel.nieAbsender(" beispielwerbung ")
        let zeilen = [TextZeile("Beispielwerbung für dich", y: 0.05, hoehe: 0.05)] + finanzamt.dropFirst(4)
        XCTAssertEqual(AbsenderErkennung.erkennen(zeilen, eigenePLZ: ["22111"])?.name, "Beispielwerbung für dich")
        XCTAssertEqual(AbsenderErkennung.erkennen(zeilen, regeln: [nie], eigenePLZ: ["22111"])?.name, "")
        // andere Zeilen und das Adressfeld bleiben unberührt
        XCTAssertEqual(AbsenderErkennung.erkennen(finanzamt, regeln: [nie, .nieAbsender("Kim Muster")], eigenePLZ: ["22111"])?.name, "Finanzamt Hamburg-Nord")
        var weg = nie; weg.geloescht = true
        XCTAssertFalse(AbsenderErkennung.ausgeschlossen("Beispielwerbung", [weg]))
        // Rundreise über Home Assistant
        let j = try XCTUnwrap(JSON.lesen(try JSONSerialization.data(withJSONObject: nie.json)))
        XCTAssertEqual(AbsenderRegel.aus(id: nie.id, j)?.istNie, true)
    }

    func testNurText() throws {
        let e = try XCTUnwrap(AbsenderErkennung.erkennen(text: ["Deutsche Post", "Entgelt bezahlt", "Finanzamt Hamburg-Nord · Postfach 601080 · 22211 Hamburg", "Herrn", "Kim Muster"]))
        XCTAssertEqual(e.name, "Finanzamt Hamburg-Nord")
        XCTAssertTrue(e.sicher)
        XCTAssertEqual(BriefKategorie.aus("Techniker Krankenkasse"), .gesundheit)
        XCTAssertEqual(BriefKategorie.aus("Hamburger Sparkasse"), .bank)
        XCTAssertNil(BriefKategorie.aus("Kim Muster"))
    }
}

final class ArchivAbgleichTests: XCTestCase {
    let jetzt = Date(timeIntervalSince1970: 1_800_000_000)
    let tag: TimeInterval = 86400

    func testBriefeAbgleichFilter() throws {
        var a = Archiv()
        let alt = Brief(id: "b1", datum: jetzt.addingTimeInterval(-10 * tag), absender: "AOK")
        let neu = Brief(id: "b2", datum: jetzt.addingTimeInterval(-tag))
        XCTAssertEqual(a.automatisch([], briefe: [alt, neu], tage: 7, jetzt: jetzt), 1)
        XCTAssertTrue(a.enthaelt(alt))
        XCTAssertFalse(a.enthaelt(neu))
        // anderes Gerät: b2 archiviert (neu), b1 früher zurückgeholt (älter → bleibt archiviert)
        let senden = a.abgleichen(mit: ["b2": ArchivStand(archiv: true, zeit: jetzt), "b1": ArchivStand(archiv: false, zeit: jetzt.addingTimeInterval(-20 * tag))])
        XCTAssertTrue(a.enthaelt(neu))
        XCTAssertTrue(a.enthaelt(alt))
        XCTAssertEqual(Array(senden.keys), ["b1"])
        a.nachziehen([], briefe: [neu])
        XCTAssertEqual(a.briefe.map(\.id).sorted(), ["b1", "b2"])
        _ = a.abgleichen(mit: ["b1": ArchivStand(archiv: false, zeit: jetzt.addingTimeInterval(1))])
        XCTAssertFalse(a.enthaelt(alt))
        XCTAssertEqual(a.briefe.map(\.id), ["b2"])
        XCTAssertEqual(a.automatisch([], briefe: [alt], tage: 7, jetzt: jetzt), 0, "zurückgeholt bleibt in der Liste")

        a.aufnehmen(Sendung(id: "s1", datum: jetzt.addingTimeInterval(-40 * tag), absender: "Thalia", nummer: "h1", dienst: "hermes", stand: "zugestellt"), jetzt: jetzt)
        XCTAssertEqual(a.eintraege(ArchivFilter(dienst: "brief")).map(\.id), ["b2"])
        XCTAssertEqual(a.eintraege(ArchivFilter(absender: "thalia")).map(\.id), ["s1"])
        XCTAssertEqual(a.eintraege(ArchivFilter(seit: jetzt.addingTimeInterval(-30 * tag))).map(\.id), ["b2"])
        XCTAssertEqual(a.eintraege(ArchivFilter(text: "hermes")).map(\.id), ["s1"])
        XCTAssertTrue(a.nummern.contains("H1"))
        XCTAssertTrue(a.enthaelt(Sendung(id: "anders", nummer: "H1", dienst: "hermes")), "gleiche Nummer aus anderer Quelle")

        let j = try XCTUnwrap(JSON.lesen(try JSONSerialization.data(withJSONObject: ["archiv": ["x": ArchivStand(archiv: true, zeit: jetzt, nummer: "N1").json]])))
        XCTAssertEqual(AblageStand.aus(j).archiv["x"], ArchivStand(archiv: true, zeit: jetzt, nummer: "N1"))

        let datei = FileManager.default.temporaryDirectory.appendingPathComponent("archiv-\(UUID()).json")
        a.speichern(nach: datei)
        XCTAssertEqual(Archiv.laden(aus: datei), a)
    }

    func testRegelAbgleich() {
        let r1 = AbsenderRegel(id: "r1", name: "A", kategorie: "bank", zeit: jetzt)
        let r1neu = AbsenderRegel(id: "r1", name: "A neu", kategorie: "bank", zeit: jetzt.addingTimeInterval(5))
        let r2 = AbsenderRegel(id: "r2", name: "B", kategorie: "", zeit: jetzt)
        let (regeln, senden) = RegelAbgleich.abgleichen(lokal: [r1, r2], server: ["r1": r1neu])
        XCTAssertEqual(Set(regeln.map(\.name)), ["A neu", "B"])
        XCTAssertEqual(senden.map(\.id), ["r2"])
    }
}
