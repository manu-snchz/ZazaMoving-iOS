import ActivityKit
import Foundation

/// Datos de la Live Activity "navegando": qué toca ahora y cuándo se llega. Los textos ya vienen
/// traducidos de la app; la extensión sólo los dibuja.
struct NavActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Símbolo SF del momento (andar, bici, bus, tranvía, bandera).
        var symbol: String
        /// `LegMode.rawValue` del tramo actual (da el color).
        var mode: String
        var title: String
        var detail: String
        /// Línea del bus o tranvía, si se va en uno.
        var line: String?
        /// Dato corto para la isla: "3 paradas", "4 min"…
        var chip: String?
        /// Llegada prevista al destino.
        var arrival: Date
        /// Cronómetro de la Bizi, desde que se cogió.
        var bikeSince: Date?
        /// Minutos en bici (sin segundos).
        var bikeMinutes: Int?
        /// Lo que toca después ("Luego: tranvía L1 → Academia").
        var next: String?
        /// Parte del viaje hecha, de 0 a 1 (por la hora).
        var progress: Double
        var arrived: Bool
    }

    var destination: String
}
