import Foundation

public enum ArrivalEstimate: Hashable, Codable, Sendable {
    /// Llega en tantos minutos (0 = inminente).
    case inMinutes(Int)
    /// Está en la parada ahora mismo.
    case atStop
    /// La fuente no da estimación; el texto es el original, por si sirve para depurar.
    case noEstimate(String)

    fileprivate var sortWeight: Int {
        switch self {
        case .atStop: return -1
        case .inMinutes(let m): return m
        case .noEstimate: return Int.max
        }
    }

    /// Minutos hasta la llegada (0 si está en la parada), `nil` si no hay estimación.
    public var minutes: Int? {
        switch self {
        case .atStop: return 0
        case .inMinutes(let m): return m
        case .noEstimate: return nil
        }
    }

    func isWithin(_ limit: Int) -> Bool {
        guard let minutes else { return false }
        return minutes <= limit
    }
}

/// Próximo paso de un vehículo por una parada.
public struct Arrival: Hashable, Codable, Sendable {
    public var line: String
    public var destination: String
    public var estimate: ArrivalEstimate
    /// `true`/`false` si la fuente lo dice (Avanza marca los accesibles), `nil` si no.
    public var accessible: Bool?

    public init(line: String, destination: String, estimate: ArrivalEstimate, accessible: Bool? = nil) {
        self.line = line
        self.destination = destination
        self.estimate = estimate
        self.accessible = accessible
    }
}

/// De dónde salen los tiempos.
public enum ArrivalSource: String, Codable, Sendable {
    case cityApi
    case avanzaWeb
    case transitousSchedule

    /// Horario previsto, no la posición real del vehículo.
    public var isSchedule: Bool { self == .transitousSchedule }
}

public struct StopArrivals: Hashable, Codable, Sendable {
    public var key: StopKey
    public var arrivals: [Arrival]
    /// Avisos de servicio (el tranvía publica incidencias por parada).
    public var messages: [String]
    public var source: ArrivalSource
    /// Hora a la que la fuente calculó los tiempos, si la da (el tranvía).
    public var updatedAt: Date?

    public init(
        key: StopKey, arrivals: [Arrival], messages: [String] = [],
        source: ArrivalSource, updatedAt: Date? = nil
    ) {
        self.key = key
        self.arrivals = arrivals
        self.messages = messages
        self.source = source
        self.updatedAt = updatedAt
    }

    /// Las llegadas ordenadas: en la parada, luego por minutos, y las sin estimación al final.
    public func sorted() -> [Arrival] {
        arrivals.enumerated()
            .sorted { lhs, rhs in
                let l = lhs.element.estimate.sortWeight, r = rhs.element.estimate.sortWeight
                return l != r ? l < r : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

/// Interpreta el texto de un tiempo de llegada: "7 minutos.", "1 minuto.", "En la parada.", "Sin estimación."
public enum ArrivalText {
    private static let minutes = Rx.make(#"(\d+)\s*min"#)

    public static func parse(_ raw: String) -> ArrivalEstimate {
        let text = TextNormalizer.normalize(raw)
        if let groups = Rx.first(minutes, in: text), let value = Int(groups[1]) {
            return .inMinutes(value)
        }
        if text.contains("parada") || text.contains("llegando") || text.contains("inminente") {
            return .atStop
        }
        // Un número a secas también vale ("5").
        if let value = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))) {
            return .inMinutes(value)
        }
        return .noEstimate(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Recuerda, por parada, la respuesta más reciente vista según `updatedAt`.
///
/// La API del tranvía tiene varios servidores detrás: durante el medio minuto siguiente a cada
/// actualización, unas peticiones reciben los tiempos nuevos y otras los del minuto anterior.
public final class FreshestArrivals: @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var store: [StopKey: StopArrivals] = [:]
    private var order: [StopKey] = []

    public init(capacity: Int = 64) { self.capacity = capacity }

    /// `true` si `arrivals` es más vieja que otra ya vista de la misma parada.
    public func isStale(_ arrivals: StopArrivals) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let time = arrivals.updatedAt else { return false }
        if let known = store[arrivals.key]?.updatedAt, time < known { return true }
        store[arrivals.key] = arrivals
        order.removeAll { $0 == arrivals.key }
        order.append(arrivals.key)
        if order.count > capacity, let eldest = order.first {
            order.removeFirst()
            store[eldest] = nil
        }
        return false
    }

    public func newest(for key: StopKey) -> StopArrivals? {
        lock.lock(); defer { lock.unlock() }
        return store[key]
    }
}
