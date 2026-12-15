// Port a Swift de es.zazamoving.core.navigation (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Qué se está haciendo ahora mismo en el viaje.
public enum NavPhase: String, Codable, Sendable {
    /// Andando (al principio, en un transbordo o al final).
    case walking
    /// En la estación Bizi de salida: cogiendo la bici.
    case unlocking
    /// Pedaleando: lo que importa son los anclajes libres al llegar.
    case cycling
    /// En la parada, esperando el bus o el tranvía.
    case waiting
    /// Dentro del bus o del tranvía.
    case riding
    case arrived
}

/// Por dónde va el viaje.
public struct NavProgress: Equatable, Sendable {
    public var legIndex: Int
    public var phase: NavPhase
    /// Metros que quedan de este tramo (por su trazado); `nil` sin posición.
    public var metersToLegEnd: Double?
    /// En bus o tranvía: las paradas que faltan; la última es donde bajar.
    public var upcomingStops: [LegPlace] = []
    /// Lejos del trazado.
    public var offRoute = false
    /// Si sale de la posición (si no, del reloj).
    public var located = false
    /// Un cambio de tramo visto en una sola lectura, pendiente de confirmar con la siguiente.
    public var pendingLeg: Int?
    /// Lecturas seguidas fuera de la ruta.
    public var offRouteCount = 0

    public init(
        legIndex: Int, phase: NavPhase, metersToLegEnd: Double?, upcomingStops: [LegPlace] = [], offRoute: Bool = false,
        located: Bool = false, pendingLeg: Int? = nil, offRouteCount: Int = 0
    ) {
        self.legIndex = legIndex
        self.phase = phase
        self.metersToLegEnd = metersToLegEnd
        self.upcomingStops = upcomingStops
        self.offRoute = offRoute
        self.located = located
        self.pendingLeg = pendingLeg
        self.offRouteCount = offRouteCount
    }

    public var stopsLeft: Int { upcomingStops.count }
}

/// "Ya voy en el vehículo": lo confirma la persona con un botón. Con el GPS sólo se adivina.
public struct Onboard: Codable, Equatable, Sendable {
    public var legIndex: Int
    public var mode: LegMode
    public var since: Date

    public init(legIndex: Int, mode: LegMode, since: Date) {
        self.legIndex = legIndex
        self.mode = mode
        self.since = since
    }
}

/// Sigue un viaje con la posición del móvil: en qué tramo se está y qué toca. Nunca retrocede de
/// tramo (el GPS salta), y sólo avanza al llegar al final del tramo o al estar claramente sobre uno
/// posterior. Sin posición, se guía por las horas del viaje.
public enum NavigationTracker {
    public static let offRouteMeters = 150.0
    static let legEndMeters = 45.0
    static let onLegMeters = 30.0
    static let leftLegMeters = 70.0
    static let arrivedMeters = 35.0
    static let boardRadiusMeters = 60.0
    static let movedAwayMeters = 60.0
    static let timeGrace: TimeInterval = 5 * 60
    static let passedMarginMeters = 15.0
    /// Tantas lecturas seguidas fuera de la ruta y se avisa.
    public static let offRouteWarnCount = 3

    public static func shape(of leg: Leg) -> [Coordinates] { leg.path }

    /// `onboard`: el tramo en el que la persona ha dicho que ya va. Manda sobre lo que parezca por el GPS.
    public static func progress(
        _ journey: Journey, position: Coordinates?, now: Date, previous: NavProgress?, onboard: Onboard? = nil
    ) -> NavProgress {
        let raw = track(journey, position: position, now: now, previous: previous, onboardLeg: onboard?.legIndex)
        guard let leg = onboard?.legIndex, leg == raw.legIndex, journey.legs.indices.contains(leg) else { return raw }
        let mode = journey.legs[leg].mode
        var result = raw
        if mode == .bizi && raw.phase == .unlocking {
            result.phase = .cycling
        } else if mode.isTransit && raw.phase == .waiting {
            result.phase = .riding
            if !raw.located { result.upcomingStops = stops(of: journey.legs[leg]) }
        }
        return result
    }

    private static func track(_ journey: Journey, position: Coordinates?, now: Date, previous: NavProgress?, onboardLeg: Int?) -> NavProgress {
        let legs = journey.legs
        guard !legs.isEmpty else { return NavProgress(legIndex: 0, phase: .arrived, metersToLegEnd: 0) }
        if let previous, previous.phase == .arrived { return previous }
        // Confirmado que ya se va en un tramo posterior: se salta a él (nunca hacia atrás).
        if let onboardLeg, legs.indices.contains(onboardLeg), (previous?.legIndex ?? 0) < onboardLeg {
            let phase: NavPhase = legs[onboardLeg].mode == .bizi ? .cycling : .riding
            let forced = NavProgress(legIndex: onboardLeg, phase: phase, metersToLegEnd: nil, upcomingStops: stops(of: legs[onboardLeg]))
            return track(journey, position: position, now: now, previous: forced, onboardLeg: nil)
        }
        guard let position else {
            // Sin posición, la hora manda, pero con margen: un bus con retraso no termina el tramo por su hora.
            let grace = previous != nil ? timeGrace : 0
            let byTime = legs.firstIndex { now < $0.end.addingTimeInterval(grace) } ?? (legs.count - 1)
            let index = max(byTime, previous?.legIndex ?? 0)
            let samePrevious = previous.flatMap { $0.legIndex == index ? $0 : nil }
            let phase = samePrevious.map(\.phase) ?? timePhase(legs[index], now)
            let upcoming = (samePrevious?.upcomingStops.isEmpty == false) ? samePrevious!.upcomingStops : stops(of: legs[index])
            return NavProgress(legIndex: index, phase: phase, metersToLegEnd: samePrevious?.metersToLegEnd, upcomingStops: upcoming)
        }
        var index = previous?.legIndex ?? firstLeg(journey, position, now)
        index = min(max(index, 0), legs.count - 1)
        var projection = project(legs[index], position)
        var pending: Int?
        while index < legs.count - 1 {
            let next = project(legs[index + 1], position)
            // Llegar al final del tramo es una señal fuerte: se avanza al momento.
            let atEnd = projection.remainingMeters < legEndMeters && position.distance(to: legs[index].to.position) < legEndMeters * 2
            let onNext = next.offsetMeters < onLegMeters && projection.offsetMeters > leftLegMeters
            // Se ha subido al vehículo sin pasar por el final del tramo a pie (p. ej. otra puerta).
            let boarded = legs[index + 1].mode.isTransit && next.offsetMeters < onLegMeters
                && next.alongMeters > movedAwayMeters && projection.remainingMeters < leftLegMeters * 2
            if !atEnd && !onNext && !boarded { break }
            // Las otras dos, sólo si la lectura anterior ya lo proponía.
            if !atEnd && previous?.pendingLeg != index + 1 {
                pending = index + 1
                break
            }
            index += 1
            projection = next
        }
        let leg = legs[index]
        let finalDestination = legs[legs.count - 1].to.position
        let last = index == legs.count - 1
        let arrived = (last && projection.remainingMeters < arrivedMeters)
            || (position.distance(to: finalDestination) < arrivedMeters && (index > 0 || legs.count == 1))
        if arrived { return NavProgress(legIndex: index, phase: .arrived, metersToLegEnd: 0, located: true) }
        let phase: NavPhase
        switch leg.mode {
        case .walk, .other:
            phase = .walking
        case .bizi:
            phase = projection.alongMeters < movedAwayMeters && position.distance(to: leg.from.position) < boardRadiusMeters
                ? .unlocking : .cycling
        case .bus, .tram:
            if previous?.legIndex == index && previous?.phase == .riding {
                phase = .riding // una vez dentro, no se vuelve a "esperando" por un salto del GPS
            } else if projection.alongMeters < movedAwayMeters || position.distance(to: leg.from.position) < boardRadiusMeters {
                phase = .waiting
            } else {
                phase = .riding
            }
        }
        let upcoming = phase == .riding ? stopsAhead(leg, riderAlong: projection.alongMeters) : stops(of: leg)
        let offRoute = projection.offsetMeters > offRouteMeters
        return NavProgress(
            legIndex: index,
            phase: phase,
            metersToLegEnd: projection.remainingMeters,
            upcomingStops: leg.mode.isTransit ? upcoming : [],
            offRoute: offRoute,
            located: true,
            pendingLeg: pending,
            offRouteCount: offRoute ? (previous?.offRouteCount ?? 0) + 1 : 0
        )
    }

    private static func project(_ leg: Leg, _ position: Coordinates) -> Projection {
        PolylineProjection.project(leg.path, position)
            ?? Projection(offsetMeters: .infinity, alongMeters: 0, lengthMeters: 0, nearest: position, index: 0)
    }

    /// Al empezar: el tramo sobre el que se está, prefiriendo el que toca por la hora.
    private static func firstLeg(_ journey: Journey, _ position: Coordinates, _ now: Date) -> Int {
        let byTime = journey.legs.firstIndex { now < $0.end } ?? 0
        let close = journey.legs.indices.filter { project(journey.legs[$0], position).offsetMeters < leftLegMeters }
        if close.isEmpty { return 0 }
        return close.contains(byTime) ? byTime : close[0]
    }

    private static func timePhase(_ leg: Leg, _ now: Date) -> NavPhase {
        switch leg.mode {
        case .walk, .other: return .walking
        case .bizi: return now < leg.start.addingTimeInterval(60) ? .unlocking : .cycling
        case .bus, .tram: return now < leg.start ? .waiting : .riding
        }
    }

    /// Todas las paradas del tramo (intermedias y la de bajada).
    public static func stops(of leg: Leg) -> [LegPlace] { leg.mode.isTransit ? leg.stops + [leg.to] : [] }

    private static func stopsAhead(_ leg: Leg, riderAlong: Double) -> [LegPlace] {
        let shape = leg.path
        let ahead = stops(of: leg).filter { stop in
            let along = PolylineProjection.project(shape, stop.position)?.alongMeters ?? .greatestFiniteMagnitude
            return along > riderAlong + passedMarginMeters
        }
        // La de bajada siempre queda hasta llegar.
        return ahead.isEmpty ? [leg.to] : ahead
    }

    public static func length(of leg: Leg) -> Double { PolylineProjection.length(leg.path) }

    /// Cuándo se llega al final de un tramo en vehículo. Ya subido, sale de la marcha real y no del horario.
    public static func legEndETA(_ leg: Leg, progress: NavProgress, onboard: Onboard?, now: Date) -> Date {
        guard let boarded = onboard, boarded.legIndex == progress.legIndex else { return max(leg.end, now) }
        let length = length(of: leg)
        let eta: Date
        if progress.located, let remaining = progress.metersToLegEnd, length > 0 {
            eta = now.addingTimeInterval(leg.duration * min(max(remaining / length, 0), 1))
        } else {
            eta = boarded.since.addingTimeInterval(leg.duration)
        }
        return max(eta, now)
    }

    /// Hora de llegada al destino. Con el último vehículo ya cogido, la del tramo más lo que queda a pie.
    public static func arrivalETA(_ journey: Journey, progress: NavProgress, onboard: Onboard?, now: Date) -> Date {
        guard journey.legs.indices.contains(progress.legIndex), onboard?.legIndex == progress.legIndex else { return journey.end }
        let after = journey.legs.suffix(from: progress.legIndex + 1)
        if after.contains(where: { $0.mode.isTransit }) { return journey.end }
        let rest = after.reduce(0) { $0 + $1.duration }
        return legEndETA(journey.legs[progress.legIndex], progress: progress, onboard: onboard, now: now).addingTimeInterval(rest)
    }
}

public enum Boarding {
    /// Andando hacia la parada o estación, el botón sale a menos de esto.
    public static let nearMeters = 250.0

    /// El tramo en vehículo que el botón confirmaría ahora, o `nil` si no toca.
    public static func target(_ journey: Journey, progress: NavProgress?, onboard: Onboard?) -> Int? {
        guard let progress, progress.phase != .arrived else { return nil }
        let legs = journey.legs
        let index = progress.legIndex
        guard legs.indices.contains(index) else { return nil }
        if legs[index].mode.isVehicle { return onboard?.legIndex == index ? nil : index }
        guard index + 1 < legs.count, legs[index + 1].mode.isVehicle, onboard?.legIndex != index + 1 else { return nil }
        if let remaining = progress.metersToLegEnd, remaining >= nearMeters { return nil }
        return index + 1
    }
}

/// Esperando en la parada: los próximos pasos en tiempo real de la línea del viaje.
public enum Departures {
    /// Los dos o tres próximos de `line` hacia `headsign`, en minutos.
    public static func forLine(_ arrivals: [Arrival], line: String?, headsign: String?, max: Int = 3) -> [Int] {
        guard let line else { return [] }
        let wanted = normalizeLine(line)
        let ofLine = arrivals.filter { normalizeLine($0.line) == wanted }
        let words = significantWords(headsign ?? "")
        let sameWay = words.isEmpty ? ofLine : ofLine.filter { !significantWords($0.destination).isDisjoint(with: words) }
        let chosen = sameWay.isEmpty ? ofLine : sameWay
        return Array(chosen.compactMap(\.estimate.minutes).sorted().prefix(max))
    }

    /// "L1", "l 1" y "1" son la misma línea; "Ci1" y "CI1" también.
    public static func normalizeLine(_ line: String) -> String {
        var s = String(line.uppercased().filter { $0.isLetter || $0.isNumber })
        if s.hasPrefix("L") { s.removeFirst() }
        while s.hasPrefix("0") { s.removeFirst() }
        return s
    }

    private static let stopWords: Set<String> = ["DE", "DEL", "LA", "LAS", "LOS", "EL", "AV", "AVDA", "AVENIDA", "PLAZA", "PZA", "CALLE", "PASEO", "Y"]

    static func significantWords(_ text: String) -> Set<String> {
        let folded = text.uppercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
        return Set(folded.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .map(String.init)
            .filter { $0.count >= 3 && !stopWords.contains($0) })
    }
}

/// El abono de Bizi de la persona: cambia lo que cuesta cada tramo de tiempo.
public enum BiziPass: String, CaseIterable, Codable, Sendable {
    case yearOrMonth, day, single
}

/// Lo que cuesta un uso de Bizi según su duración (tarifas 2026, bizi.zaragoza.es/tarifas): la
/// primera media hora (gratis con abono anual o mensual, 0,50 € con el de día, 1 € el viaje suelto),
/// de media hora a la hora otro tanto (0,50 € o 1 €) y, pasada la hora, 5 € cada media hora.
public enum BiziFare {
    public static let bandMinutes = 30
    public static let lateBandCents = 500
    /// Avisa con estos minutos de antelación antes de que empiece a cobrar más.
    public static let warnBeforeMinutes = 5

    public static func bandCents(_ pass: BiziPass, band: Int) -> Int {
        switch band {
        case 0:
            switch pass {
            case .yearOrMonth: return 0
            case .day: return 50
            case .single: return 100
            }
        case 1:
            return pass == .single ? 100 : 50
        default:
            return lateBandCents
        }
    }

    /// La franja en la que se está (0 hasta los 30 min, 1 hasta la hora…).
    public static func band(elapsed: TimeInterval) -> Int {
        guard elapsed > 0 else { return 0 }
        return Int((elapsed * 1000 - 1) / Double(bandMinutes * 60_000))
    }

    /// Lo que se lleva gastado en este uso, en céntimos.
    public static func costCents(_ pass: BiziPass, elapsed: TimeInterval) -> Int {
        (0...band(elapsed: elapsed)).reduce(0) { $0 + bandCents(pass, band: $1) }
    }

    public struct Warning: Equatable, Sendable {
        public let atMinutes: Int
        public let band: Int
        /// Cinco minutos antes de que empiece la franja (si no, al empezar).
        public let soon: Bool
        public let addedCents: Int
        public let totalCents: Int
        /// Se acaba lo gratis (sólo con abono anual o mensual).
        public var endsFree: Bool { band == 1 && totalCents == addedCents }
    }

    public static func warnings(_ pass: BiziPass, untilMinutes: Int) -> [Warning] {
        var result: [Warning] = []
        var band = 1
        while band * bandMinutes - warnBeforeMinutes <= untilMinutes {
            let start = band * bandMinutes
            let added = bandCents(pass, band: band)
            let total = (0...band).reduce(0) { $0 + bandCents(pass, band: $1) }
            if added > 0 {
                result.append(Warning(atMinutes: start - warnBeforeMinutes, band: band, soon: true, addedCents: added, totalCents: total))
                result.append(Warning(atMinutes: start, band: band, soon: false, addedCents: added, totalCents: total))
            }
            band += 1
        }
        return result.filter { $0.atMinutes <= untilMinutes }
    }

    /// El aviso que toca dar ahora: el último ya alcanzado que no se dio.
    public static func due(_ pass: BiziPass, elapsed: TimeInterval, lastGivenMinutes: Int) -> Warning? {
        warnings(pass, untilMinutes: Int(elapsed / 60)).last { $0.atMinutes > lastGivenMinutes }
    }

    /// "0,50 €", "5 €", "10,50 €".
    public static func format(_ cents: Int) -> String {
        cents % 100 == 0 ? "\(cents / 100) €" : String(format: "%d,%02d €", cents / 100, cents % 100)
    }
}

/// Una estación Bizi vista por los desvíos: su posición y disponibilidad.
public struct BiziStation: Sendable, Equatable {
    public let key: StopKey
    public let number: String?
    public let name: String
    public let position: Coordinates
    public let bikesAvailable: Int
    public let docksAvailable: Int
    public let inService: Bool

    public init(key: StopKey, number: String?, name: String, position: Coordinates, bikesAvailable: Int, docksAvailable: Int, inService: Bool) {
        self.key = key
        self.number = number
        self.name = name
        self.position = position
        self.bikesAvailable = bikesAvailable
        self.docksAvailable = docksAvailable
        self.inService = inService
    }

    public init?(_ stop: Stop) {
        guard stop.mode == .bizi, let bizi = stop.bizi else { return nil }
        key = stop.key
        number = stop.number
        name = stop.name
        position = stop.position
        bikesAvailable = bizi.bikesAvailable
        docksAvailable = bizi.docksAvailable
        inService = bizi.inService
    }
}

/// Yendo en Bizi: si la estación de destino se queda sin anclajes cuando ya se está llegando, busca
/// otra cerca del destino final y cambia el viaje para dejar la bici allí.
public enum BiziRedirect {
    public static let lowDocks = 1
    public static let minDocks = 3
    /// Se mira cuando quedan menos de estos metros de bici.
    public static let approachMeters = 700.0
    public static let maxWalkMeters = 800.0

    public static func needsAlternative(_ station: BiziStation?) -> Bool {
        guard let station else { return false }
        return !station.inService || station.docksAvailable <= lowDocks
    }

    public static func alternative(_ stations: [BiziStation], rider: Coordinates, destination: Coordinates, exclude: Set<String>) -> BiziStation? {
        stations
            .filter { $0.inService && $0.docksAvailable >= minDocks && !exclude.contains($0.key.apiId) }
            .map { ($0, $0.position.distance(to: destination)) }
            .filter { $0.1 <= maxWalkMeters }
            .min { $0.1 + 0.5 * $0.0.position.distance(to: rider) < $1.1 + 0.5 * $1.0.position.distance(to: rider) }?
            .0
    }

    public static func finalDestination(_ journey: Journey, bikeLeg: Int) -> Coordinates {
        journey.legs.count > bikeLeg + 1 ? journey.legs[journey.legs.count - 1].to.position : journey.legs[bikeLeg].to.position
    }

    public static func redirect(_ journey: Journey, bikeLeg: Int, station: BiziStation, rider: Coordinates) -> Journey {
        var legs = journey.legs
        let leg = legs[bikeLeg]
        let place = LegPlace(name: station.name, position: station.position, biziNumber: station.number)
        let shape = leg.path
        let along = PolylineProjection.project(shape, rider)?.alongMeters ?? 0
        legs[bikeLeg].to = place
        legs[bikeLeg].shape = PolylineProjection.cut(shape, along) + [station.position]
        if bikeLeg + 1 < legs.count, legs[bikeLeg + 1].mode == .walk {
            let next = legs[bikeLeg + 1]
            legs[bikeLeg + 1].from = place
            legs[bikeLeg + 1].shape = [station.position, next.to.position]
            legs[bikeLeg + 1].distanceMeters = station.position.distance(to: next.to.position)
        } else if bikeLeg + 1 == legs.count, station.position.distance(to: leg.to.position) > 30 {
            // La bici era lo último: hay que andar de la nueva estación a la que se quería.
            let meters = station.position.distance(to: leg.to.position)
            legs.append(Leg(
                mode: .walk, from: place, to: LegPlace(name: leg.to.name, position: leg.to.position),
                start: leg.end, end: leg.end.addingTimeInterval(meters / 1.3), distanceMeters: meters,
                shape: [station.position, leg.to.position]
            ))
        }
        return Journey(legs: legs)
    }
}

/// Andando a coger la Bizi: si la estación de salida se queda sin bicis antes de llegar, busca otra
/// cerca con bicis y cambia el viaje para cogerla allí.
public enum BiziPickup {
    public static let lowBikes = 1
    public static let minBikes = 3
    public static let approachMeters = 600.0
    public static let maxDetourMeters = 600.0

    public static func needsAlternative(_ station: BiziStation?) -> Bool {
        guard let station else { return false }
        return !station.inService || station.bikesAvailable <= lowBikes
    }

    public static func alternative(
        _ stations: [BiziStation], walker: Coordinates, planned: Coordinates, dropOff: Coordinates, exclude: Set<String>
    ) -> BiziStation? {
        func score(_ s: BiziStation) -> Double {
            s.position.distance(to: walker) + 0.5 * max(s.position.distance(to: dropOff) - planned.distance(to: dropOff), 0)
        }
        return stations
            .filter { $0.inService && $0.bikesAvailable >= minBikes && !exclude.contains($0.key.apiId) }
            .filter { $0.position.distance(to: planned) <= maxDetourMeters }
            .min { score($0) < score($1) }
    }

    public static func redirect(_ journey: Journey, walkLeg: Int, station: BiziStation, walker: Coordinates) -> Journey {
        var legs = journey.legs
        guard walkLeg + 1 < legs.count, legs[walkLeg].mode == .walk, legs[walkLeg + 1].mode == .bizi else { return journey }
        let place = LegPlace(name: station.name, position: station.position, biziNumber: station.number)
        let walkShape = legs[walkLeg].path
        let walked = PolylineProjection.project(walkShape, walker)?.alongMeters ?? 0
        let newWalk = PolylineProjection.cut(walkShape, walked) + [station.position]
        legs[walkLeg].to = place
        legs[walkLeg].shape = newWalk
        legs[walkLeg].distanceMeters = PolylineProjection.length(newWalk)

        let bikeShape = legs[walkLeg + 1].path
        let joinAt = PolylineProjection.project(bikeShape, station.position)?.alongMeters ?? 0
        let newBike = [station.position] + PolylineProjection.rest(bikeShape, from: joinAt)
        legs[walkLeg + 1].from = place
        legs[walkLeg + 1].shape = newBike
        legs[walkLeg + 1].distanceMeters = PolylineProjection.length(newBike)
        return Journey(legs: legs)
    }
}
