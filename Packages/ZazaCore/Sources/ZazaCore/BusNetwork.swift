// Port a Swift de es.zazamoving.core.bus (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// La red de autobús urbano: qué postes recorre cada línea, en qué orden y cuánto tarda entre ellos,
/// más su frecuencia por hora. Sale del GTFS de Avanza con `tools/bus_network.py` (proyecto Android)
/// y va dentro de la app (`bus/network.json`).
public final class BusNetwork: @unchecked Sendable {
    public struct NetworkStop: Sendable, Hashable {
        public let number: String
        public let name: String
        public let position: Coordinates
    }

    public enum DayType: String, CaseIterable, Sendable {
        case weekday = "wd", saturday = "sa", sunday = "su"

        static var madrid: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Madrid") ?? .current
            return calendar
        }

        public static func of(_ date: Date) -> DayType {
            switch madrid.component(.weekday, from: date) {
            case 7: return .saturday
            case 1: return .sunday
            default: return .weekday
            }
        }
    }

    /// Un recorrido de una línea en un sentido (las líneas tienen variantes cortas).
    public final class Pattern: @unchecked Sendable, Hashable {
        public let line: String
        public let headsign: String
        /// Números de poste en orden.
        public let stops: [String]
        /// Segundos desde la cabecera hasta cada poste.
        public let times: [Int]
        let encodedShape: String
        /// Índice de `shape` donde está cada poste.
        let cuts: [Int]
        let headway: [DayType: [Int]]
        /// Color oficial de la línea, `RRGGBB` (vacío si el GTFS no lo da).
        public let color: String
        public private(set) lazy var shape: [Coordinates] = Polyline.decode(encodedShape, precision: 5)

        init(line: String, headsign: String, stops: [String], times: [Int], encodedShape: String, cuts: [Int], headway: [DayType: [Int]], color: String) {
            self.line = line
            self.headsign = headsign
            self.stops = stops
            self.times = times
            self.encodedShape = encodedShape
            self.cuts = cuts
            self.headway = headway
            self.color = color
        }

        public static func == (a: Pattern, b: Pattern) -> Bool { a === b }
        public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

        /// El trazado entre dos postes del recorrido (índices de `stops`).
        public func shapeBetween(_ from: Int, _ to: Int) -> [Coordinates] {
            let points = shape
            guard !points.isEmpty else { return [] }
            let start = from < cuts.count ? min(max(cuts[from], 0), points.count) : 0
            let end = to < cuts.count ? min(max(cuts[to], start), points.count - 1) : points.count - 1
            guard start <= end else { return [] }
            return Array(points[start...end])
        }

        /// Minutos entre buses que salen de cabecera a la `hour` (0–27) del `day`; 0 si no hay.
        public func headwayMinutes(_ day: DayType, hour: Int) -> Int {
            guard let list = headway[day], hour >= 0, hour < list.count else { return 0 }
            return list[hour]
        }
    }

    public let version: String
    public let stops: [String: NetworkStop]
    public let patterns: [Pattern]

    init(version: String, stops: [String: NetworkStop], patterns: [Pattern]) {
        self.version = version
        self.stops = stops
        self.patterns = patterns
    }

    private struct PatternDto: Decodable {
        var line: String?
        var headsign: String?
        var stops: [String]?
        var times: [Int]?
        var shape: String?
        var cuts: [Int]?
        var headway: [String: [Int]]?
        var color: String?
    }

    private struct NetworkDto: Decodable {
        var version: String?
        var patterns: [PatternDto]?
    }

    public static func parse(_ data: Data) -> Outcome<BusNetwork> {
        do {
            let dto = try JSONDecoder().decode(NetworkDto.self, from: data)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(.malformedResponse("red de bus"))
            }
            var stops: [String: NetworkStop] = [:]
            for (number, value) in (root["stops"] as? [String: Any]) ?? [:] {
                guard let values = value as? [Any], values.count >= 2,
                      let lat = (values[0] as? NSNumber)?.doubleValue,
                      let lon = (values[1] as? NSNumber)?.doubleValue else { continue }
                let name = values.count > 2 ? (values[2] as? String ?? "") : ""
                stops[number] = NetworkStop(number: number, name: name, position: Coordinates(latitude: lat, longitude: lon))
            }
            let patterns: [Pattern] = (dto.patterns ?? []).compactMap { p in
                let list = p.stops ?? []
                let times = p.times ?? []
                guard list.count >= 2, list.count == times.count, list.allSatisfy({ stops[$0] != nil }) else { return nil }
                var headway: [DayType: [Int]] = [:]
                for day in DayType.allCases { headway[day] = p.headway?[day.rawValue] ?? [] }
                return Pattern(
                    line: p.line ?? "", headsign: p.headsign ?? "", stops: list, times: times,
                    encodedShape: p.shape ?? "", cuts: p.cuts ?? [], headway: headway, color: p.color ?? ""
                )
            }
            return .success(BusNetwork(version: dto.version ?? "", stops: stops, patterns: patterns))
        } catch {
            return .failure(.malformedResponse("red de bus: \(error)"))
        }
    }
}

/// El recorrido de una línea de bus para dibujarlo: sus trazados, sus postes y hacia dónde va.
public struct LineRoute: Sendable, Equatable {
    public let line: String
    /// Cada trazado, sin repetir.
    public let shapes: [[Coordinates]]
    /// Números de poste, en orden de recorrido y sin repetir.
    public let stops: [String]
    /// Destinos, de los recorridos más largos a los más cortos.
    public let headsigns: [String]
    /// Color oficial `RRGGBB`, o vacío.
    public let color: String

    public static func fromNetwork(_ network: BusNetwork, line: String) -> LineRoute? {
        let patterns = network.patterns
            .filter { $0.line.caseInsensitiveCompare(line) == .orderedSame }
            .sorted { $0.stops.count > $1.stops.count }
        guard let first = patterns.first else { return nil }
        var seenShapes = Set<String>()
        var shapes: [[Coordinates]] = []
        for p in patterns where seenShapes.insert(p.encodedShape).inserted {
            let shape = p.shape
            if shape.count >= 2 { shapes.append(shape) }
        }
        var seenStops = Set<String>()
        let stops = patterns.flatMap(\.stops).filter { seenStops.insert($0).inserted }
        var seenHeadsigns = Set<String>()
        let headsigns = patterns.map { $0.headsign.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seenHeadsigns.insert($0).inserted }
        return LineRoute(line: first.line, shapes: shapes, stops: stops, headsigns: headsigns, color: first.color)
    }
}

/// Rutas en autobús urbano calculadas en el móvil: Transitous no tiene los horarios de Avanza.
/// 1. `candidates`: con la red busca viajes directos y con un transbordo entre los postes cercanos.
/// 2. `journeys`: les pone hora, con los tiempos en directo de los postes de subida si se sale ahora,
///    o con la frecuencia de la línea (tramo marcado como `estimated`).
public final class BusPlanner: @unchecked Sendable {
    public static let defaultSpeed = WalkingPace.defaultMetersPerSecond
    /// Hasta dónde se anda a un poste.
    public static let accessMeters = 650.0
    /// Hasta dónde se anda en un transbordo.
    public static let transferMeters = 200.0
    private static let detour = 1.25
    private static let minTransferSeconds = 60
    private static let transferPenaltySeconds = 5 * 60
    private static let transferMustSaveSeconds = 5 * 60
    private static let maxDirect = 4
    private static let maxTransfer = 2
    private static let maxLivePostes = 10
    /// Más allá de esto el tiempo real ya no dice nada: Avanza sólo anuncia dos buses.
    private static let liveHorizon: TimeInterval = 45 * 60

    public struct Ride: Sendable {
        public let pattern: BusNetwork.Pattern
        public let board: Int
        public let alight: Int
        public var boardStop: String { pattern.stops[board] }
        public var alightStop: String { pattern.stops[alight] }
        public var rideSeconds: Int { pattern.times[alight] - pattern.times[board] }
    }

    public struct Candidate: Sendable {
        public let rides: [Ride]
        let cost: Int
    }

    private let network: BusNetwork
    private let byStop: [String: [(BusNetwork.Pattern, Int)]]
    private var transferIndex: [String: [(String, Double)]] = [:]
    private let lock = NSLock()

    public init(network: BusNetwork) {
        self.network = network
        var map: [String: [(BusNetwork.Pattern, Int)]] = [:]
        for p in network.patterns {
            for (i, s) in p.stops.enumerated() { map[s, default: []].append((p, i)) }
        }
        byStop = map
    }

    private func neighbours(_ stop: String, speed: Double) -> [(String, Int)] {
        guard let origin = network.stops[stop] else { return [] }
        lock.lock()
        let cached = transferIndex[stop]
        lock.unlock()
        let list: [(String, Double)]
        if let cached {
            list = cached
        } else {
            list = network.stops.values
                .map { ($0.number, origin.position.distance(to: $0.position)) }
                .filter { $0.1 <= Self.transferMeters }
            lock.lock()
            transferIndex[stop] = list
            lock.unlock()
        }
        return list.map { ($0.0, Self.walkSeconds($0.1, speed)) }
    }

    public func candidates(from: Coordinates, to: Coordinates, walkSpeed: Double = BusPlanner.defaultSpeed) -> [Candidate] {
        let access = nearby(from, speed: walkSpeed)
        let egress = nearby(to, speed: walkSpeed)
        guard !access.isEmpty, !egress.isEmpty else { return [] }
        let big = Int.max / 4

        var direct: [String: Candidate] = [:]
        var reach: [ObjectIdentifier: (BusNetwork.Pattern, [Int], [Int])] = [:]
        for p in network.patterns {
            var best = [Int](repeating: big, count: p.stops.count)
            var boardAt = [Int](repeating: -1, count: p.stops.count)
            var bestStart = big
            var bestStartIndex = -1
            for k in p.stops.indices {
                if bestStartIndex >= 0 {
                    best[k] = bestStart + p.times[k]
                    boardAt[k] = bestStartIndex
                }
                if let walk = access[p.stops[k]], walk - p.times[k] < bestStart {
                    bestStart = walk - p.times[k]
                    bestStartIndex = k
                }
            }
            if bestStartIndex < 0 { continue }
            reach[ObjectIdentifier(p)] = (p, best, boardAt)
            for k in p.stops.indices {
                guard let out = egress[p.stops[k]], boardAt[k] >= 0 else { continue }
                let cost = best[k] + out + headwayPenalty(p)
                if let current = direct[p.line], current.cost <= cost { continue }
                direct[p.line] = Candidate(rides: [Ride(pattern: p, board: boardAt[k], alight: k)], cost: cost)
            }
        }

        var toEnd: [ObjectIdentifier: ([Int], [Int])] = [:]
        for p in network.patterns {
            var cost = [Int](repeating: big, count: p.stops.count)
            var alightAt = [Int](repeating: -1, count: p.stops.count)
            var bestEnd = big
            var bestEndIndex = -1
            for m in p.stops.indices.reversed() {
                if bestEndIndex >= 0 {
                    cost[m] = bestEnd - p.times[m]
                    alightAt[m] = bestEndIndex
                }
                if let out = egress[p.stops[m]], p.times[m] + out < bestEnd {
                    bestEnd = p.times[m] + out
                    bestEndIndex = m
                }
            }
            if bestEndIndex >= 0 { toEnd[ObjectIdentifier(p)] = (cost, alightAt) }
        }

        var transfers: [String: Candidate] = [:]
        for (_, entry) in reach {
            let (p1, best, boardAt) = entry
            for k in p1.stops.indices where boardAt[k] >= 0 {
                for (m, walk) in neighbours(p1.stops[k], speed: walkSpeed) {
                    for (p2, mIndex) in byStop[m] ?? [] {
                        if p2.line == p1.line { continue }
                        guard let (cost, alightAt) = toEnd[ObjectIdentifier(p2)], alightAt[mIndex] >= 0 else { continue }
                        let total = best[k] + walk + Self.minTransferSeconds + cost[mIndex]
                            + headwayPenalty(p1) + headwayPenalty(p2) + Self.transferPenaltySeconds
                        let key = p1.line + ">" + p2.line
                        if let current = transfers[key], current.cost <= total { continue }
                        transfers[key] = Candidate(
                            rides: [Ride(pattern: p1, board: boardAt[k], alight: k), Ride(pattern: p2, board: mIndex, alight: alightAt[mIndex])],
                            cost: total
                        )
                    }
                }
            }
        }

        // Si andando se llega antes, el bus no tiene sentido.
        let walkOnly = Self.walkSeconds(from.distance(to: to), walkSpeed)
        let directs = direct.values.filter { $0.cost < walkOnly }.sorted { $0.cost < $1.cost }.prefix(Self.maxDirect)
        let bestDirect = directs.first?.cost ?? big
        let withTransfer = transfers.values
            .filter { $0.cost < walkOnly && $0.cost < bestDirect - Self.transferMustSaveSeconds }
            .sorted { $0.cost < $1.cost }
            .prefix(Self.maxTransfer)
        return Array(directs) + Array(withTransfer)
    }

    /// Postes a los que hay que pedir el tiempo real: donde se sube a cada bus.
    public func postesToAsk(_ candidates: [Candidate]) -> Set<String> {
        var seen: [String] = []
        for c in candidates {
            for r in c.rides where !seen.contains(r.boardStop) { seen.append(r.boardStop) }
        }
        return Set(seen.prefix(Self.maxLivePostes))
    }

    /// Pone hora a los candidatos. `live`: llegadas en directo por número de poste.
    public func journeys(
        from: Coordinates, to: Coordinates, candidates: [Candidate], departure: Date, now: Date,
        live: [String: [Arrival]], walkSpeed: Double = BusPlanner.defaultSpeed
    ) -> [Journey] {
        candidates.compactMap { timed(from: from, to: to, candidate: $0, departure: departure, now: now, live: live, speed: walkSpeed) }
    }

    private func timed(
        from: Coordinates, to: Coordinates, candidate: Candidate, departure: Date, now: Date,
        live: [String: [Arrival]], speed: Double
    ) -> Journey? {
        var legs: [Leg] = []
        var position = from
        var clock = departure
        for ride in candidate.rides {
            guard let board = network.stops[ride.boardStop], let alight = network.stops[ride.alightStop] else { return nil }
            let walk = TimeInterval(Self.walkSeconds(position.distance(to: board.position), speed))
            let atStop = clock.addingTimeInterval(walk + (legs.isEmpty ? 0 : TimeInterval(Self.minTransferSeconds)))
            guard let (bus, realTime) = nextBus(ride, atStop: atStop, now: now, arrivals: live[ride.boardStop]) else { return nil }
            if walk >= 30 {
                // Al principio se sale justo a tiempo; en un transbordo se anda nada más bajar.
                let walkStart = legs.isEmpty ? bus.addingTimeInterval(-walk) : clock
                legs.append(walkLeg(position, board.position, board.name, walkStart, walkStart.addingTimeInterval(walk)))
            }
            let end = bus.addingTimeInterval(TimeInterval(ride.rideSeconds))
            let intermediate: [LegPlace] = (ride.alight - ride.board > 1)
                ? ((ride.board + 1)..<ride.alight).compactMap { index in
                    network.stops[ride.pattern.stops[index]].map { LegPlace(name: $0.name, position: $0.position) }
                }
                : []
            legs.append(Leg(
                mode: .bus,
                from: LegPlace(name: board.name, position: board.position),
                to: LegPlace(name: alight.name, position: alight.position),
                start: bus, end: end,
                line: ride.pattern.line,
                headsign: ride.pattern.headsign,
                intermediateStops: max(ride.alight - ride.board - 1, 0),
                realTime: realTime,
                shape: ride.pattern.shapeBetween(ride.board, ride.alight),
                estimated: !realTime,
                stops: intermediate
            ))
            position = alight.position
            clock = end
        }
        let out = TimeInterval(Self.walkSeconds(position.distance(to: to), speed))
        if out >= 30 { legs.append(walkLeg(position, to, "", clock, clock.addingTimeInterval(out))) }
        return Journey(legs: legs)
    }

    private func nextBus(_ ride: Ride, atStop: Date, now: Date, arrivals: [Arrival]?) -> (Date, Bool)? {
        let liveWindow = atStop.timeIntervalSince(now) <= Self.liveHorizon
        if liveWindow, let arrivals {
            let times = matching(ride.pattern, arrivals).compactMap { arrival -> Date? in
                arrival.estimate.minutes.map { now.addingTimeInterval(TimeInterval($0 * 60)) }
            }.sorted()
            if let first = times.first(where: { $0 >= atStop }) { return (first, true) }
            if let last = times.last {
                let headway = headwayAt(ride, last)
                if headway > 0 {
                    var t = last
                    while t < atStop { t = t.addingTimeInterval(TimeInterval(headway * 60)) }
                    return (t, false)
                }
            }
        }
        let headway = headwayAt(ride, atStop)
        guard headway > 0 else { return nil }
        return (atStop.addingTimeInterval(TimeInterval(headway * 30)), false)
    }

    private func matching(_ pattern: BusNetwork.Pattern, _ arrivals: [Arrival]) -> [Arrival] {
        let sameLine = arrivals.filter { $0.line.caseInsensitiveCompare(pattern.line) == .orderedSame }
        if sameLine.count <= 1 { return sameLine }
        let target = Self.words(pattern.headsign)
        let byDestination = sameLine.filter { !Self.words($0.destination).isDisjoint(with: target) }
        return byDestination.isEmpty ? sameLine : byDestination
    }

    /// Frecuencia del recorrido para un bus que pasa por el poste de subida a `date`. De madrugada
    /// mira también las horas 24–27 del día anterior (los búhos).
    private func headwayAt(_ ride: Ride, _ date: Date) -> Int {
        let pattern = ride.pattern
        let local = date.addingTimeInterval(-TimeInterval(pattern.times[ride.board]))
        let calendar = BusNetwork.DayType.madrid
        let hour = calendar.component(.hour, from: local)
        let today = pattern.headwayMinutes(.of(local), hour: hour)
        if today > 0 { return today }
        if hour < 4, let yesterday = calendar.date(byAdding: .day, value: -1, to: local) {
            return pattern.headwayMinutes(.of(yesterday), hour: hour + 24)
        }
        return 0
    }

    private func nearby(_ point: Coordinates, speed: Double) -> [String: Int] {
        var result: [String: Int] = [:]
        for stop in network.stops.values {
            let d = point.distance(to: stop.position)
            if d <= Self.accessMeters { result[stop.number] = Self.walkSeconds(d, speed) }
        }
        return result
    }

    /// Las frecuencias largas cuentan como espera al comparar candidatos.
    private func headwayPenalty(_ pattern: BusNetwork.Pattern) -> Int {
        var typical: [Int] = []
        for d in BusNetwork.DayType.allCases {
            for h in 7...21 {
                let m = pattern.headwayMinutes(d, hour: h)
                if m > 0 { typical.append(m) }
            }
        }
        guard !typical.isEmpty else { return 30 * 60 }
        return typical.sorted()[typical.count / 2] * 30
    }

    private func walkLeg(_ from: Coordinates, _ to: Coordinates, _ name: String, _ start: Date, _ end: Date) -> Leg {
        Leg(
            mode: .walk, from: LegPlace(name: "", position: from), to: LegPlace(name: name, position: to),
            start: start, end: end, distanceMeters: from.distance(to: to) * Self.detour, shape: [from, to]
        )
    }

    static func walkSeconds(_ meters: Double, _ speed: Double) -> Int { Int(meters * detour / speed) }

    static func words(_ text: String) -> Set<String> {
        let folded = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
        return Set(folded.split { !($0.isLetter || $0.isNumber) || !$0.isASCII }.map(String.init).filter { $0.count >= 4 })
    }
}
