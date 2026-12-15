import XCTest
@testable import linigo

/// Itinéraire en L (WalkGuideTest.kt d'Android) : 200 m vers l'est, puis à gauche 100 m vers le nord.
final class WalkGuideTests: XCTestCase {
    private func p(_ east: Double, _ north: Double) -> LatLon {
        LatLon(lat: 50.5 + north / 110_540, lon: 4 + east / (111_320 * cos(50.5 * .pi / 180)))
    }

    private var end: LatLon { p(200, 100) }

    private var route: WalkRoute {
        let start = p(0, 0), corner = p(200, 0)
        return WalkRoute(
            distanceMeters: 300, durationSeconds: 225,
            coordinates: [start, corner, end].map { [$0.lon, $0.lat] },
            steps: [
                WalkStep(maneuver: "depart", name: "Rue A", way: "street", distanceMeters: 200, index: 0, lat: start.lat, lon: start.lon),
                WalkStep(maneuver: "left", name: "Rue B", way: "street", distanceMeters: 100, index: 1, lat: corner.lat, lon: corner.lon),
                WalkStep(maneuver: "arrive", name: nil, way: "street", distanceMeters: 0, index: 2, lat: end.lat, lon: end.lon),
            ]
        )
    }

    func testProchaineManoeuvreEtDistance() throws {
        let w = WalkGuide(route: route, target: end).update(p(50, 3), accuracy: 5)
        XCTAssertEqual(w.step, 1)
        XCTAssertEqual(try XCTUnwrap(w.toManeuver), 150, accuracy: 2)
        XCTAssertEqual(w.metersLeft, 250, accuracy: 2)
        XCTAssertFalse(w.offRoute)
        XCTAssertFalse(w.arrived)
    }

    func testApresLeVirageVersLArrivee() throws {
        let g = WalkGuide(route: route, target: end)
        _ = g.update(p(150, 0), accuracy: 5)
        let w = g.update(p(201, 40), accuracy: 5)
        XCTAssertEqual(w.step, 2)
        XCTAssertEqual(try XCTUnwrap(w.toManeuver), 60, accuracy: 2)
    }

    func testHorsItineraireDemandeUnRecalcul() {
        let g = WalkGuide(route: route, target: end)
        _ = g.update(p(50, 0), accuracy: 5)
        _ = g.update(p(60, -90), accuracy: 5)
        XCTAssertFalse(g.needsReroute)
        _ = g.update(p(65, -100), accuracy: 5)
        XCTAssertTrue(g.needsReroute)
    }

    func testArrivee() {
        XCTAssertTrue(WalkGuide(route: route, target: end).update(p(200, 92), accuracy: 8).arrived)
    }

    func testSansItineraireAVolDOiseau() {
        let w = WalkGuide(route: nil, target: end).update(p(200, 0), accuracy: 5)
        XCTAssertNil(w.step)
        XCTAssertEqual(w.metersLeft, 125, accuracy: 2)
        XCTAssertEqual(w.bearingToTarget, 0, accuracy: 1)
    }
}
