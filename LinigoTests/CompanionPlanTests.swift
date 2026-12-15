import XCTest
@testable import linigo

/// Trajet construit depuis un itinéraire de l'API : marches ajoutées, correspondances, reprise.
final class CompanionPlanTests: XCTestCase {
    private func place(_ id: String) -> [String: Any] { ["stopId": id, "name": "Arrêt \(id)", "lat": 50.5, "lon": 4.0] }

    private func ride(_ from: String, _ to: String, ref: String?, seated: Bool = false) -> [String: Any] {
        var r: [String: Any] = [
            "kind": "ride", "operator": "tec", "mode": "bus", "headsign": "Namur",
            "line": ["shortName": "4", "color": "#000000", "textColor": "#ffffff"],
            "from": ["place": place(from), "scheduledTime": "2026-12-15T08:00:00Z", "platform": "B"] as [String: Any],
            "to": ["place": place(to), "scheduledTime": "2026-12-15T08:20:00Z"] as [String: Any],
            "intermediate": [], "staySeated": seated,
        ]
        if let ref { r["train"] = ["ref": ref, "serviceDate": 20261215] as [String: Any] }
        return r
    }

    private func journey(_ legs: [[String: Any]]) throws -> Journey {
        let j: [String: Any] = ["id": "j", "departureTime": "2026-12-15T07:50:00Z", "arrivalTime": "2026-12-15T09:00:00Z",
                                "durationMinutes": 70, "transfers": 1, "legs": legs]
        return try JSONDecoder().decode(Journey.self, from: JSONSerialization.data(withJSONObject: j))
    }

    private func kinds(_ p: CompanionPlan) -> String { p.legs.map { $0.ride == nil ? "w" : "r" }.joined() }

    func testMarcheAjouteeAvantLaMonteeEtALaCorrespondance() throws {
        let p = try XCTUnwrap(CompanionPlan.forJourney(journey([ride("a", "b", ref: "1"), ride("b", "c", ref: "2")]), destination: "Maison"))
        XCTAssertEqual(kinds(p), "wrwr")
        XCTAssertEqual(p.legs[0].walk?.to.platform, "B")
        XCTAssertEqual(p.legs[2].walk?.deadline, "2026-12-15T08:00:00Z")
    }

    func testMemeVehiculeSansMarche() throws {
        let p = try XCTUnwrap(CompanionPlan.forJourney(journey([ride("a", "b", ref: "1"), ride("b", "c", ref: "2", seated: true)]), destination: nil))
        XCTAssertEqual(kinds(p), "wrr")
    }

    func testMarcheDeLItineraireGardee() throws {
        let walk: [String: Any] = ["kind": "walk", "from": place("x"), "to": place("a"), "distanceMeters": 320,
                                   "departureTime": "2026-12-15T07:50:00Z", "arrivalTime": "2026-12-15T07:54:00Z"]
        let p = try XCTUnwrap(CompanionPlan.forJourney(journey([walk, ride("a", "b", ref: "1")]), destination: nil))
        XCTAssertEqual(kinds(p), "wr")
        XCTAssertEqual(p.legs[0].walk?.meters, 320)
    }

    func testCourseSansReferenceImpossibleASuivre() throws {
        XCTAssertNil(CompanionPlan.forJourney(try journey([ride("a", "b", ref: nil)]), destination: nil))
    }

    func testTrajetReluApresFermeture() throws {
        var p = try XCTUnwrap(CompanionPlan.forJourney(journey([ride("a", "b", ref: "1")]), destination: "Maison"))
        p.current = 1
        p.boarded = true
        XCTAssertEqual(try JSONDecoder().decode(CompanionPlan.self, from: JSONEncoder().encode(p)), p)
    }
}
