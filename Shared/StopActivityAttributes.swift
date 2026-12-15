import ActivityKit
import Foundation

/// Datos de la Live Activity "seguir parada". Compartido entre la app (que la inicia y actualiza) y
/// la extensión de widgets (que la dibuja en la pantalla de bloqueo y la Dynamic Island).
struct StopActivityAttributes: ActivityAttributes {
    struct Row: Codable, Hashable {
        var line: String
        var destination: String
        /// Minutos hasta la llegada; 0 = en la parada; `nil` = sin estimación.
        var minutes: Int?
    }

    struct ContentState: Codable, Hashable {
        var rows: [Row]
        /// Cuándo se leyeron los tiempos.
        var updatedAt: Date
        /// Horario previsto, no tiempo real.
        var isSchedule: Bool
    }

    /// `StopKey.encode()`, p. ej. "BUS:tuzsa-688".
    var stopKey: String
    var stopName: String
    /// `TransportMode.rawValue`.
    var mode: String
}
