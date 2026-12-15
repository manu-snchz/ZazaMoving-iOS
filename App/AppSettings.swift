import Foundation
import ZazaCore

/// Claves de los ajustes (UserDefaults). Las vistas los leen con `@AppStorage(AppSettings.x)`; el
/// modelo, con las propiedades de abajo.
enum AppSettings {
    static let walkingPace = "routes.walkingPace"
    static let accessible = "routes.accessible"
    static let preferBikeLanes = "routes.preferBikeLanes"
    static let biziPass = "nav.biziPass"
    static let smartBizi = "nav.smartBizi"
    static let keepScreenOn = "nav.keepScreenOn"
    static let navigation3D = "nav.3d"
    static let showPlacesOnMap = "map.showPlaces"
    static let busNoticeDismissed = "routes.busNoticeDismissed"
    static let seenAlerts = "alerts.seen"

    private static var defaults: UserDefaults { .standard }

    static func register() {
        defaults.register(defaults: [
            walkingPace: WalkingPace.normal.rawValue,
            accessible: false,
            preferBikeLanes: true,
            biziPass: BiziPass.yearOrMonth.rawValue,
            smartBizi: true,
            keepScreenOn: true,
            navigation3D: false,
            showPlacesOnMap: true,
            busNoticeDismissed: false,
        ])
    }

    static var planOptions: PlanOptions {
        PlanOptions(
            pace: WalkingPace(rawValue: defaults.string(forKey: walkingPace) ?? "") ?? .normal,
            accessible: defaults.bool(forKey: accessible),
            preferBikeLanes: defaults.bool(forKey: preferBikeLanes)
        )
    }

    static var pass: BiziPass { BiziPass(rawValue: defaults.string(forKey: biziPass) ?? "") ?? .yearOrMonth }
    static var smartBiziEnabled: Bool { defaults.bool(forKey: smartBizi) }
    static var keepsScreenOn: Bool { defaults.bool(forKey: keepScreenOn) }
    static var tiltsMap: Bool { defaults.bool(forKey: navigation3D) }

    static var seenAlertIds: Set<String> {
        get { Set(defaults.stringArray(forKey: seenAlerts) ?? []) }
        set { defaults.set(Array(newValue), forKey: seenAlerts) }
    }
}
