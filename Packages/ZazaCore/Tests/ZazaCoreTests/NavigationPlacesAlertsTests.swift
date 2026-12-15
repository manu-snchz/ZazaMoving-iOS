import XCTest
@testable import ZazaCore

final class NavigationTests: XCTestCase {
    // Una calle recta hacia el este: ~84 m por cada 0.001º de longitud a esta latitud.
    private func p(_ east: Int) -> Coordinates { Coordinates(latitude: 41.65, longitude: -0.90 + Double(east) * 0.001) }
    private func place(_ name: String, _ east: Int, bizi: String? = nil) -> LegPlace { LegPlace(name: name, position: p(east), biziNumber: bizi) }
    private func t(_ ms: Int) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    private func leg(_ mode: LegMode, _ from: Int, _ to: Int, _ start: Int, stops: [LegPlace] = [], toName: String? = nil, bizi: String? = nil) -> Leg {
        Leg(
            mode: mode, from: place("x\(from)", from), to: place(toName ?? "x\(to)", to, bizi: bizi),
            start: t(start), end: t(start + 600_000), line: mode == .bus ? "35" : nil, intermediateStops: stops.count,
            shape: (from...to).map(p), stops: stops
        )
    }

    // Andar 0→2, bus 2→10 (paradas en 4, 6, 8), andar 10→11.
    private var busTrip: Journey {
        Journey(legs: [
            leg(.walk, 0, 2, 0),
            leg(.bus, 2, 10, 600_000, stops: [place("P4", 4), place("P6", 6), place("P8", 8)], toName: "Bajada"),
            leg(.walk, 10, 11, 1_200_000),
        ])
    }

    func testFollowsBusTripStopByStop() {
        var progress = NavigationTracker.progress(busTrip, position: p(1), now: t(0), previous: nil)
        XCTAssertEqual(progress.legIndex, 0)
        XCTAssertEqual(progress.phase, .walking)

        progress = NavigationTracker.progress(busTrip, position: p(2), now: t(0), previous: progress)
        XCTAssertEqual(progress.legIndex, 1)
        XCTAssertEqual(progress.phase, .waiting)
        XCTAssertEqual(progress.stopsLeft, 4)

        progress = NavigationTracker.progress(busTrip, position: p(5), now: t(0), previous: progress)
        XCTAssertEqual(progress.phase, .riding)
        XCTAssertEqual(progress.upcomingStops.map(\.name), ["P6", "P8", "Bajada"])

        progress = NavigationTracker.progress(busTrip, position: p(10), now: t(0), previous: progress)
        XCTAssertEqual(progress.legIndex, 2)
        XCTAssertEqual(progress.phase, .walking)

        progress = NavigationTracker.progress(busTrip, position: p(11), now: t(0), previous: progress)
        XCTAssertEqual(progress.phase, .arrived)
    }

    func testNeverGoesBack() {
        var progress = NavigationTracker.progress(busTrip, position: p(2), now: t(0), previous: nil)
        progress = NavigationTracker.progress(busTrip, position: p(6), now: t(0), previous: progress)
        XCTAssertEqual(progress.legIndex, 1)
        progress = NavigationTracker.progress(busTrip, position: p(1), now: t(0), previous: progress)
        XCTAssertEqual(progress.legIndex, 1)
    }

    func testSingleJumpNeedsConfirmation() {
        let start = NavigationTracker.progress(busTrip, position: p(0), now: t(0), previous: nil)
        let jump = Coordinates(latitude: 41.65, longitude: -0.90 + 0.0055)
        let once = NavigationTracker.progress(busTrip, position: jump, now: t(0), previous: start)
        XCTAssertEqual(once.legIndex, 0)
        XCTAssertEqual(once.pendingLeg, 1)
        let twice = NavigationTracker.progress(busTrip, position: jump, now: t(0), previous: once)
        XCTAssertEqual(twice.legIndex, 1)
        XCTAssertEqual(twice.phase, .riding)
    }

    func testWithoutPositionUsesClockWithGrace() {
        let riding = NavigationTracker.progress(busTrip, position: p(5), now: t(700_000),
                                                previous: NavigationTracker.progress(busTrip, position: p(2), now: t(0), previous: nil))
        let late = NavigationTracker.progress(busTrip, position: nil, now: t(1_320_000), previous: riding)
        XCTAssertEqual(late.legIndex, 1)
        XCTAssertEqual(late.phase, .riding)
        let fresh = NavigationTracker.progress(busTrip, position: nil, now: t(700_000), previous: nil)
        XCTAssertEqual(fresh.legIndex, 1)
        XCTAssertEqual(fresh.phase, .riding)
    }

    func testOnboardConfirmation() {
        let progress = NavigationTracker.progress(busTrip, position: p(2), now: t(0), previous: nil)
        XCTAssertEqual(Boarding.target(busTrip, progress: progress, onboard: nil), 1)
        let onboard = Onboard(legIndex: 1, mode: .bus, since: t(0))
        let riding = NavigationTracker.progress(busTrip, position: p(2), now: t(0), previous: progress, onboard: onboard)
        XCTAssertEqual(riding.phase, .riding)
        XCTAssertNil(Boarding.target(busTrip, progress: riding, onboard: onboard))
    }

    private func station(_ id: String, _ east: Int, docks: Int, bikes: Int = 5) -> BiziStation {
        BiziStation(key: StopKey(mode: .bizi, apiId: id), number: id, name: "E\(id)", position: p(east), bikesAvailable: bikes, docksAvailable: docks, inService: true)
    }

    private var bikeTrip: Journey {
        Journey(legs: [leg(.bizi, 0, 10, 0, toName: "Llegada", bizi: "10"), leg(.walk, 10, 12, 600_000, toName: "Destino")])
    }

    func testCyclingPhase() {
        XCTAssertEqual(NavigationTracker.progress(bikeTrip, position: p(0), now: t(0), previous: nil).phase, .unlocking)
        XCTAssertEqual(NavigationTracker.progress(bikeTrip, position: p(3), now: t(0), previous: nil).phase, .cycling)
    }

    func testBiziRedirectWhenFull() throws {
        let full = station("10", 10, docks: 0)
        XCTAssertTrue(BiziRedirect.needsAlternative(full))
        let alt = try XCTUnwrap(BiziRedirect.alternative(
            [full, station("11", 11, docks: 6), station("30", 30, docks: 20)],
            rider: p(8), destination: BiziRedirect.finalDestination(bikeTrip, bikeLeg: 0), exclude: ["10"]
        ))
        XCTAssertEqual(alt.key.apiId, "11")
        let changed = BiziRedirect.redirect(bikeTrip, bikeLeg: 0, station: alt, rider: p(8))
        XCTAssertEqual(changed.legs[0].to.biziNumber, "11")
        XCTAssertEqual(changed.legs[1].from.position, p(11))
        XCTAssertEqual(changed.legs[1].to.name, "Destino")
    }

    func testBiziPickupWhenEmpty() throws {
        let trip = Journey(legs: [leg(.walk, 0, 5, 0), leg(.bizi, 5, 15, 600_000, bizi: "15")])
        let empty = station("5", 5, docks: 10, bikes: 0)
        XCTAssertTrue(BiziPickup.needsAlternative(empty))
        let alt = try XCTUnwrap(BiziPickup.alternative([empty, station("6", 6, docks: 3, bikes: 8)], walker: p(3), planned: p(5), dropOff: p(15), exclude: ["5"]))
        let changed = BiziPickup.redirect(trip, walkLeg: 0, station: alt, walker: p(3))
        XCTAssertEqual(changed.legs[0].to.biziNumber, "6")
        XCTAssertEqual(changed.legs[1].from.position, p(6))
    }

    func testBiziFare() {
        XCTAssertEqual(BiziFare.band(elapsed: 30 * 60), 0)
        XCTAssertEqual(BiziFare.band(elapsed: 30 * 60 + 1), 1)
        XCTAssertEqual(BiziFare.costCents(.yearOrMonth, elapsed: 45 * 60), 50)
        XCTAssertEqual(BiziFare.costCents(.single, elapsed: 70 * 60), 700)
        XCTAssertEqual(BiziFare.format(50), "0,50 €")
        XCTAssertEqual(BiziFare.format(500), "5 €")
        let warning = BiziFare.due(.yearOrMonth, elapsed: 26 * 60, lastGivenMinutes: -1)
        XCTAssertEqual(warning?.atMinutes, 25)
        XCTAssertEqual(warning?.soon, true)
        XCTAssertEqual(warning?.endsFree, true)
        XCTAssertNil(BiziFare.due(.yearOrMonth, elapsed: 26 * 60, lastGivenMinutes: 25))
    }

    func testDeparturesForLine() {
        let arrivals = [
            Arrival(line: "35", destination: "Parque Goya", estimate: .inMinutes(4)),
            Arrival(line: "35", destination: "Seminario", estimate: .inMinutes(2)),
            Arrival(line: "35", destination: "Parque Goya", estimate: .atStop),
            Arrival(line: "33", destination: "Parque Goya", estimate: .inMinutes(1)),
        ]
        XCTAssertEqual(Departures.forLine(arrivals, line: "35", headsign: "Parque Goya"), [0, 4])
        XCTAssertEqual(Departures.normalizeLine("L1"), "1")
        XCTAssertEqual(Departures.normalizeLine("Ci1"), "CI1")
    }
}

final class PlacesTests: XCTestCase {
    private let gpx = """
    <?xml version="1.0"?>
    <gpx version="1.1" creator="CoMaps" xmlns="http://www.topografix.com/GPX/1/1" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
    <metadata>
      <name><![CDATA[Zaragoza & alrededores]]></name>
    </metadata>
    <wpt lat="41.6563" lon="-0.8780">
      <name><![CDATA[Plaza del Pilar]]></name>
      <extensions><xsi:gpx><color>#FF00FF00</color></xsi:gpx></extensions>
    </wpt>
    <wpt lat="41.6421" lon="-0.9006"><name>Facultad &amp; Ciencias</name></wpt>
    <trk><name>Una ruta</name><trkseg><trkpt lat="41.65" lon="-0.88"/></trkseg></trk>
    </gpx>
    """

    private func kml(_ list: String, _ placemarks: String...) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2">
        <Document>
          <name>\(list)</name>
          \(placemarks.joined(separator: "\n"))
        </Document>
        </kml>
        """
    }

    private func placemark(_ name: String, _ lon: Double, _ lat: Double, icon: String? = nil, scale: Int? = nil) -> String {
        """
        <Placemark>
          <name>\(name)</name>
          <Point><coordinates>\(lon),\(lat)</coordinates></Point>
          <ExtendedData xmlns:mwm="https://comaps.app">
            <mwm:name><mwm:lang code="default">\(name)</mwm:lang></mwm:name>
            \(scale.map { "<mwm:scale>\($0)</mwm:scale>" } ?? "")
            \(icon.map { "<mwm:icon>\($0)</mwm:icon>" } ?? "")
          </ExtendedData>
        </Placemark>
        """
    }

    func testGpx() throws {
        let places = try XCTUnwrap(PlaceFiles.read(Data(gpx.utf8), fileName: "lista.gpx"))
        XCTAssertEqual(places.map(\.name), ["Plaza del Pilar", "Facultad & Ciencias"])
        XCTAssertEqual(Set(places.map(\.folder)), ["Zaragoza & alrededores"])
        XCTAssertEqual(places[0].position, Coordinates(latitude: 41.6563, longitude: -0.8780))
    }

    func testKmlWithIconsAndTracks() throws {
        let track = "<Placemark><name>Paseo</name><LineString><coordinates>-0.88,41.65 -0.87,41.66</coordinates></LineString></Placemark>"
        let text = kml("Bares", placemark("El Tubo", -0.8790, 41.6530, icon: "Bar", scale: 17), placemark("Sin icono", -0.88, 41.65), track)
        let places = try XCTUnwrap(PlaceFiles.read(Data(text.utf8), fileName: "x.kml"))
        XCTAssertEqual(places.count, 2)
        XCTAssertEqual(places[0], ImportedPlace(name: "El Tubo", position: Coordinates(latitude: 41.6530, longitude: -0.8790), folder: "Bares", icon: "local_bar", zoom: 17))
        XCTAssertEqual(places[1].icon, SavedPlace.defaultIcon)
    }

    func testNotAPlacesFile() {
        XCTAssertNil(PlaceFiles.read(Data("hola".utf8)))
        XCTAssertNil(PlaceFiles.read(Data("<html><body/></html>".utf8)))
    }

    func testExportRoundTripThroughKmz() throws {
        var book = PlaceBook()
        book.upsert(SavedPlace(name: "Casa", position: Coordinates(latitude: 41.65, longitude: -0.88), icon: "home"))
        book.upsert(SavedPlace(name: "Bar <&>", position: Coordinates(latitude: 41.653, longitude: -0.879), icon: "local_bar", folder: "Bares"))
        let kmz = PlaceExport.kmz(book)
        let entries = try XCTUnwrap(ZipArchive.read(kmz, maxTotal: 1_000_000))
        XCTAssertEqual(entries.map(\.name), ["ZazaMoving.kml", "Bares.kml"])
        let back = try XCTUnwrap(PlaceFiles.read(kmz, fileName: "copia.kmz"))
        XCTAssertEqual(back.map(\.name), ["Casa", "Bar <&>"])
        XCTAssertEqual(back.map(\.folder), ["", "Bares"])
        XCTAssertEqual(back.map(\.icon), ["home", "local_bar"])
    }

    func testImportPlan() {
        var book = PlaceBook()
        book.upsert(SavedPlace(name: "Casa", position: Coordinates(latitude: 41.65, longitude: -0.88)))
        let imported = [
            ImportedPlace(name: "casa", position: Coordinates(latitude: 41.65001, longitude: -0.88)),
            ImportedPlace(name: "Madrid", position: Coordinates(latitude: 40.4, longitude: -3.7)),
            ImportedPlace(name: "", position: Coordinates(latitude: 41.64, longitude: -0.89), folder: "Nueva"),
        ]
        let plan = PlaceImport.plan(imported, existing: book, unnamed: "Ubicación")
        XCTAssertEqual(plan.duplicates, 1)
        XCTAssertEqual(plan.outside, 1)
        XCTAssertEqual(plan.places.map(\.name), ["Ubicación"])
        XCTAssertEqual(plan.newFolders, ["Nueva"])
    }

    func testBookEdits() {
        var book = PlaceBook()
        book.upsert(SavedPlace(id: "a", name: "A", position: Coordinates(latitude: 41.6, longitude: -0.9), folder: "F"))
        book.upsert(SavedPlace(id: "b", name: "B", position: Coordinates(latitude: 41.6, longitude: -0.9), folder: "F"))
        book.upsert(SavedPlace(id: "c", name: "C", position: Coordinates(latitude: 41.6, longitude: -0.9)))
        XCTAssertEqual(book.byFolder().map(\.folder), ["", "F"])
        book.move(inFolder: "F", from: IndexSet(integer: 1), to: 0)
        XCTAssertEqual(book.places.filter { $0.folder == "F" }.map(\.id), ["b", "a"])
        book.renameFolder("F", to: "G")
        XCTAssertEqual(book.folderNames, ["G"])
        book.deleteFolder("G", withPlaces: false)
        XCTAssertTrue(book.places.allSatisfy { $0.folder.isEmpty })
        XCTAssertEqual(book.search("b").map(\.id), ["b"])
    }
}

final class AlertsAndGeocodeTests: XCTestCase {
    func testAvanzaRss() throws {
        let alerts = try XCTUnwrap(AvanzaAlertsParser.parse(try TestFiles.fixtureText("avanza_alteraciones.xml")).value)
        XCTAssertFalse(alerts.isEmpty)
        XCTAssertTrue(alerts.allSatisfy { $0.source == .bus && $0.id.hasPrefix("bus:") && !$0.title.isEmpty })
        XCTAssertTrue(alerts.contains { !$0.lines.isEmpty })
        XCTAssertNotNil(alerts.first?.publishedAt)
        XCTAssertFalse(alerts.contains { $0.body.contains("apareció primero") })
    }

    func testTramPanels() throws {
        let alerts = try XCTUnwrap(TramAlertsParser.parse(try TestFiles.fixtureText("tranvia_paradas_aviso.json")).value)
        XCTAssertFalse(alerts.isEmpty)
        XCTAssertTrue(alerts.allSatisfy { !$0.title.hasPrefix(".") && $0.lines == ["L1"] })
        XCTAssertFalse(alerts[0].stops.isEmpty)
        XCTAssertEqual(alerts.map(\.id), TramAlertsParser.parse(try TestFiles.fixtureText("tranvia_paradas_aviso.json")).value?.map(\.id))
    }

    func testAlertLines() {
        XCTAssertEqual(AlertText.lines("Líneas 32, 35, 36 y 39 desviadas"), ["32", "35", "36", "39"])
        XCTAssertEqual(AlertText.lines("Posible línea afectada: Ci1 y n4"), ["Ci1", "N4"])
        XCTAssertEqual(AlertText.lines("Líneas 32 y 99", knownLines: ["32"]), ["32"])
        XCTAssertEqual(AlertText.fromHtml("<p>Hola&nbsp;&aacute;</p><ul><li>uno</li></ul>"), "Hola á\n• uno")
    }

    func testAlertsForStop() {
        let now = Date()
        let old = ServiceAlert(id: "1", source: .bus, title: "x", body: "", lines: ["35"], publishedAt: now.addingTimeInterval(-20 * 86_400))
        let recent = ServiceAlert(id: "2", source: .bus, title: "y", body: "", lines: ["35"], publishedAt: now.addingTimeInterval(-86_400))
        let snapshot = AlertsSnapshot().replacing(.bus, with: [old, recent], at: now)
        let active = Alerts.active(snapshot, now: now)
        XCTAssertEqual(active.map(\.id), ["2", "1"])
        let stop = Stop(key: StopKey(mode: .bus, apiId: "tuzsa-1"), name: "P", position: Coordinates(latitude: 0, longitude: 0), lines: ["35"])
        XCTAssertEqual(Alerts.forStop(stop, active: active, now: now).map(\.id), ["2"])
    }

    func testPhoton() throws {
        let results = try XCTUnwrap(Photon.parse(try TestFiles.fixtureText("photon.json")).value)
        let first = try XCTUnwrap(results.first)
        XCTAssertEqual(first.name, "Mercadona")
        XCTAssertTrue(first.detail.contains("Delicias"), first.detail)
    }

    func testNominatim() throws {
        let search = try XCTUnwrap(Pois.parseSearch(try TestFiles.fixtureText("nominatim_search.json")).value)
        XCTAssertFalse(search.isEmpty)
        let details = try XCTUnwrap(Pois.parseDetails(try TestFiles.fixtureText("nominatim_lookup.json")).value)
        XCTAssertFalse(details.isEmpty)
        XCTAssertEqual(Pois.readableHours("Mo-Fr 09:00-14:00; Sa off"), "L-V 09:00-14:00 · S cerrado")
        XCTAssertEqual(Pois.detailsURL("way/12")?.contains("osm_ids=W12"), true)
    }
}
