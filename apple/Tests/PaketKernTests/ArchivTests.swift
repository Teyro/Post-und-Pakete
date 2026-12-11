import XCTest
@testable import PaketKern

final class ArchivTests: XCTestCase {
    let jetzt = Date(timeIntervalSince1970: 1_800_000_000)

    func testAutomatischNachTagen() {
        var a = Archiv()
        let alt = Sendung(id: "a", datum: jetzt.addingTimeInterval(-10 * 86400), nummer: "1", dienst: "dhl", stand: "zugestellt")
        let frisch = Sendung(id: "b", datum: jetzt.addingTimeInterval(-2 * 86400), nummer: "2", dienst: "dhl", stand: "zugestellt")
        let unterwegs = Sendung(id: "c", datum: jetzt.addingTimeInterval(-30 * 86400), nummer: "3", dienst: "dhl", stand: "unterwegs")
        XCTAssertEqual(a.automatisch([alt, frisch, unterwegs], tage: 7, jetzt: jetzt), 1)
        XCTAssertTrue(a.enthaelt(alt))
        XCTAssertFalse(a.enthaelt(frisch))
        XCTAssertFalse(a.enthaelt(unterwegs), "nur Zugestellte von selbst")
        XCTAssertEqual(a.automatisch([alt], tage: 7, jetzt: jetzt), 0, "nicht doppelt")
        a.zurueckholen(alt)
        XCTAssertFalse(a.enthaelt(alt))
        XCTAssertEqual(a.automatisch([alt], tage: 7, jetzt: jetzt), 0, "zurückgeholt bleibt in der Liste")
        a.aufnehmen(alt)
        XCTAssertTrue(a.enthaelt(alt), "von Hand geht es wieder hinein")
    }

    func testGleicheNummerAndereID() {
        var a = Archiv()
        a.aufnehmen(Sendung(id: "x", nummer: "1z999aa10123456784", dienst: "ups", stand: "zugestellt"))
        XCTAssertTrue(a.enthaelt(Sendung(id: "y", nummer: "1Z999AA10123456784", dienst: "ups")))
        a.entfernen(Sendung(id: "y", nummer: "1Z999AA10123456784", dienst: "ups"))
        XCTAssertTrue(a.sendungen.isEmpty)
    }

    func testSucheUndSpeichern() throws {
        var a = Archiv()
        a.aufnehmen(Sendung(id: "a", absender: "Thalia", name: "Bücher", nummer: "00340434161094015902", dienst: "dhl", stand: "zugestellt"))
        a.aufnehmen(Sendung(id: "b", name: "Kaffee", nummer: "H1", dienst: "hermes", stand: "zugestellt"))
        XCTAssertEqual(a.suchen("thalia").map(\.id), ["a"])
        XCTAssertEqual(a.suchen("hermes").map(\.id), ["b"])
        XCTAssertEqual(a.suchen("").count, 2)
        let datei = FileManager.default.temporaryDirectory.appendingPathComponent("archiv-\(UUID()).json")
        a.speichern(nach: datei)
        XCTAssertEqual(Archiv.laden(aus: datei).sendungen.map(\.id), ["b", "a"])
    }
}
