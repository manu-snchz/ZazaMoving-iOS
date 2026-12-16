import SwiftUI
import UIKit
import ZazaCore

/// Colores de las empresas (Bizi Zaragoza, Avanza, tranvía), algo más luminosos en oscuro.
enum ModeStyle {
    static func uiColor(_ mode: TransportMode) -> UIColor {
        switch mode {
        case .bizi: return adaptive(light: 0x46867E, dark: 0x54A097)
        case .bus: return adaptive(light: 0xDB291C, dark: 0xDB291C)
        case .tram: return adaptive(light: 0x009900, dark: 0x00A800)
        }
    }

    static func color(_ mode: TransportMode) -> Color { Color(uiColor(mode)) }

    static func availability(_ level: AvailabilityLevel) -> UIColor {
        switch level {
        case .good: return adaptive(light: 0x46867E, dark: 0x54A097)
        case .low: return adaptive(light: 0x5C7A77, dark: 0x60807C)
        case .none: return adaptive(light: 0x6E7776, dark: 0x717A79)
        case .outOfService: return adaptive(light: 0x858585, dark: 0x8C8C8C)
        }
    }

    static func symbol(_ mode: TransportMode) -> String {
        switch mode {
        case .bizi: return "bicycle"
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        }
    }

    static func titleKey(_ mode: TransportMode) -> LocalizedStringKey {
        switch mode {
        case .bizi: return "mode.bizi"
        case .bus: return "mode.bus"
        case .tram: return "mode.tram"
        }
    }

    static func adaptive(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { trait in UIColor(hex: trait.userInterfaceStyle == .dark ? dark : light) }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

/// Preferencia de apariencia de la app.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: return "settings.appearance.system"
        case .light: return "settings.appearance.light"
        case .dark: return "settings.appearance.dark"
        }
    }
}

extension DataError {
    /// Mensaje largo, para banners y fichas.
    var messageKey: LocalizedStringKey {
        switch self {
        case .offline: return "error.offline"
        case .timeout: return "error.timeout"
        case .serverRefused: return "error.server"
        case .upstreamUnavailable: return "error.upstream"
        case .malformedResponse: return "error.malformed"
        case .localStorageFailure: return "error.storage"
        case .emptyResponse: return "error.empty"
        case .noLiveTimes(let reason):
            return reason == .ruralBus ? "error.rural_bus" : "error.no_live_times"
        }
    }

    var shortKey: LocalizedStringKey {
        switch self {
        case .offline: return "error.short.offline"
        case .timeout: return "error.short.timeout"
        case .emptyResponse: return "error.short.empty"
        case .noLiveTimes: return "error.short.no_times"
        default: return "error.short.other"
        }
    }
}

extension ArrivalEstimate {
    /// "En la parada", "7 min", "Sin estimación".
    var text: LocalizedStringKey {
        switch self {
        case .atStop: return "arrival.at_stop"
        case .inMinutes(let minutes): return "arrival.minutes \(minutes)"
        case .noEstimate: return "arrival.no_estimate"
        }
    }
}

extension Color {
    /// Gris de texto secundario normal. Se usa en vez del estilo `.secondary`, que sobre fondos
    /// translúcidos (paneles, hojas) dentro de zonas con scroll se mezcla con el fondo y no se ve.
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let textTertiary = Color(uiColor: .tertiaryLabel)
}
