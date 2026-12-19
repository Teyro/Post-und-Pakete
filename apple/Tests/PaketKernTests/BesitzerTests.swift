import XCTest
@testable import PaketKern

final class BesitzerTests: XCTestCase {
    /// Integration ≥ 1.12: Besitzer je Postfach und die Personen aus Home Assistant
    func testBesitzerJePostfach() {
        let j = JSON.lesen("""
        {"version": 4, "personen": [{"id": "person.a", "name": "A"}, {"id": "person.b", "name": "B"}],
         "briefe": [{"art": "paket", "id": "p1", "datum": 1766130000000, "sendung": "00340434161094015902", "dienst": "dhl", "besitzer": "person.b"},
                    {"art": "paket", "id": "p2", "datum": 1766130000000, "sendung": "JJD000390012345678", "dienst": "dhl", "besitzer": "all"},
                    {"art": "paket", "id": "p3", "datum": 1766130000000, "sendung": "1Z999AA10123456784", "dienst": "ups"}]}
        """)!
        let u = Uebersicht.aus(j)!
        XCTAssertEqual(u.sendungen.map(\.besitzer), ["person.b", "all", ""])
        XCTAssertEqual(u.personen.map(\.id), ["person.a", "person.b"])
    }

    /// Paket Tracker und Briefankündigung: gleiche Nummer nur einmal (Paket Tracker gewinnt), Fremdes nur bei „beide“
    func testQuellenOhneDoppelte() {
        let pt = [Sendung(id: "pt1", nummer: "00340434161094015902")]
        let brief = [Sendung(id: "b1", nummer: "00340434161094015902"), Sendung(id: "b2", nummer: "302-1234567-7654321", dienst: "amazon"),
                     Sendung(id: "b3", nummer: ""), Sendung(id: "d1", nummer: "1Z999AA10123456784", quelle: "direkt")]
        XCTAssertEqual(HomeAssistant.dazu(brief, zu: pt, beide: true).map(\.id), ["b2", "d1"])
        XCTAssertEqual(HomeAssistant.dazu(brief, zu: pt, beide: false).map(\.id), ["d1"])
    }
}
