import CoreLocation

/// Position du téléphone : une lecture à la demande (arrêt le plus proche, « Ma position »).
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    private var authWaiting: [CheckedContinuation<Void, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }

    var hasPermission: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    var denied: Bool { status == .denied || status == .restricted }

    /// Demande l'autorisation si elle n'a pas encore été donnée ; vrai si la position est permise.
    func requestPermission() async -> Bool {
        if status == .notDetermined {
            await withCheckedContinuation { c in
                authWaiting.append(c)
                manager.requestWhenInUseAuthorization()
            }
        }
        return hasPermission
    }

    /// Position actuelle (une position de moins d'une minute est reprise telle quelle), nil après 10 s.
    func current() async -> CLLocation? {
        guard await requestPermission() else { return nil }
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 60 { return l }
        return await withCheckedContinuation { c in
            waiting.append(c)
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self.resolve(self.manager.location)
            }
        }
    }

    private func resolve(_ l: CLLocation?) {
        let w = waiting
        waiting.removeAll()
        w.forEach { $0.resume(returning: l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.resolve(l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.resolve(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.manager.authorizationStatus != .notDetermined else { return }
            let w = self.authWaiting
            self.authWaiting.removeAll()
            w.forEach { $0.resume() }
        }
    }
}

/// Distance à vol d'oiseau en mètres
func meters(_ a: CLLocation, _ lat: Double, _ lon: Double) -> Int {
    Int(a.distance(from: CLLocation(latitude: lat, longitude: lon)))
}
