import XCTest
@testable import linigo

/// Rejeu d'une course simulée (CompanionTrackerTest.kt d'Android) : ligne droite vers l'est, 6 arrêts
/// espacés de 500 m.
final class CompanionTrackerTests: XCTestCase {
    private let lat = 50.5
    private let lon0 = 4.0
    private let t0 = parseDate("2026-12-01T08:00:00Z")!

    private func lonAt(_ meters: Double) -> Double { lon0 + meters / (111_320.0 * cos(lat * .pi / 180)) }

    private func detail(passed: Int = 0, vehicleStopIndex: Int? = nil, skipped: Set<Int> = [], relocated: Set<Int> = [],
                        cancelled: Bool = false, vehicle: [String: Any]? = nil) throws -> TrainDetailResponse {
        let stops: [[String: Any]] = (0..<6).map { i in
            let time = isoString(t0.addingTimeInterval(Double(i) * 90))
            return [
                "stopId": "s\(i)", "name": "Arrêt \(i)", "lat": lat, "lon": lonAt(Double(i) * 500),
                "scheduledArrival": time, "scheduledDeparture": time, "passed": i < passed,
                "skipped": skipped.contains(i) || relocated.contains(i), "relocated": relocated.contains(i), "selected": i == 0,
            ]
        }
        var d: [String: Any] = [
            "train": ["ref": "tec-1", "serviceDate": 20261201, "operator": "tec", "mode": "bus", "headsign": "Terminus",
                      "line": ["shortName": "1", "color": "#FFCD00", "textColor": "#111111"]] as [String: Any],
            "progress": cancelled ? "cancelled" : "departed", "originName": "Départ", "stops": stops, "generatedAt": isoString(t0),
        ]
        if let i = vehicleStopIndex {
            d["vehiclePosition"] = ["lat": lat, "lon": lonAt(Double(i) * 500), "stopIndex": i, "status": "in_transit"] as [String: Any]
        }
        if let vehicle { d["vehicleProgress"] = vehicle }
        return try JSONDecoder().decode(TrainDetailResponse.self, from: JSONSerialization.data(withJSONObject: d))
    }

    private func tracker(_ d: TrainDetailResponse? = nil) throws -> CompanionTracker {
        CompanionTracker(detail: try d ?? detail(), shape: [], boardIndex: 0, alightIndex: 3)
    }

    private func fix(_ meters: Double, _ time: Date, _ speed: Double) -> Fix {
        Fix(lat: lat + 0.00005, lon: lonAt(meters), accuracy: 8, speed: speed, time: time)
    }

    /// Bus à 8 m/s, un point toutes les 2 s ; renvoie l'instant final et les phases traversées
    @discardableResult
    private func ride(_ tr: CompanionTracker, _ from: Double, _ to: Double, _ start: Date) -> (Date, [Phase]) {
        var m = from, t = start, phases: [Phase] = []
        while m <= to {
            tr.onFix(fix(m, t, 8))
            phases.append(tr.progress(t).phase)
            m += 16
            t += 2
        }
        return (t, phases)
    }

    func testSuitLaCourseParLeGpsDuTelephone() throws {
        let tr = try tracker()
        var (t, phases) = ride(tr, 0, 1_400, t0)
        XCTAssertTrue(tr.boarded)
        let p = tr.progress(t)
        XCTAssertEqual(p.source, .phone)
        XCTAssertEqual(p.nextStop, 3)
        XCTAssertEqual(p.remaining, 1)
        XCTAssertTrue(phases.contains(.riding))
        XCTAssertTrue(phases.contains(.nextIsYours))
        XCTAssertEqual(p.phase, .getOffNow)
        XCTAssertEqual(try XCTUnwrap(p.metersLeft), 100, accuracy: 20)
        // Le bus s'arrête à la descente, immobile 10 s : arrivé
        t = ride(tr, 1_416, 1_500, t).0
        for _ in 0..<6 { tr.onFix(fix(1_500, t, 0)); t += 2 }
        XCTAssertEqual(tr.progress(t).phase, .arrived)
    }

    func testAlerteAvantLeFluxDeLOperateur() throws {
        let tr = try tracker(detail(passed: 1, vehicleStopIndex: 1))
        let p = tr.progress(ride(tr, 0, 1_300, t0).0)
        XCTAssertEqual(p.source, .phone)
        XCTAssertEqual(p.phase, .getOffNow)
    }

    func testPrevientDuDepassement() throws {
        let tr = try tracker()
        XCTAssertEqual(tr.progress(ride(tr, 0, 1_900, t0).0).phase, .missed)
    }

    func testArretSupprimeNeCompteNiCommeProchainNiCommeRestant() throws {
        let tr = try tracker(detail(skipped: [2]))
        let p = tr.progress(ride(tr, 0, 700, t0).0)
        XCTAssertEqual(p.nextStop, 3)
        XCTAssertEqual(p.remaining, 1)
        XCTAssertEqual(p.phase, .nextIsYours)
    }

    func testArretDeplaceCompteCommeUnArret() throws {
        let tr = try tracker(detail(relocated: [2]))
        let p = tr.progress(ride(tr, 0, 700, t0).0)
        XCTAssertEqual(p.nextStop, 2)
        XCTAssertEqual(p.remaining, 2)
        XCTAssertEqual(p.phase, .riding)
    }

    func testRetombeSurLApiQuandLeGpsSeTait() throws {
        let tr = try tracker(detail(passed: 2))
        let p = tr.progress(ride(tr, 0, 600, t0).0 + 45)
        XCTAssertEqual(p.source, .api)
        XCTAssertEqual(p.nextStop, 2)
        XCTAssertEqual(p.remaining, 2)
        XCTAssertNil(p.metersLeft)
    }

    func testPasABordTantQueLeTelephoneNeRoulePas() throws {
        let tr = try tracker()
        var t = t0
        for _ in 0..<5 {
            tr.onFix(Fix(lat: lat + 0.0003, lon: lonAt(-20), accuracy: 6, speed: 0.3, time: t))
            t += 2
        }
        let p = tr.progress(t)
        XCTAssertEqual(p.phase, .waiting)
        XCTAssertTrue((20...60).contains(try XCTUnwrap(p.walkMeters)))
    }

    func testCourseSupprimee() throws {
        XCTAssertEqual(try tracker(detail(cancelled: true)).progress(t0).phase, .cancelled)
    }

    func testPointsImprecisIgnores() throws {
        let tr = try tracker()
        let t = ride(tr, 0, 400, t0).0
        tr.onFix(Fix(lat: lat, lon: lonAt(1_450), accuracy: 300, speed: 8, time: t))
        XCTAssertGreaterThanOrEqual(tr.progress(t + 2).remaining, 3)
    }

    // Véhicule sur la liste des arrêts : mon GPS, puis celui de l'opérateur, puis l'horaire

    func testVehiculeSuitMonGpsSurLeTrace() throws {
        let tr = try tracker()
        let v = try XCTUnwrap(tr.vehicleOnLine(ride(tr, 0, 760, t0).0))
        XCTAssertEqual(v.source, "gps")
        XCTAssertEqual(v.afterStop, 1)
        XCTAssertEqual(v.nextStop, 2)
        XCTAssertTrue((0.4...0.6).contains(v.fraction))
    }

    func testVehiculeAQuaiQuandJeSuisALArret() throws {
        let tr = try tracker()
        let v = try XCTUnwrap(tr.vehicleOnLine(ride(tr, 0, 1_000, t0).0))
        XCTAssertTrue(v.atStop)
        XCTAssertEqual(v.afterStop, 2)
    }

    func testHorsDuTraceOnPrendLOperateur() throws {
        let d = try detail(vehicle: ["afterStop": 4, "nextStop": 5, "atStop": false, "fraction": 0.2, "notStarted": false, "source": "gps"])
        let tr = try tracker(d)
        var t = ride(tr, 0, 760, t0).0
        for _ in 0..<20 {
            t += 2
            tr.onFix(Fix(lat: lat + 0.01, lon: lonAt(800), accuracy: 8, speed: 8, time: t))
        }
        XCTAssertEqual(tr.vehicleOnLine(t), d.vehicleProgress)
    }

    func testPasEncoreABordOnPrendLHoraire() throws {
        let d = try detail(vehicle: ["afterStop": 0, "atStop": true, "fraction": 0, "notStarted": true, "source": "schedule"])
        let tr = try tracker(d)
        tr.onFix(fix(0, t0, 0))
        XCTAssertEqual(tr.vehicleOnLine(t0), d.vehicleProgress)
    }
}
