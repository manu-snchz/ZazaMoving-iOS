import XCTest
@testable import ZazaCore

final class ParsersTests: XCTestCase {

    // MARK: Texto de llegadas

    func testArrivalText() {
        XCTAssertEqual(ArrivalText.parse("7 minutos."), .inMinutes(7))
        XCTAssertEqual(ArrivalText.parse("1 minuto."), .inMinutes(1))
        XCTAssertEqual(ArrivalText.parse("En la parada."), .atStop)
        XCTAssertEqual(ArrivalText.parse("5"), .inMinutes(5))
        XCTAssertEqual(ArrivalText.parse("Sin estimacin."), .noEstimate("Sin estimacin."))
    }

    func testNormalizer() {
        XCTAssertEqual(TextNormalizer.normalize("Pza. La Ermita"), "pza la ermita")
        XCTAssertEqual(TextNormalizer.normalize("  Avenida de Aragón  "), "avenida de aragon")
    }

    // MARK: Títulos

    func testBusStopTitle() {
        let title = BusStopTitle.parse("(688) P. Reyes De Aragón N.º 24 Líneas: 58")
        XCTAssertEqual(title.number, "688")
        XCTAssertEqual(title.name, "P. Reyes De Aragón N.º 24")
        XCTAssertEqual(title.lines, ["58"])

        let many = BusStopTitle.parse("(544) Av. Juan Pablo Ii / Centro Comercial Líneas: N4, 53")
        XCTAssertEqual(many.lines, ["N4", "53"])
    }

    func testSplitBiziTitle() {
        let (number, name) = ZaragozaParser.splitBiziTitle("193- Pza. La Ermita")
        XCTAssertEqual(number, "193")
        XCTAssertEqual(name, "Pza. La Ermita")
        XCTAssertNil(ZaragozaParser.splitBiziTitle("Sin número").number)
    }

    func testPrettifyUpperCase() {
        XCTAssertEqual(ZaragozaParser.prettifyUpperCase("AVENIDA DE LA ACADEMIA"), "Avenida de la Academia")
        XCTAssertEqual(ZaragozaParser.prettifyUpperCase("L1 MAGO DE OZ"), "L1 Mago de Oz")
        XCTAssertEqual(ZaragozaParser.prettifyUpperCase("Ya en minúsculas"), "Ya en minúsculas")
        XCTAssertEqual(ZaragozaParser.cleanDestination("FUENTE JUNQUERA,"), "Fuente Junquera")
    }

    // MARK: Paradas

    func testBusStopsPage() throws {
        let body = """
        {"totalCount":3,"start":0,"result":[
          {"id":"tuzsa-688","title":"(688) P. Reyes De Aragón N.º 24 Líneas: 58","geometry":{"coordinates":[-0.88,41.65]}},
          {"id":"rural-330","title":"Barrio rural","geometry":{"coordinates":[-0.9,41.7]}},
          {"title":"sin id","geometry":{"coordinates":[-0.9,41.7]}}
        ]}
        """
        let page = try XCTUnwrap(ZaragozaParser.parseBusStops(body).value)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.rows, 3)
        XCTAssertEqual(page.items[0].number, "688")
        XCTAssertEqual(page.items[0].position.latitude, 41.65, accuracy: 1e-9)
        XCTAssertTrue(page.items[1].isRural)
        XCTAssertNil(page.nextStart())
    }

    func testPagination() {
        let page = Page<Int>(items: [1], start: 0, totalCount: 1_300, rows: 500)
        XCTAssertEqual(page.nextStart(), 500)
        XCTAssertNil(Page<Int>(items: [], start: 1_000, totalCount: 1_300, rows: 0).nextStart())
    }

    func testBiziStations() throws {
        let body = """
        {"totalCount":1,"start":0,"result":[
          {"id":"279","title":"193- Pza. La Ermita","estado":"IN_SERVICE","bicisDisponibles":4,"anclajesDisponibles":10,
           "geometry":{"coordinates":[-0.87,41.64]},"lastUpdated":"2026-11-28T19:06:09"}]}
        """
        let station = try XCTUnwrap(ZaragozaParser.parseBiziStations(body).value?.items.first)
        XCTAssertEqual(station.number, "193")
        XCTAssertEqual(station.name, "Pza. La Ermita")
        XCTAssertEqual(station.bizi?.bikesAvailable, 4)
        XCTAssertEqual(station.bizi?.totalDocks, 14)
        XCTAssertEqual(BiziAvailability.forBikes(station), .good)
    }

    func testBiziAvailabilityLevels() {
        func station(bikes: Int, docks: Int, inService: Bool = true) -> Stop {
            Stop(
                key: StopKey(mode: .bizi, apiId: "1"), name: "x", position: .zaragozaCentre,
                bizi: BiziStatus(bikesAvailable: bikes, docksAvailable: docks, inService: inService, lastUpdated: nil)
            )
        }
        XCTAssertEqual(BiziAvailability.forBikes(station(bikes: 0, docks: 5)), .none)
        XCTAssertEqual(BiziAvailability.forBikes(station(bikes: 2, docks: 5)), .low)
        XCTAssertEqual(BiziAvailability.forDocks(station(bikes: 2, docks: 5)), .good)
        XCTAssertEqual(BiziAvailability.forBikes(station(bikes: 9, docks: 5, inService: false)), .outOfService)
    }

    // MARK: Llegadas

    func testBusArrivalsFromCityApi() throws {
        let body = """
        {"id":"tuzsa-688","title":"x","destinos":[
          {"linea":"58","destino":"FUENTE JUNQUERA,","primero":"5 minutos.","segundo":"En la parada."},
          {"linea":"N4","destino":"CENTRO","primero":12,"segundo":null}]}
        """
        let result = try XCTUnwrap(ZaragozaParser.parseBusArrivals(apiId: "tuzsa-688", body: body).value)
        XCTAssertEqual(result.arrivals.count, 3)
        XCTAssertEqual(result.arrivals[0].destination, "Fuente Junquera")
        XCTAssertEqual(result.sorted().first?.estimate, .atStop)
        XCTAssertEqual(result.arrivals[2].estimate, .inMinutes(12))
    }

    func testUpstreamErrorIsDetected() {
        let body = #"{"status":400,"mensaje":"connect timed out"}"#
        let outcome = ZaragozaParser.parseBusArrivals(apiId: "tuzsa-1", body: body)
        XCTAssertEqual(outcome.error, .upstreamUnavailable("status=400 connect timed out"))
    }

    func testTramBoard() throws {
        let body = """
        {"totalCount":1,"start":0,"result":[
          {"id":"2502","title":"PLAZA DE ESPAÑA","geometry":{"coordinates":[-0.89,41.65]},
           "mensajes":[".QR","Obras en la parada"],
           "destinos":[{"linea":"L1","destino":"AVENIDA DE LA ACADEMIA","minutos":3},{"linea":"L1","destino":"MAGO DE OZ","minutos":0}],
           "lastUpdated":"2026-12-15T11:00:00"}]}
        """
        let board = try XCTUnwrap(ZaragozaParser.parseTramBoard(body).value)
        let stop = try XCTUnwrap(board.first)
        XCTAssertEqual(stop.messages, ["Obras en la parada"])
        XCTAssertEqual(stop.arrivals[0].estimate, .inMinutes(3))
        XCTAssertEqual(stop.arrivals[1].estimate, .atStop)
        XCTAssertNotNil(stop.updatedAt)
        XCTAssertEqual(TramDirection.ofPlatform("2502"), .avenidaAcademia)
        XCTAssertEqual(TramDirection.ofPlatform("101"), .magoDeOz)
    }

    func testAvanzaHtml() throws {
        let html = """
        <html><body>POSTE 688<table>
        <tr><td class="digital">58</td><td class="digital">FUENTE JUNQUERA,</td><td class="digital">7 minutos.</td><td class="digital"><img alt="Accesible"></td></tr>
        <tr><td class="digital">N4</td><td class="digital">CENTRO</td><td class="digital">En la parada.</td><td class="digital"></td></tr>
        </table></body></html>
        """
        let result = try XCTUnwrap(AvanzaParser.parse(apiId: "tuzsa-688", html: html).value)
        XCTAssertEqual(result.arrivals.count, 2)
        XCTAssertEqual(result.arrivals[0].estimate, .inMinutes(7))
        XCTAssertEqual(result.arrivals[0].accessible, true)
        XCTAssertEqual(result.arrivals[1].estimate, .atStop)
        XCTAssertEqual(result.arrivals[1].accessible, false)
        XCTAssertNotNil(AvanzaParser.parse(apiId: "x", html: "<html>nada</html>").error)
    }

    func testAvanzaDecodesBomAndLatin1() {
        let utf8 = Data([0xEF, 0xBB, 0xBF]) + Data("Tranvía".utf8)
        XCTAssertEqual(AvanzaParser.decode(utf8), "Tranvía")
        XCTAssertEqual(AvanzaParser.decode(Data([0x54, 0xE9])), "Té")
    }

    // MARK: GBFS y horario

    func testGbfsMergesInformationAndStatus() throws {
        let info = #"{"data":{"stations":[{"station_id":"279","name":"193- Pza. La Ermita","lat":41.64,"lon":-0.87}]}}"#
        let status = """
        {"data":{"stations":[{"station_id":"279","num_bikes_available":3,"num_docks_available":9,
        "status":"IN_SERVICE","is_installed":true,"is_renting":true,"is_returning":true,"last_reported":1765792000}]}}
        """
        let stops = try XCTUnwrap(BiziGbfs.parse(information: info, status: status).value)
        XCTAssertEqual(stops.count, 1)
        XCTAssertEqual(stops[0].key.apiId, "279")
        XCTAssertEqual(stops[0].bizi?.bikesAvailable, 3)
        XCTAssertEqual(stops[0].bizi?.inService, true)
        XCTAssertEqual(BiziGbfs.parse(information: "", status: status).error != nil, true)
    }

    func testTramScheduleParsingAndArrivals() throws {
        XCTAssertEqual(TramSchedule.stopId("101"), "es-Tranvía-de-Zaragoza_0101")
        let body = """
        {"stopTimes":[
          {"place":{"stopId":"es-Tranvía-de-Zaragoza_0101","departure":"2026-12-15T10:10:00Z"},
           "headsign":"MAGO DE OZ","routeLongName":"Tranvía L1 Valdespartera"},
          {"place":{"stopId":"es-Tranvía-de-Zaragoza_0102","departure":"2026-12-15T10:20:00Z"},"headsign":"X","cancelled":true}
        ]}
        """
        let byStop = try XCTUnwrap(TramSchedule.parse(body).value)
        XCTAssertEqual(byStop.keys.sorted(), ["101"])
        let now = ISO8601DateFormatter().date(from: "2026-12-15T10:05:00Z")!
        let arrivals = TramSchedule.arrivals(apiId: "101", departures: byStop["101"]!, now: now)
        XCTAssertEqual(arrivals.arrivals.first?.estimate, .inMinutes(5))
        XCTAssertEqual(arrivals.arrivals.first?.line, "L1")
        XCTAssertTrue(arrivals.source.isSchedule)
    }

    // MARK: Claves y frescura

    func testStopKeyRoundTrip() {
        let key = StopKey(mode: .bus, apiId: "tuzsa-688")
        XCTAssertEqual(key.encode(), "BUS:tuzsa-688")
        XCTAssertEqual(StopKey.decode("BUS:tuzsa-688"), key)
        XCTAssertNil(StopKey.decode("NOPE:1"))
        XCTAssertNil(StopKey.decode("BUS:"))
    }

    func testFreshestArrivalsDiscardsOlderResponses() {
        let key = StopKey(mode: .tram, apiId: "101")
        let t1 = Date(timeIntervalSince1970: 1_000), t0 = Date(timeIntervalSince1970: 900)
        let newer = StopArrivals(key: key, arrivals: [], source: .cityApi, updatedAt: t1)
        let older = StopArrivals(key: key, arrivals: [], source: .cityApi, updatedAt: t0)
        let tracker = FreshestArrivals()
        XCTAssertFalse(tracker.isStale(newer))
        XCTAssertTrue(tracker.isStale(older))
        XCTAssertEqual(tracker.newest(for: key)?.updatedAt, t1)
    }

    func testFreshnessIntervals() {
        let now = Date()
        XCTAssertTrue(Freshness.isStale(mode: .bizi, lastRefresh: now.addingTimeInterval(-61), now: now))
        XCTAssertFalse(Freshness.isStale(mode: .bizi, lastRefresh: now.addingTimeInterval(-30), now: now))
        XCTAssertFalse(Freshness.isStale(mode: .bus, lastRefresh: now.addingTimeInterval(-3_600), now: now))
        XCTAssertTrue(Freshness.isStale(mode: .bus, lastRefresh: nil, now: now))
    }
}
