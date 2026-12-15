import CoreLocation
import Observation
import ZazaCore

/// Ubicación del usuario. Sin permiso la app funciona igual, centrada en Zaragoza.
/// Navegando pide la máxima precisión y sigue en segundo plano (con el indicador azul de iOS).
@MainActor
@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    private(set) var coordinate: Coordinates?
    /// Precisión horizontal de la última lectura, en metros.
    private(set) var accuracy: Double?
    private(set) var updatedAt: Date?
    private(set) var status: CLAuthorizationStatus
    private(set) var navigating = false

    override init() {
        status = CLLocationManager().authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 25
        manager.activityType = .other
        if isAuthorized { manager.startUpdatingLocation() }
    }

    var isAuthorized: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }
    var isDenied: Bool { status == .denied || status == .restricted }

    /// Una posición reciente y fiable (para seguir el viaje).
    var freshCoordinate: Coordinates? {
        guard let coordinate, let updatedAt, Date().timeIntervalSince(updatedAt) < 60, (accuracy ?? 0) < 120 else { return nil }
        return coordinate
    }

    func request() {
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if isAuthorized {
            manager.startUpdatingLocation()
        }
    }

    /// Navegando: máxima precisión y actualizaciones en segundo plano.
    func setNavigating(_ on: Bool) {
        navigating = on
        if on {
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.distanceFilter = 5
            manager.activityType = .otherNavigation
            manager.pausesLocationUpdatesAutomatically = false
            if Self.canRunInBackground {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
            }
        } else {
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = 25
            manager.activityType = .other
            manager.pausesLocationUpdatesAutomatically = true
            if Self.canRunInBackground { manager.allowsBackgroundLocationUpdates = false }
        }
        if isAuthorized { manager.startUpdatingLocation() } else { request() }
    }

    /// Sin "location" en UIBackgroundModes, activar las actualizaciones en segundo plano cierra la app.
    private static var canRunInBackground: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") == true
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let newStatus = manager.authorizationStatus
        Task { @MainActor in
            self.status = newStatus
            if self.isAuthorized { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let point = Coordinates(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
        let accuracy = last.horizontalAccuracy
        let time = last.timestamp
        Task { @MainActor in
            self.coordinate = point
            self.accuracy = accuracy
            self.updatedAt = time
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Sin posición la app sigue funcionando: se ordena por cercanía al centro de Zaragoza.
    }
}
