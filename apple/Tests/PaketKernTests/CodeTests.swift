import XCTest
@testable import PaketKern

final class CodeTests: XCTestCase {
    func testZustellcodeAusText() {
        XCTAssertEqual(Amazon.code("Dein Einmalpasswort für die Lieferung: 482913"), "482913")
        XCTAssertEqual(Amazon.code("Einmal-Passwort (OTP)\n7731"), "")  // Zeilenumbruch: nicht über Absätze hinweg raten
        XCTAssertEqual(Amazon.code("Zustellcode lautet 7731."), "7731")
        XCTAssertEqual(Amazon.code("OTP: 123456 bereithalten"), "123456")
        XCTAssertEqual(Amazon.code("Ankunft heute, Bestellnr. 302-1234567-7654321"), "")
        XCTAssertEqual(Amazon.code("Hotpot 12345"), "")
    }

    func testCodeDerSendung() {
        var s = Sendung(id: "a", nummer: "1", dienst: "amazon", stand: "heute")
        XCTAssertNil(s.code)
        s.zustellcode = "4711"
        XCTAssertEqual(s.code, "4711")
        s.stand = "zugestellt"
        XCTAssertNil(s.code, "nach der Zustellung kein Code mehr")
        s.stand = "abholbereit"; s.abholcode = "999"; s.abholort = "Packstation 1"
        XCTAssertEqual(s.code, "999", "an der Abholstelle zählt der Abholcode")
    }

    func testLiveAuswahl() {
        var mitCode = Sendung(id: "c", nummer: "2", stand: "heute"); mitCode.zustellcode = "1234"
        let ohne = Sendung(id: "o", nummer: "3", stand: "heute")
        let morgen = Sendung(id: "m", nummer: "4", stand: "unterwegs")
        let heute = [mitCode, ohne], alle = [mitCode, ohne, morgen]
        XCTAssertEqual(LiveAuswahl.auswahl(heute: heute, alle: alle, modus: "alle", an: [], aus: []).map(\.id), ["c", "o"])
        XCTAssertEqual(LiveAuswahl.auswahl(heute: heute, alle: alle, modus: "code", an: [], aus: []).map(\.id), ["c"])
        XCTAssertEqual(LiveAuswahl.auswahl(heute: heute, alle: alle, modus: "aus", an: ["m"], aus: []).map(\.id), ["m"])
        XCTAssertEqual(LiveAuswahl.auswahl(heute: heute, alle: alle, modus: "alle", an: [], aus: ["o"]).map(\.id), ["c"])
    }

    func testBestellnummernNichtAbfragen() async {
        XCTAssertTrue(Dienst.istBestellnummer("302-1234567-7654321"))
        XCTAssertFalse(Dienst.istBestellnummer("TBA301234567890"))
        var l = DirektListe()
        l.hinzufuegen(nummer: "302-1234567-7654321", dienst: "amazon", name: "x")
        var k = Schluessel(); k.ship24 = "x"; k.oeffentlich = false
        // ohne Netz: käme eine Abfrage zustande, gäbe es einen Fehler-Eintrag – hier darf gar nichts passieren
        let aenderungen = await l.aktualisieren(Verfolgung(schluessel: k))
        XCTAssertTrue(aenderungen.isEmpty)
    }
}
