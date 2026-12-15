import XCTest
@testable import ZazaCore

/// Lee un fichero de prueba (Fixtures/) o un recurso de la app (Resources/ del proyecto).
enum TestFiles {
    static func fixture(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
            throw XCTSkip("falta la prueba \(name)")
        }
        return try Data(contentsOf: url)
    }

    static func fixtureText(_ name: String) throws -> String {
        String(decoding: try fixture(name), as: UTF8.self)
    }

    /// Recursos grandes de la app: `Resources/` del proyecto (o `ZAZA_RESOURCES` si se compila fuera).
    static func appResource(_ path: String, file: StaticString = #filePath) throws -> Data {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["ZAZA_RESOURCES"] {
            candidates.append(URL(fileURLWithPath: env).appendingPathComponent(path))
        }
        let here = URL(fileURLWithPath: "\(file)")
        candidates.append(here.deletingLastPathComponent().appendingPathComponent("../../../../Resources/\(path)").standardized)
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            return try Data(contentsOf: url)
        }
        throw XCTSkip("falta el recurso \(path)")
    }
}

final class RoutingTests: XCTestCase {

    // MARK: Transitous (MOTIS)

    private func journeys() throws -> [Journey] {
        try XCTUnwrap(Motis.parsePlan(try TestFiles.fixtureText("plan_bizi.json")).value)
    }

    func testMotisReadsBiziJourney() throws {
        let bizi = try XCTUnwrap(journeys().first { $0.usesBizi })
        XCTAssertEqual(bizi.legs.map(\.mode), [.walk, .bizi, .walk])
        let ride = bizi.legs[1]
        XCTAssertEqual(ride.from.biziNumber, "32")
        XCTAssertEqual(ride.from.name, "Hospital Provincial")
        XCTAssertEqual(ride.to.biziNumber, "133")
        XCTAssertEqual(ride.duration, 18 * 60)
        XCTAssertGreaterThan(ride.shape.count, 2)
    }

    func testMotisReadsTramAsL1() throws {
        let tram = try XCTUnwrap(journeys().flatMap(\.legs).first { $0.mode == .tram })
        XCTAssertEqual(tram.line, "L1")
        XCTAssertEqual(tram.headsign, "Avenida de la Academia")
        XCTAssertEqual(tram.from.name, "Plaza Aragón")
    }

    func testMergeAndFilter() throws {
        let all = try journeys()
        let merged = JourneyRanking.merge([all, all])
        XCTAssertEqual(merged.count, all.count)
        XCTAssertEqual(merged.map(\.end), merged.map(\.end).sorted())
        XCTAssertTrue(JourneyRanking.filter(merged, .tram).allSatisfy { $0.uses(.tram) })
        XCTAssertTrue(JourneyRanking.filter(merged, .bizi).allSatisfy(\.usesBizi))
    }

    func testPlanURLOptions() {
        let a = Coordinates(latitude: 41.65, longitude: -0.88)
        let b = Coordinates(latitude: 41.64, longitude: -0.90)
        let plain = Motis.planURL(from: a, to: b, departure: nil, query: .transit)
        XCTAssertFalse(plain.contains("pedestrianSpeed"))
        XCTAssertFalse(plain.contains("pedestrianProfile"))
        let custom = Motis.planURL(from: a, to: b, departure: Date(timeIntervalSince1970: 0), query: .tram,
                                   options: PlanOptions(pace: .slow, accessible: true))
        XCTAssertTrue(custom.contains("pedestrianSpeed=0.9"))
        XCTAssertTrue(custom.contains("pedestrianProfile=WHEELCHAIR"))
        XCTAssertTrue(custom.contains("transitModes=TRAM"))
        XCTAssertTrue(custom.contains("time=1970-01-01T00:00:00Z"))
    }

    func testDropsRegionalCoaches() {
        func leg(_ mode: String, _ stopId: String, _ agency: String, _ line: String) -> String {
            """
            {"mode":"\(mode)","from":{"name":"A","stopId":"\(stopId)","lat":41.6,"lon":-0.9},
             "to":{"name":"B","lat":41.61,"lon":-0.91},"startTime":"2026-12-01T10:00:00Z","endTime":"2026-12-01T10:20:00Z",
             "routeShortName":"\(line)","agencyName":"\(agency)"}
            """
        }
        let body = """
        {"itineraries":[
          {"legs":[\(leg("BUS", "es-Transporte-urbano-de-Zaragoza_123", "Avanza", "35"))]},
          {"legs":[\(leg("COACH", "es-alsa_1", "ALSA", "X"))]},
          {"legs":[\(leg("TRAM", "tram_1", "Tranvía", "TRA"))]}
        ]}
        """
        let lines = Motis.parsePlan(body).value?.compactMap { $0.legs.first?.line }
        XCTAssertEqual(lines, ["35", "L1"])
    }

    func testUnreadablePlanIsFailure() {
        XCTAssertNotNil(Motis.parsePlan("<html>").error)
    }

    func testPolyline() {
        let points = Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@", precision: 5)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].latitude, 38.5, accuracy: 1e-9)
        XCTAssertEqual(points[2].longitude, -126.453, accuracy: 1e-9)
        XCTAssertEqual(Polyline.encode(points, precision: 5), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    }

    func testProjection() throws {
        let shape = [Coordinates(latitude: 41.65, longitude: -0.90), Coordinates(latitude: 41.65, longitude: -0.89)]
        let p = try XCTUnwrap(PolylineProjection.project(shape, Coordinates(latitude: 41.6505, longitude: -0.895)))
        XCTAssertEqual(p.offsetMeters, 55.7, accuracy: 1)
        XCTAssertEqual(p.alongMeters, p.lengthMeters / 2, accuracy: 2)
        let cut = PolylineProjection.cut(shape, p.alongMeters)
        XCTAssertEqual(PolylineProjection.length(cut), p.alongMeters, accuracy: 1)
        let rest = PolylineProjection.rest(shape, from: p.alongMeters)
        XCTAssertEqual(PolylineProjection.length(rest), p.remainingMeters, accuracy: 1)
    }

    func testSavedJourneyRoundTrip() throws {
        let journey = try XCTUnwrap(journeys().first)
        let saved = SavedJourney(journey: journey, destination: "Casa", navigating: true)
        let data = try JSONEncoder().encode(saved)
        XCTAssertEqual(try JSONDecoder().decode(SavedJourney.self, from: data), saved)
    }

    // MARK: Calles (graph.bin)

    private static var cachedGraph: StreetGraph?

    private func graph() throws -> StreetGraph {
        if let cached = Self.cachedGraph { return cached }
        let graph = try StreetGraph.read(try TestFiles.appResource("streets/graph.bin"))
        Self.cachedGraph = graph
        return graph
    }

    func testBikeRouteOnRealStreets() throws {
        let graph = try graph()
        XCTAssertGreaterThan(graph.nodeCount, 10_000)
        // Plaza del Pilar → estación Delicias.
        let pilar = Coordinates(latitude: 41.6564, longitude: -0.8784)
        let delicias = Coordinates(latitude: 41.6589, longitude: -0.9113)
        let route = try XCTUnwrap(BikeRouter(graph: graph).route(from: pilar, to: delicias))
        XCTAssertGreaterThan(route.meters, pilar.distance(to: delicias))
        XCTAssertLessThan(route.meters, pilar.distance(to: delicias) * 1.8)
        // Entre 8 y 25 km/h de media.
        let kmh = route.meters / route.seconds * 3.6
        XCTAssertTrue((8...25).contains(kmh), "\(kmh) km/h")
    }

    func testWalkRouteOnRealStreets() throws {
        let graph = try graph()
        let a = Coordinates(latitude: 41.6488, longitude: -0.8891) // plaza de España
        let b = Coordinates(latitude: 41.6419, longitude: -0.8968) // plaza Paraíso… aprox.
        let route = try XCTUnwrap(WalkRouter(graph: graph).route(from: a, to: b, metersPerSecond: 1.2))
        XCTAssertGreaterThan(route.shape.count, 3)
        XCTAssertEqual(route.seconds, route.meters / 1.2, accuracy: 1)
    }

    // MARK: Bus en el móvil (network.json)

    private func network() throws -> BusNetwork {
        try XCTUnwrap(BusNetwork.parse(try TestFiles.appResource("bus/network.json")).value)
    }

    func testBusNetworkAndLineRoute() throws {
        let network = try network()
        XCTAssertGreaterThan(network.patterns.count, 50)
        let route = try XCTUnwrap(LineRoute.fromNetwork(network, line: "35"))
        XCTAssertFalse(route.shapes.isEmpty)
        XCTAssertGreaterThan(route.stops.count, 10)
        XCTAssertFalse(route.headsigns.isEmpty)
    }

    func testBusPlannerFindsUrbanBus() throws {
        let planner = BusPlanner(network: try network())
        // De la plaza San Francisco a la plaza de España: varias líneas directas.
        let from = Coordinates(latitude: 41.6436, longitude: -0.8988)
        let to = Coordinates(latitude: 41.6510, longitude: -0.8830)
        let candidates = planner.candidates(from: from, to: to)
        XCTAssertFalse(candidates.isEmpty)
        // Un martes a las 10:00 (hora de Madrid), sin tiempo real: por frecuencia.
        let departure = Date(timeIntervalSince1970: 1_796_029_200) // 2026-12-01 09:00 UTC
        let journeys = planner.journeys(from: from, to: to, candidates: candidates, departure: departure, now: departure, live: [:])
        XCTAssertFalse(journeys.isEmpty)
        let bus = try XCTUnwrap(journeys.first?.legs.first { $0.mode == .bus })
        XCTAssertTrue(bus.estimated)
        XCTAssertGreaterThan(bus.shape.count, 1)
        XCTAssertGreaterThanOrEqual(bus.start, departure)
    }

    func testBusPlannerUsesLiveTimes() throws {
        let planner = BusPlanner(network: try network())
        let from = Coordinates(latitude: 41.6436, longitude: -0.8988)
        let to = Coordinates(latitude: 41.6510, longitude: -0.8830)
        let candidates = planner.candidates(from: from, to: to)
        let first = try XCTUnwrap(candidates.first?.rides.first)
        let now = Date(timeIntervalSince1970: 1_796_029_200)
        let live = [first.boardStop: [
            Arrival(line: first.pattern.line, destination: first.pattern.headsign, estimate: .inMinutes(20)),
        ]]
        let journeys = planner.journeys(from: from, to: to, candidates: [candidates[0]], departure: now, now: now, live: live)
        let bus = try XCTUnwrap(journeys.first?.legs.first { $0.mode == .bus })
        XCTAssertTrue(bus.realTime)
        XCTAssertEqual(bus.start, now.addingTimeInterval(20 * 60))
    }
}
