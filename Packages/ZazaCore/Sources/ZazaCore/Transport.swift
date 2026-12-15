import Foundation

/// Los modos de transporte que sirve la aplicación.
public enum TransportMode: String, Codable, CaseIterable, Sendable, Hashable {
    /// Bizi Zaragoza, la bici pública.
    case bizi = "BIZI"
    /// Autobús urbano (Avanza Zaragoza, antigua TUZSA).
    case bus = "BUS"
    /// Tranvía de Zaragoza (línea L1).
    case tram = "TRAM"
}

/// Identificador estable de una parada: el modo más el id que da la API ("279", "tuzsa-688", "202").
public struct StopKey: Hashable, Codable, Sendable {
    public let mode: TransportMode
    public let apiId: String

    public init(mode: TransportMode, apiId: String) {
        self.mode = mode
        self.apiId = apiId
    }

    /// Forma serializada ("BUS:tuzsa-688"), compatible con la de la app Android.
    public func encode() -> String { "\(mode.rawValue):\(apiId)" }

    public static func decode(_ value: String) -> StopKey? {
        guard let separator = value.firstIndex(of: ":"), separator != value.startIndex else { return nil }
        guard let mode = TransportMode(rawValue: String(value[..<separator])) else { return nil }
        let id = String(value[value.index(after: separator)...])
        return id.isEmpty ? nil : StopKey(mode: mode, apiId: id)
    }
}

/// Disponibilidad de una estación Bizi en el momento de la lectura.
public struct BiziStatus: Hashable, Codable, Sendable {
    public var bikesAvailable: Int
    public var docksAvailable: Int
    public var inService: Bool
    /// Hora local de Zaragoza (`2026-11-28T19:06:09`), sin zona.
    public var lastUpdated: String?

    public init(bikesAvailable: Int, docksAvailable: Int, inService: Bool, lastUpdated: String?) {
        self.bikesAvailable = bikesAvailable
        self.docksAvailable = docksAvailable
        self.inService = inService
        self.lastUpdated = lastUpdated
    }

    public var totalDocks: Int { bikesAvailable + docksAvailable }
}

/// Los dos sentidos de la línea 1 (el id del andén es impar hacia Mago de Oz, par hacia Avenida de la Academia).
public enum TramDirection: String, Sendable, Codable {
    case magoDeOz
    case avenidaAcademia

    public static func ofPlatform(_ apiId: String) -> TramDirection? {
        guard let last = apiId.last, let digit = last.wholeNumberValue else { return nil }
        return digit % 2 == 1 ? .magoDeOz : .avenidaAcademia
    }
}

/// Una parada, estación o poste de cualquier modo.
public struct Stop: Identifiable, Hashable, Codable, Sendable {
    public let key: StopKey
    public var name: String
    public var position: Coordinates
    /// Líneas que pasan (vacío en Bizi).
    public var lines: [String]
    /// Número de poste (bus) o de estación (Bizi), tal como se pinta en la marquesina o el tótem.
    public var number: String?
    /// Sólo en Bizi.
    public var bizi: BiziStatus?

    public init(
        key: StopKey, name: String, position: Coordinates, lines: [String] = [],
        number: String? = nil, bizi: BiziStatus? = nil
    ) {
        self.key = key
        self.name = name
        self.position = position
        self.lines = lines
        self.number = number
        self.bizi = bizi
    }

    public var id: StopKey { key }
    public var mode: TransportMode { key.mode }

    /// Poste de un bus de barrio rural (`rural-330`): su número puede coincidir con el de un poste urbano.
    public var isRural: Bool { key.mode == .bus && key.apiId.hasPrefix("rural-") }

    public var tramDirection: TramDirection? { key.mode == .tram ? TramDirection.ofPlatform(key.apiId) : nil }
}

/// Escala de disponibilidad para colorear una estación Bizi.
public enum AvailabilityLevel: String, Sendable {
    case outOfService, none, low, good
}

public enum BiziAvailability {
    /// Por debajo de este número se considera escaso.
    public static let lowThreshold = 3

    public static func forBikes(_ stop: Stop) -> AvailabilityLevel {
        level(stop, count: stop.bizi?.bikesAvailable ?? 0)
    }

    public static func forDocks(_ stop: Stop) -> AvailabilityLevel {
        level(stop, count: stop.bizi?.docksAvailable ?? 0)
    }

    private static func level(_ stop: Stop, count: Int) -> AvailabilityLevel {
        guard let bizi = stop.bizi, bizi.inService else { return .outOfService }
        if count <= 0 { return .none }
        return count < lowThreshold ? .low : .good
    }
}

/// Cada cuánto se vuelve a pedir cada listado: Bizi cambia cada minuto; bus y tranvía casi nunca.
public enum Freshness {
    public static let liveInterval: TimeInterval = 60
    private static let staticInterval: TimeInterval = 24 * 60 * 60

    public static func isStale(mode: TransportMode, lastRefresh: Date?, now: Date) -> Bool {
        guard let lastRefresh else { return true }
        let maxAge = mode == .bizi ? liveInterval : staticInterval
        return now.timeIntervalSince(lastRefresh) >= maxAge
    }
}
