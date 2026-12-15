// Port a Swift de es.zazamoving.core.streets y core.bike (ZazaMoving, GPL-3.0-or-later).
// El modelo de bici y las penalizaciones de giro vienen de CoMaps (Apache-2.0, ver licences/).
import Foundation

/// Una ruta por las calles: el trazado, metros y segundos.
public struct StreetRoute: Sendable, Equatable {
    public var shape: [Coordinates]
    public var meters: Double
    public var seconds: Double

    public init(shape: [Coordinates], meters: Double, seconds: Double) {
        self.shape = shape
        self.meters = meters
        self.seconds = seconds
    }
}

/// Las calles de Zaragoza (`streets/graph.bin`, de `tools/street_graph.py` del proyecto Android) como
/// grafo dirigido: un tramo por cada par de nodos seguidos de una vía y sentido. Cada tramo lleva su
/// coste en bici (infinito si en bici no se puede) y a pie (infinito si no se puede andar).
public final class StreetGraph: @unchecked Sendable {
    // Marcas del fichero.
    static let yesBicycle = 1
    static let noCycleway = 2
    static let oneWay = 4
    static let bidirBicycle = 8
    static let onedirBicycle = 16
    static let privateAccess = 32
    static let noBicycle = 64
    static let noFoot = 128

    /// Una estación, una parada o un portal está a pocos metros de alguna vía.
    public static let snapMeters = 250.0
    private static let cellDegrees = 0.003
    private static let version = 2
    private static let noFootHighways: Set<String> = ["trunk", "trunk_link"]

    private let lat: [Int32]
    private let lon: [Int32]
    let firstEdge: [Int32]
    let edgeTo: [Int32]
    let edgeFrom: [Int32]
    let edgeMeters: [Float]
    let edgeWeight: [Float]
    let edgeEta: [Float]
    let edgeWalk: [Float]
    let edgeWay: [Int32]
    let wayHighway: [String]
    private var cellIndex: [Int64: [Int32]] = [:]

    public var nodeCount: Int { lat.count }
    public var edgeCount: Int { edgeTo.count }

    private init(
        lat: [Int32], lon: [Int32], firstEdge: [Int32], edgeTo: [Int32], edgeFrom: [Int32], edgeMeters: [Float],
        edgeWeight: [Float], edgeEta: [Float], edgeWalk: [Float], edgeWay: [Int32], wayHighway: [String]
    ) {
        self.lat = lat
        self.lon = lon
        self.firstEdge = firstEdge
        self.edgeTo = edgeTo
        self.edgeFrom = edgeFrom
        self.edgeMeters = edgeMeters
        self.edgeWeight = edgeWeight
        self.edgeEta = edgeEta
        self.edgeWalk = edgeWalk
        self.edgeWay = edgeWay
        self.wayHighway = wayHighway
        buildIndex()
    }

    func position(_ node: Int) -> Coordinates { Coordinates(latitude: latDeg(node), longitude: lonDeg(node)) }
    @inline(__always) func latDeg(_ node: Int) -> Double { Double(lat[node]) / 1e6 }
    @inline(__always) func lonDeg(_ node: Int) -> Double { Double(lon[node]) / 1e6 }

    func hasExit(_ node: Int, _ cost: [Float]) -> Bool {
        for e in Int(firstEdge[node])..<Int(firstEdge[node + 1]) where cost[e] != .infinity { return true }
        return false
    }

    // MARK: Nodo más cercano, con una rejilla

    private static func cellKey(_ y: Int64, _ x: Int64) -> Int64 { (y << 32) ^ (x & 0xFFFF_FFFF) }

    private func buildIndex() {
        var lists: [Int64: [Int32]] = [:]
        for node in 0..<nodeCount where firstEdge[node + 1] != firstEdge[node] {
            let key = Self.cellKey(Int64((latDeg(node) / Self.cellDegrees).rounded(.down)), Int64((lonDeg(node) / Self.cellDegrees).rounded(.down)))
            lists[key, default: []].append(Int32(node))
        }
        cellIndex = lists
    }

    func nearestNode(_ point: Coordinates, _ cost: [Float], maxMeters: Double = StreetGraph.snapMeters) -> Int? {
        let cy = Int64((point.latitude / Self.cellDegrees).rounded(.down))
        let cx = Int64((point.longitude / Self.cellDegrees).rounded(.down))
        var best: Int?
        var bestMeters = maxMeters
        for dy in Int64(-1)...1 {
            for dx in Int64(-1)...1 {
                guard let nodes = cellIndex[Self.cellKey(cy + dy, cx + dx)] else { continue }
                for raw in nodes {
                    let node = Int(raw)
                    let meters = Self.metersBetween(point.latitude, point.longitude, latDeg(node), lonDeg(node))
                    if meters < bestMeters && hasExit(node, cost) {
                        bestMeters = meters
                        best = node
                    }
                }
            }
        }
        return best
    }

    // MARK: A* sobre tramos

    /// De `start` a `goal` con el coste `cost` (más `turn` al pasar de un tramo a otro). Devuelve los tramos.
    func search(
        start: Int, goal: Int, cost: [Float], costPerMeter: Double,
        turn: (Int, Int) -> Double = { _, _ in 0 }
    ) -> [Int]? {
        let goalLat = latDeg(goal)
        let goalLon = lonDeg(goal)
        func heuristic(_ node: Int) -> Float {
            Float(Self.metersBetween(latDeg(node), lonDeg(node), goalLat, goalLon) * costPerMeter)
        }
        var best = [Float](repeating: .greatestFiniteMagnitude, count: edgeCount)
        var parent = [Int32](repeating: -1, count: edgeCount)
        var done = [Bool](repeating: false, count: edgeCount)
        var queue = MinHeap()

        for e in Int(firstEdge[start])..<Int(firstEdge[start + 1]) where cost[e] != .infinity {
            best[e] = cost[e]
            queue.push(priority: best[e] + heuristic(Int(edgeTo[e])), value: Int32(e))
        }
        while let entry = queue.pop() {
            let edge = Int(entry.value)
            if done[edge] { continue }
            done[edge] = true
            let node = Int(edgeTo[edge])
            if node == goal {
                var path: [Int] = []
                var e = edge
                while e >= 0 {
                    path.append(e)
                    e = Int(parent[e])
                }
                return path.reversed()
            }
            let from = edgeFrom[edge]
            for next in Int(firstEdge[node])..<Int(firstEdge[node + 1]) {
                if cost[next] == .infinity { continue }
                let target = edgeTo[next]
                if target == from && edgeWay[next] == edgeWay[edge] { continue } // sin dar media vuelta
                let candidate = best[edge] + cost[next] + Float(turn(edge, next))
                if candidate < best[next] {
                    best[next] = candidate
                    parent[next] = Int32(edge)
                    queue.push(priority: candidate + heuristic(Int(target)), value: Int32(next))
                }
            }
        }
        return nil
    }

    func route(from: Coordinates, to: Coordinates, path: [Int], seconds: Double, accessMetersPerSecond: Double) -> StreetRoute {
        var shape: [Coordinates] = [from, position(Int(edgeFrom[path[0]]))]
        shape.reserveCapacity(path.count + 3)
        for e in path { shape.append(position(Int(edgeTo[e]))) }
        shape.append(to)
        let access = from.distance(to: shape[1]) + shape[shape.count - 2].distance(to: to)
        let meters = access + path.reduce(0.0) { $0 + Double(edgeMeters[$1]) }
        return StreetRoute(shape: shape, meters: meters, seconds: seconds + access / accessMetersPerSecond)
    }

    // MARK: Lectura

    public enum ReadError: Error { case invalid(String) }

    /// Lee el fichero de `tools/street_graph.py`.
    public static func read(_ data: Data) throws -> StreetGraph {
        var reader = ByteReader(data: data)
        guard try reader.bytes(4) == Array("ZMBG".utf8) else { throw ReadError.invalid("No es una red de calles") }
        let version = Int(try reader.u16())
        guard version == Self.version else { throw ReadError.invalid("Versión \(version) no soportada") }
        _ = try reader.u64() // fecha de los datos
        _ = try reader.string() // fuente y licencia
        let highwayCount = Int(try reader.u8())
        var highways: [String] = []
        for _ in 0..<highwayCount { highways.append(try reader.string()) }
        let nodes = Int(try reader.u32())
        var lat = [Int32](repeating: 0, count: nodes)
        var lon = [Int32](repeating: 0, count: nodes)
        for i in 0..<nodes { lat[i] = Int32(bitPattern: try reader.u32()) }
        for i in 0..<nodes { lon[i] = Int32(bitPattern: try reader.u32()) }
        let ways = Int(try reader.u32())

        var wayHighway = [String](repeating: "", count: ways)
        var wayNodes = [[Int32]](repeating: [], count: ways)
        var bikeSpeed = [BikeModel.Speed?](repeating: nil, count: ways)
        var bikeOneWay = [Bool](repeating: false, count: ways)
        var walk = [Double](repeating: 0, count: ways)
        var outCount = [Int32](repeating: 0, count: nodes + 1)
        for way in 0..<ways {
            let code = Int(try reader.u8())
            guard code < highways.count else { throw ReadError.invalid("tipo de vía \(code)") }
            let highway = highways[code]
            let flags = Int(try reader.u8())
            let surface = Int(try reader.u8())
            let count = try reader.varint()
            var previous: Int32 = 0
            var list = [Int32](repeating: 0, count: count)
            for i in 0..<count {
                let raw = try reader.varint()
                previous &+= Int32(truncatingIfNeeded: (raw >> 1) ^ -(raw & 1))
                guard previous >= 0 && Int(previous) < nodes else { throw ReadError.invalid("nodo fuera de rango") }
                list[i] = previous
            }
            wayHighway[way] = highway
            wayNodes[way] = list
            if flags & noBicycle == 0 { bikeSpeed[way] = BikeModel.speed(highway: highway, flags: flags, surface: surface) }
            bikeOneWay[way] = BikeModel.isOneWay(flags: flags)
            if flags & (noFoot | privateAccess) == 0 && !noFootHighways.contains(highway) {
                walk[way] = walkFactor(highway, surface)
            }
            let forward = bikeSpeed[way] != nil || walk[way] > 0
            let backward = (bikeSpeed[way] != nil && !bikeOneWay[way]) || walk[way] > 0
            if count >= 2 {
                for i in 0..<(count - 1) {
                    if forward { outCount[Int(list[i])] += 1 }
                    if backward { outCount[Int(list[i + 1])] += 1 }
                }
            }
        }
        var firstEdge = [Int32](repeating: 0, count: nodes + 1)
        for n in 0..<nodes { firstEdge[n + 1] = firstEdge[n] + outCount[n] }
        let total = Int(firstEdge[nodes])
        var edgeTo = [Int32](repeating: 0, count: total)
        var edgeFrom = [Int32](repeating: 0, count: total)
        var edgeMeters = [Float](repeating: 0, count: total)
        var edgeWeight = [Float](repeating: 0, count: total)
        var edgeEta = [Float](repeating: 0, count: total)
        var edgeWalk = [Float](repeating: 0, count: total)
        var edgeWay = [Int32](repeating: 0, count: total)
        var fill = Array(firstEdge.prefix(nodes))

        func add(_ from: Int32, _ to: Int32, _ way: Int, _ bike: BikeModel.Speed?, _ walkFactor: Double) {
            let f = Int(from)
            let t = Int(to)
            let meters = metersBetween(Double(lat[f]) / 1e6, Double(lon[f]) / 1e6, Double(lat[t]) / 1e6, Double(lon[t]) / 1e6)
            let e = Int(fill[f])
            fill[f] += 1
            edgeTo[e] = to
            edgeFrom[e] = from
            edgeMeters[e] = Float(meters)
            edgeWeight[e] = bike.map { Float(meters / ($0.weight / 3.6)) } ?? .infinity
            edgeEta[e] = bike.map { Float(meters / ($0.eta / 3.6)) } ?? .infinity
            edgeWalk[e] = walkFactor > 0 ? Float(meters * walkFactor) : .infinity
            edgeWay[e] = Int32(way)
        }
        for way in 0..<ways {
            let list = wayNodes[way]
            let bike = bikeSpeed[way]
            if (bike == nil && walk[way] == 0) || list.count < 2 { continue }
            let backBike: BikeModel.Speed? = bikeOneWay[way] ? nil : bike
            for i in 0..<(list.count - 1) {
                add(list[i], list[i + 1], way, bike, walk[way])
                if backBike != nil || walk[way] > 0 { add(list[i + 1], list[i], way, backBike, walk[way]) }
            }
        }
        return StreetGraph(
            lat: lat, lon: lon, firstEdge: firstEdge, edgeTo: edgeTo, edgeFrom: edgeFrom, edgeMeters: edgeMeters,
            edgeWeight: edgeWeight, edgeEta: edgeEta, edgeWalk: edgeWalk, edgeWay: edgeWay, wayHighway: wayHighway
        )
    }

    /// A pie, cuánto "cuesta" cada metro según la vía: escaleras y caminos de tierra, algo más.
    private static func walkFactor(_ highway: String, _ surface: Int) -> Double {
        if highway == "steps" { return 1.6 }
        if ["track", "path", "bridleway"].contains(highway) && surface != 1 && surface != 2 { return 1.25 }
        return 1.0
    }

    /// Distancia en metros (equirectangular: sobra para tramos de calle).
    static func metersBetween(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let x = (lon2 - lon1) * .pi / 180 * cos((lat1 + lat2) / 2 * .pi / 180)
        let y = (lat2 - lat1) * .pi / 180
        return (x * x + y * y).squareRoot() * 6_371_000.0
    }
}

/// Lector de enteros little-endian.
struct ByteReader {
    let data: Data
    var offset: Int

    init(data: Data) {
        self.data = data
        offset = data.startIndex
    }

    mutating func u8() throws -> UInt8 {
        guard offset < data.endIndex else { throw StreetGraph.ReadError.invalid("fin de fichero") }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func bytes(_ count: Int) throws -> [UInt8] {
        guard offset + count <= data.endIndex else { throw StreetGraph.ReadError.invalid("fin de fichero") }
        defer { offset += count }
        return Array(data[offset..<(offset + count)])
    }

    mutating func u16() throws -> UInt16 {
        let b = try bytes(2)
        return UInt16(b[0]) | UInt16(b[1]) << 8
    }

    mutating func u32() throws -> UInt32 {
        let b = try bytes(4)
        return UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
    }

    mutating func u64() throws -> UInt64 {
        let low = UInt64(try u32())
        let high = UInt64(try u32())
        return low | high << 32
    }

    mutating func string() throws -> String {
        let length = Int(try u16())
        return String(decoding: try bytes(length), as: UTF8.self)
    }

    mutating func varint() throws -> Int {
        var result = 0
        var shift = 0
        while true {
            let byte = Int(try u8())
            result |= (byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
            if shift > 35 { throw StreetGraph.ReadError.invalid("varint") }
        }
    }
}

/// Montículo binario de mínimos (prioridad, valor), sin objetos por entrada.
struct MinHeap {
    private var priorities: [Float] = []
    private var values: [Int32] = []

    var isEmpty: Bool { values.isEmpty }

    mutating func push(priority: Float, value: Int32) {
        priorities.append(priority)
        values.append(value)
        var i = values.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            if priorities[parent] <= priorities[i] { break }
            priorities.swapAt(parent, i)
            values.swapAt(parent, i)
            i = parent
        }
    }

    mutating func pop() -> (priority: Float, value: Int32)? {
        guard let firstValue = values.first else { return nil }
        let first = (priorities[0], firstValue)
        let lastPriority = priorities.removeLast()
        let lastValue = values.removeLast()
        if !values.isEmpty {
            priorities[0] = lastPriority
            values[0] = lastValue
            var i = 0
            let n = values.count
            while true {
                let l = 2 * i + 1
                let r = l + 1
                var smallest = i
                if l < n && priorities[l] < priorities[smallest] { smallest = l }
                if r < n && priorities[r] < priorities[smallest] { smallest = r }
                if smallest == i { break }
                priorities.swapAt(smallest, i)
                values.swapAt(smallest, i)
                i = smallest
            }
        }
        return first
    }
}

/// Rutas a pie en el propio móvil, por aceras, calles peatonales y pasos.
public struct WalkRouter: Sendable {
    let graph: StreetGraph

    public init(graph: StreetGraph) { self.graph = graph }

    public func route(from: Coordinates, to: Coordinates, metersPerSecond: Double) -> StreetRoute? {
        guard let start = graph.nearestNode(from, graph.edgeWalk),
              let goal = graph.nearestNode(to, graph.edgeWalk) else { return nil }
        if start == goal {
            let d = from.distance(to: to)
            return StreetRoute(shape: [from, to], meters: d, seconds: d / metersPerSecond)
        }
        guard let path = graph.search(start: start, goal: goal, cost: graph.edgeWalk, costPerMeter: 1) else { return nil }
        let meters = path.reduce(0.0) { $0 + Double(graph.edgeMeters[$1]) }
        return graph.route(from: from, to: to, path: path, seconds: meters / metersPerSecond, accessMetersPerSecond: metersPerSecond)
    }
}

/// Rutas en bici en el propio móvil, como las calcula CoMaps: A* sobre los tramos, sumando lo que
/// cuesta cada giro según de qué vía a qué vía se gira.
public struct BikeRouter: Sendable {
    let graph: StreetGraph
    /// Lo que se anda hasta la vía y desde ella, con la bici en la mano.
    static let walkBikeMetersPerSecond = 1.1

    public init(graph: StreetGraph) { self.graph = graph }

    public func route(from: Coordinates, to: Coordinates) -> StreetRoute? {
        guard let start = graph.nearestNode(from, graph.edgeWeight),
              let goal = graph.nearestNode(to, graph.edgeWeight) else { return nil }
        if start == goal { return StreetRoute(shape: [from, to], meters: from.distance(to: to), seconds: 0) }
        guard let path = graph.search(
            start: start, goal: goal, cost: graph.edgeWeight, costPerMeter: 3.6 / BikeModel.maxWeightKmh, turn: turn
        ) else { return nil }
        var seconds = 0.0
        for i in path.indices {
            seconds += Double(graph.edgeEta[path[i]])
            if i > 0 { seconds += turn(path[i - 1], path[i]) }
        }
        return graph.route(from: from, to: to, path: path, seconds: seconds, accessMetersPerSecond: Self.walkBikeMetersPerSecond)
    }

    private func turn(_ from: Int, _ to: Int) -> Double {
        let fromWay = Int(graph.edgeWay[from])
        let toWay = Int(graph.edgeWay[to])
        if fromWay == toWay { return 0 }
        let angle = angle(Int(graph.edgeFrom[from]), Int(graph.edgeTo[from]), Int(graph.edgeTo[to]))
        return BikeModel.turnPenalty(from: graph.wayHighway[fromWay], to: graph.wayHighway[toWay], angleDegrees: angle)
    }

    /// Ángulo de giro en `b` yendo de `a` a `c`, en grados: positivo a la izquierda.
    private func angle(_ a: Int, _ b: Int, _ c: Int) -> Double {
        let k = cos(graph.latDeg(b) * .pi / 180)
        let x1 = (graph.lonDeg(b) - graph.lonDeg(a)) * k
        let y1 = graph.latDeg(b) - graph.latDeg(a)
        let x2 = (graph.lonDeg(c) - graph.lonDeg(b)) * k
        let y2 = graph.latDeg(c) - graph.latDeg(b)
        return atan2(x1 * y2 - y1 * x2, x1 * x2 + y1 * y2) * 180 / .pi
    }
}
