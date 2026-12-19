import XCTest
@testable import PaketKern

final class AmazonTests: XCTestCase {
    let k: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    var jetzt: Date { k.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 10))! } // Samstag

    func testStufe() {
        XCTAssertEqual(Amazon.stufe("Bestellung aufgegeben")?.stufe, 1)
        XCTAssertEqual(Amazon.stufe("Versandt")?.stufe, 2)
        XCTAssertEqual(Amazon.stufe("Paket ist in der letzten Lieferstation angekommen")?.stufe, 2)
        XCTAssertEqual(Amazon.stufe("Ankunft heute")?.stufe, 3)
        XCTAssertEqual(Amazon.stufe("Wird heute zugestellt")?.stufe, 3)
        XCTAssertEqual(Amazon.stufe("Abholbereit")?.abholen, true)
        XCTAssertEqual(Amazon.stufe("Zugestellt: 17. Dezember")?.stufe, 4)
        XCTAssertNil(Amazon.stufe("Storniert"))
        XCTAssertNil(Amazon.stufe("Rückerstattung abgeschlossen"))
    }

    func testTag() {
        XCTAssertEqual(Amazon.tag("Ankunft heute", jetzt: jetzt, kalender: k), "2026-12-19")
        XCTAssertEqual(Amazon.tag("Ankunft morgen", jetzt: jetzt, kalender: k), "2026-12-20")
        XCTAssertEqual(Amazon.tag("Ankunft Montag", jetzt: jetzt, kalender: k), "2026-12-21")
        XCTAssertEqual(Amazon.tag("Lieferung 2. Jan.", jetzt: jetzt, kalender: k), "2027-01-02")
        XCTAssertEqual(Amazon.tag("Zugestellt: 17. Dezember", jetzt: jetzt, kalender: k), "2026-12-17")
        XCTAssertEqual(Amazon.tag("Versandt", jetzt: jetzt, kalender: k), "")
    }

    func testFensterUndHalt() {
        XCTAssertEqual(Amazon.fenster("Zustellung heute\n14:45 - 17:45\nAlle Bestellungen"), "14:45–17:45")
        XCTAssertEqual(Amazon.fenster("Ankunft morgen"), "")
        XCTAssertEqual(Amazon.halt("Aktualisiert vor 10 Sekunden Du bist der nächste Halt"), T("Du bist der nächste Halt"))
        XCTAssertEqual(Amazon.halt("Noch 4 Stopps entfernt"), T("Noch %1 Stopps", "4"))
        XCTAssertEqual(Amazon.halt("Nur noch 4 Zustellstopps"), "", "DHL-Text nicht als Amazon-Stopps lesen")
        var liste = DirektListe()
        var l = Amazon.Lieferung(bestellung: "302-1234567-7654321", artikel: "Bürste", status: "Zustellung heute", genauer: "Du bist der nächste Halt")
        l.fenster = "14:45–17:45"
        Amazon.uebernehmen([l], in: &liste, jetzt: jetzt, kalender: k)
        XCTAssertEqual(liste.sendungen[0].zeitfenster, "14:45–17:45")
        XCTAssertEqual(liste.sendungen[0].stand, "heute")
    }

    func testUebernehmen() {
        var liste = DirektListe()
        let l = [Amazon.Lieferung(bestellung: "302-1234567-7654321", artikel: "Bilderrahmen", status: "Ankunft heute",
                                  genauer: "Paket ist in der letzten Lieferstation angekommen", nummer: "DE1234567890", dienst: "Amazon"),
                 Amazon.Lieferung(bestellung: "302-0000000-1111111", artikel: "Alt", status: "Zugestellt: 2. Dezember"),
                 Amazon.Lieferung(bestellung: "302-0000000-2222222", artikel: "Weg", status: "Storniert")]
        XCTAssertTrue(Amazon.uebernehmen(l, in: &liste, jetzt: jetzt, kalender: k))
        XCTAssertEqual(liste.sendungen.count, 1, "Zugestelltes und Storniertes nicht neu anlegen")
        let s = liste.sendungen[0]
        XCTAssertEqual(s.nummer, "302-1234567-7654321")
        XCTAssertEqual(s.dienst, "amazon")
        XCTAssertEqual(s.absender, "Bilderrahmen")
        XCTAssertEqual(s.stand, "heute")
        XCTAssertEqual(s.stufe, 3)
        XCTAssertEqual(s.erwartet, "2026-12-19")
        XCTAssertEqual(s.statusText, "Paket ist in der letzten Lieferstation angekommen · Amazon DE1234567890")
        // gleicher Stand noch einmal: nichts Neues, kein doppeltes Ereignis
        XCTAssertFalse(Amazon.uebernehmen(l, in: &liste, jetzt: jetzt.addingTimeInterval(600), kalender: k))
        XCTAssertEqual(liste.sendungen[0].ereignisse.count, 1)
        // jetzt zugestellt
        let z = [Amazon.Lieferung(bestellung: "302-1234567-7654321", artikel: "Bilderrahmen", status: "Zugestellt: 19. Dezember")]
        Amazon.uebernehmen(z, in: &liste, jetzt: jetzt, kalender: k)
        XCTAssertEqual(liste.sendungen[0].stand, "zugestellt")
        // archiviert: bleibt in Ruhe
        XCTAssertFalse(Amazon.uebernehmen(l, in: &liste, ohne: ["302-1234567-7654321"], jetzt: jetzt, kalender: k))
    }

    func testVersandtSchlaegtBestelltInHA() {
        // Home Assistant kennt die Bestellung nur aus der Bestellmail (ohne Verlauf) → der Stand aus dem Konto gewinnt
        var liste = DirektListe()
        Amazon.uebernehmen([Amazon.Lieferung(bestellung: "302-1234567-7654321", artikel: "Test", status: "Versandt")], in: &liste, jetzt: jetzt, kalender: k)
        let ha = Sendung(id: "ha1", absender: "Test", nummer: "302-1234567-7654321", dienst: "amazon")
        let alle = zusammenfuehren(ha: [ha], direkt: liste.sendungen)
        XCTAssertEqual(alle.count, 1)
        XCTAssertEqual(alle[0].stufe, 2)
    }

    func testNummern() {
        XCTAssertEqual(Dienst.vonNummer("DE1234567890"), "amazon")
        XCTAssertEqual(Dienst.nummerIn("Trackingnummer DE1234567890"), "DE1234567890")
        XCTAssertEqual(Dienst.verfolgen("amazon", "302-1234567-7654321")?.absoluteString, "https://www.amazon.de/gp/your-account/order-details?orderID=302-1234567-7654321")
    }
}
