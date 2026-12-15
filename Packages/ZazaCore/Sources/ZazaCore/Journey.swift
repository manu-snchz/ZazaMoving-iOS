// Port a Swift de es.zazamoving.core.journey (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Cómo se recorre un tramo.
public enum LegMode: String, Codable, Sendable, CaseIterable {
    case walk = "WALK"
    case bizi = "BIZI"
    case bus = "BUS"
    case tram = "TRAM"
    case other = "OTHER"

    /// Bus o tranvía.
    public var isTransit: Bool { self == .bus || self == .tram }
    /// Bici, bus o tranvía: tramos en los que se va "a bordo".
    public var isVehicle: Bool { self == .bizi || isTransit }
}

/// Un extremo de un tramo: parada, estación Bizi o punto suelto.
public struct LegPlace: Hashable, Codable, Sendable {
    public var name: String
    public var position: Coordinates
    /// Número de la estación Bizi ("105"), sacado del nombre "105-Dr. Horno".
    public var biziNumber: String?

    public init(name: String, position: Coordinates, biziNumber: String? = nil) {
        self.name = name
        self.position = position
        self.biziNumber = biziNumber
    }
}

/// Un tramo de un viaje.
public struct Leg: Hashable, Codable, Sendable {
    public var mode: LegMode
    public var from: LegPlace
    public var to: LegPlace
    public var start: Date
    public var end: Date
    public var distanceMeters: Double?
    /// Línea ("L1", "35"); `nil` al andar o en Bizi.
    public var line: String?
    /// Hacia dónde va el vehículo.
    public var headsign: String?
    /// Paradas intermedias, sin contar origen ni destino.
    public var intermediateStops: Int
    /// Si la hora viene del tiempo real del operador (si no, del horario).
    public var realTime: Bool
    public var shape: [Coordinates]
    /// Hora aproximada: sale de la frecuencia de la línea (rutas de bus calculadas en el móvil).
    public var estimated: Bool
    /// Paradas intermedias con su nombre y posición, en orden (vacío si la fuente no las da).
    public var stops: [LegPlace]

    public init(
        mode: LegMode, from: LegPlace, to: LegPlace, start: Date, end: Date, distanceMeters: Double? = nil,
        line: String? = nil, headsign: String? = nil, intermediateStops: Int = 0, realTime: Bool = false,
        shape: [Coordinates] = [], estimated: Bool = false, stops: [LegPlace] = []
    ) {
        self.mode = mode
        self.from = from
        self.to = to
        self.start = start
        self.end = end
        self.distanceMeters = distanceMeters
        self.line = line
        self.headsign = headsign
        self.intermediateStops = intermediateStops
        self.realTime = realTime
        self.shape = shape
        self.estimated = estimated
        self.stops = stops
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// El trazado, o la recta entre los extremos si no lo hay.
    public var path: [Coordinates] { shape.isEmpty ? [from.position, to.position] : shape }

    /// Distancia del tramo: la que da la fuente, o la de su trazado.
    public var meters: Double { distanceMeters ?? PolylineProjection.length(path) }
}

/// Un viaje puerta a puerta.
public struct Journey: Hashable, Codable, Sendable, Identifiable {
    public var legs: [Leg]

    public init(legs: [Leg]) { self.legs = legs }

    public var id: String { signature }
    public var start: Date { legs.first?.start ?? .distantPast }
    public var end: Date { legs.last?.end ?? .distantPast }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var usesBizi: Bool { legs.contains { $0.mode == .bizi } }
    public func uses(_ mode: LegMode) -> Bool { legs.contains { $0.mode == mode } }
    public var walkingSeconds: TimeInterval { legs.filter { $0.mode == .walk }.reduce(0) { $0 + $1.duration } }
    public var walkingMeters: Double { legs.filter { $0.mode == .walk }.reduce(0) { $0 + $1.meters } }

    /// Para quitar duplicados: mismos modos, líneas y paradas, a la misma hora.
    public var signature: String {
        legs.map { "\($0.mode.rawValue):\($0.line ?? ""):\($0.from.name):\($0.to.name)" }.joined(separator: "|")
            + "@\(Int(start.timeIntervalSince1970 / 60))"
    }
}

/// Qué opciones se muestran: todas, o las que usan ese modo.
public enum JourneyFilter: String, CaseIterable, Sendable {
    case all, bus, tram, bizi
}

public enum JourneyRanking {
    /// Une los resultados de varias consultas: quita duplicados y ordena por hora de llegada y,
    /// a igualdad, por menos minutos andando.
    public static func merge(_ groups: [[Journey]]) -> [Journey] {
        var seen = Set<String>()
        var unique: [Journey] = []
        for journey in groups.joined() where seen.insert(journey.signature).inserted {
            unique.append(journey)
        }
        return unique.sorted {
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.walkingSeconds < $1.walkingSeconds
        }
    }

    public static func filter(_ journeys: [Journey], _ filter: JourneyFilter) -> [Journey] {
        switch filter {
        case .all: return journeys
        case .bus: return journeys.filter { $0.uses(.bus) }
        case .tram: return journeys.filter { $0.uses(.tram) }
        case .bizi: return journeys.filter(\.usesBizi)
        }
    }
}

/// Ritmo al andar. Cambia los minutos a pie y, con ellos, qué ruta sale mejor.
public enum WalkingPace: String, CaseIterable, Codable, Sendable {
    case slow, normal, brisk

    public static let defaultMetersPerSecond = 1.2

    /// `nil` = la que usa Transitous por defecto (unos 1,2 m/s).
    public var metersPerSecond: Double? {
        switch self {
        case .slow: return 0.9
        case .normal: return nil
        case .brisk: return 1.5
        }
    }

    public var effectiveMetersPerSecond: Double { metersPerSecond ?? Self.defaultMetersPerSecond }
    public var kmPerHour: Double { effectiveMetersPerSecond * 3.6 }
    public var minutesPerKm: Int { Int((1000 / effectiveMetersPerSecond / 60).rounded()) }
}

/// Preferencias que cambian el cálculo de rutas.
public struct PlanOptions: Hashable, Sendable {
    public var pace: WalkingPace
    /// Caminos sin escaleras (perfil de silla de ruedas de Transitous), también para carritos.
    public var accessible: Bool
    /// Tramos en Bizi por carril bici siempre que se pueda.
    public var preferBikeLanes: Bool

    public init(pace: WalkingPace = .normal, accessible: Bool = false, preferBikeLanes: Bool = true) {
        self.pace = pace
        self.accessible = accessible
        self.preferBikeLanes = preferBikeLanes
    }
}

/// Un viaje guardado (para que la ruta elegida sobreviva a cerrar la app).
public struct SavedJourney: Codable, Sendable, Equatable {
    public var journey: Journey
    public var destination: String
    public var navigating: Bool

    public init(journey: Journey, destination: String, navigating: Bool) {
        self.journey = journey
        self.destination = destination
        self.navigating = navigating
    }
}

// MARK: - Retoques del viaje con las calles del móvil

/// Tramos en Bizi por carril bici: Transitous busca el camino más rápido, así que la bici se
/// recalcula en el móvil y Transitous sigue eligiendo estaciones y horarios.
public enum BikeLanes {
    /// Si el tramo por carril bici es mucho más largo que el original, no compensa.
    public static let maxExtraRatio = 1.5
    /// Tramos más cortos que esto no se recalculan.
    public static let minLegMeters = 300.0
    /// Margen para coger el bus o tranvía siguiente si la bici tarda más.
    static let connectionMargin: TimeInterval = 60

    public static func legsToImprove(_ journey: Journey) -> [Int] {
        journey.legs.indices.filter { index in
            let leg = journey.legs[index]
            return leg.mode == .bizi && (leg.distanceMeters ?? leg.from.position.distance(to: leg.to.position)) >= minLegMeters
        }
    }

    /// El viaje con el tramo `legIndex` por `route`, o `nil` si no conviene.
    public static func apply(_ journey: Journey, legIndex: Int, route: StreetRoute) -> Journey? {
        guard journey.legs.indices.contains(legIndex), journey.legs[legIndex].mode == .bizi else { return nil }
        var legs = journey.legs
        let leg = legs[legIndex]
        let original = leg.distanceMeters ?? leg.from.position.distance(to: leg.to.position)
        if original > 0 && route.meters > original * maxExtraRatio { return nil }
        let end = leg.start.addingTimeInterval(route.seconds)
        let delta = end.timeIntervalSince(leg.end)
        legs[legIndex].end = end
        legs[legIndex].distanceMeters = route.meters
        legs[legIndex].shape = [leg.from.position] + route.shape + [leg.to.position]
        var index = legIndex + 1
        while index < legs.count && !legs[index].mode.isTransit {
            legs[index].start = legs[index].start.addingTimeInterval(delta)
            legs[index].end = legs[index].end.addingTimeInterval(delta)
            index += 1
        }
        if index < legs.count, delta > 0,
           legs[index - 1].end > legs[index].start.addingTimeInterval(-connectionMargin) {
            return nil
        }
        return Journey(legs: legs)
    }
}

/// Da trazado por las calles a los tramos a pie que vienen en línea recta, sin cambiar sus horas.
public enum WalkShapes {
    public static let minMeters = 40.0
    static let maxRatio = 3.0

    public static func legsToShape(_ journey: Journey) -> [Int] {
        journey.legs.indices.filter { index in
            let leg = journey.legs[index]
            return leg.mode == .walk && leg.shape.count <= 2 && leg.from.position.distance(to: leg.to.position) >= minMeters
        }
    }

    public static func apply(_ journey: Journey, legIndex: Int, route: StreetRoute) -> Journey? {
        guard journey.legs.indices.contains(legIndex), journey.legs[legIndex].mode == .walk else { return nil }
        let leg = journey.legs[legIndex]
        if route.meters > leg.from.position.distance(to: leg.to.position) * maxRatio + 100 { return nil }
        var legs = journey.legs
        legs[legIndex].shape = [leg.from.position] + route.shape + [leg.to.position]
        legs[legIndex].distanceMeters = route.meters
        return Journey(legs: legs)
    }
}

/// Las paradas de la app que usa un viaje (Transitous tiene sus propios ids): Bizi por número de
/// estación; tranvía y bus, la parada de ese modo más cercana al punto de subida o bajada.
public enum JourneyStops {
    public static let maxDistanceMeters = 80.0

    public static func keys(for journey: Journey, stops: [Stop]) -> Set<StopKey> {
        let bizi = biziByNumber(stops)
        var result = Set<StopKey>()
        for leg in journey.legs {
            guard let mode = transportMode(leg.mode) else { continue }
            for place in [leg.from, leg.to] {
                if let number = place.biziNumber, let stop = bizi[number] {
                    result.insert(stop.key)
                } else if let key = nearest(stops, mode, place.position) {
                    result.insert(key)
                }
            }
        }
        return result
    }

    /// La parada de la app donde se sube en un tramo de bus o tranvía.
    public static func boardingStop(_ leg: Leg, stops: [Stop]) -> StopKey? {
        guard leg.mode.isTransit, let mode = transportMode(leg.mode) else { return nil }
        return nearest(stops, mode, leg.from.position)
    }

    /// La estación Bizi de la app que corresponde a un extremo de tramo.
    public static func biziStation(_ place: LegPlace, stops: [Stop]) -> Stop? {
        if let number = place.biziNumber, let stop = biziByNumber(stops)[number] { return stop }
        guard let key = nearest(stops, .bizi, place.position) else { return nil }
        return stops.first { $0.key == key }
    }

    public static func biziByNumber(_ stops: [Stop]) -> [String: Stop] {
        var map: [String: Stop] = [:]
        for stop in stops where stop.mode == .bizi {
            if let number = stop.number { map[number] = stop }
        }
        return map
    }

    static func transportMode(_ mode: LegMode) -> TransportMode? {
        switch mode {
        case .bizi: return .bizi
        case .tram: return .tram
        case .bus: return .bus
        default: return nil
        }
    }

    static func nearest(_ stops: [Stop], _ mode: TransportMode, _ position: Coordinates) -> StopKey? {
        var best: (key: StopKey, distance: Double)?
        for stop in stops where stop.mode == mode {
            let d = stop.position.distance(to: position)
            if d <= maxDistanceMeters && (best == nil || d < best!.distance) { best = (stop.key, d) }
        }
        return best?.key
    }
}
