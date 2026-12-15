import UIKit
import ZazaCore

/// Los iconos del mapa, dibujados en código: círculo para Bizi y tranvía, cuadrado redondeado para
/// el bus (así los modos no dependen sólo del color), y la bici pintada en los carriles bici.
enum StopImages {
    static let cyclewayBike = "cycleway-bike"

    static func name(for stop: Stop, focus: BiziFocus) -> String {
        switch stop.mode {
        case .bizi:
            let level = focus == .bikes ? BiziAvailability.forBikes(stop) : BiziAvailability.forDocks(stop)
            return "stop-bizi-\(level.rawValue)"
        case .bus: return "stop-bus"
        case .tram: return "stop-tram"
        }
    }

    /// Todos los iconos para el tema (claro/oscuro) de `traits`.
    static func all(traits: UITraitCollection) -> [String: UIImage] {
        var images: [String: UIImage] = [:]
        for level in [AvailabilityLevel.good, .low, .none, .outOfService] {
            images["stop-bizi-\(level.rawValue)"] = badge(
                color: ModeStyle.availability(level), shape: .circle, symbol: nil, traits: traits
            )
        }
        images["stop-bus"] = badge(color: ModeStyle.uiColor(.bus), shape: .rounded, symbol: "bus.fill", traits: traits)
        images["stop-tram"] = badge(color: ModeStyle.uiColor(.tram), shape: .circle, symbol: "tram.fill", traits: traits)
        let dark = traits.userInterfaceStyle == .dark
        images[cyclewayBike] = badge(
            color: UIColor(hex: dark ? 0xB79CDB : 0x8A5BB5), shape: .circle, symbol: "bicycle",
            traits: traits, markColor: UIColor(hex: dark ? 0x1D1F1C : 0xFFFFFF), size: 18
        )
        return images
    }

    private enum Shape { case circle, rounded }

    private static func badge(
        color: UIColor, shape: Shape, symbol: String?, traits: UITraitCollection,
        markColor: UIColor = .white, size: CGFloat = 30
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(traits.displayScale, 2)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let ring = traits.userInterfaceStyle == .dark ? UIColor(hex: 0x1D1F1C) : UIColor.white
        return renderer.image { _ in
            let outer = CGRect(x: 0, y: 0, width: size, height: size)
            let inner = outer.insetBy(dx: size / 10, dy: size / 10)
            func path(_ rect: CGRect) -> UIBezierPath {
                shape == .circle ? UIBezierPath(ovalIn: rect) : UIBezierPath(roundedRect: rect, cornerRadius: rect.width * 0.28)
            }
            ring.setFill()
            path(outer).fill()
            color.resolvedColor(with: traits).setFill()
            path(inner).fill()
            if let symbol {
                let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.42, weight: .bold)
                if let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?
                    .withTintColor(markColor, renderingMode: .alwaysOriginal) {
                    let origin = CGPoint(x: (size - glyph.size.width) / 2, y: (size - glyph.size.height) / 2)
                    glyph.draw(at: origin)
                }
            }
        }
    }
}
