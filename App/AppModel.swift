import Foundation
import Observation
import SwiftUI
import ZazaCore

/// Qué busca el usuario en una estación Bizi: coger una bici o dejarla. Cambia el color en el mapa.
enum BiziFocus: String, CaseIterable {
    case bikes, docks
}

/// Petición de mover la cámara del mapa; el `id` evita repetirla en cada actualización de SwiftUI.
struct FocusRequest: Equatable {
    let id = UUID()
    let coordinate: Coordinates
    let zoom: Double
    /// Si se da, encuadra todos estos puntos (una ruta) en vez de centrar.
    var bounds: [Coordinates]?

    init(coordinate: Coordinates, zoom: Double) {
        self.coordinate = coordinate
        self.zoom = zoom
    }

    init(fitting points: [Coordinates]) {
        coordinate = points.first ?? .zaragozaCentre
        zoom = 15
        bounds = points
    }
}

/// Un punto suelto del mapa: un resultado de búsqueda, un punto pulsado o una ubicación guardada.
struct MapPoint: Identifiable, Hashable {
    var id: String
    var name: String
    var detail: String
    var position: Coordinates
    var osmRef: String?
    var category: String?
    /// Si es una ubicación guardada, su id.
    var savedId: String?
    /// Todavía se está buscando su nombre (punto pulsado en el mapa).
    var resolving = false

    init(result: PlaceResult) {
        id = result.id
        name = result.name
        detail = result.detail
        position = result.position
        osmRef = result.osmRef
        category = result.category
    }

    init(saved: SavedPlace) {
        id = "saved:" + saved.id
        name = saved.name
        detail = saved.address
        position = saved.position
        savedId = saved.id
    }

    /// Una parada como destino u origen de una ruta.
    init(stop: Stop) {
        id = "stop:" + stop.key.encode()
        name = stop.name
        detail = ""
        position = stop.position
    }

    init(dropped position: Coordinates) {
        id = "pin:\(position.latitude),\(position.longitude)"
        name = String(localized: "place.dropped")
        detail = String(format: "%.5f, %.5f", position.latitude, position.longitude)
        self.position = position
        resolving = true
    }
}

/// La hoja que hay abierta sobre las pestañas.
enum ActiveSheet: Identifiable, Equatable {
    case stop(StopKey)
    case point(MapPoint)
    case search

    var id: String {
        switch self {
        case .stop(let key): return "stop:" + key.encode()
        case .point(let point): return "point:" + point.id
        case .search: return "search"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let storage = SharedStorage()
    let remote = ZaragozaRemoteSource()
    let stopRepository: StopRepository
    let arrivalsRepository: ArrivalsRepository
    let journeyService: JourneyService
    let geocode = GeocodeService()
    let alertsService: AlertsService
    let location = LocationProvider()
    let liveActivities = LiveActivityController()
    let planner = JourneyPlanner()
    let navigation = NavigationController()

    private(set) var stops: [Stop] = []
    private(set) var stopsVersion = 0
    private(set) var searchIndex = StopSearchIndex(stops: [])
    private var byKey: [StopKey: Stop] = [:]

    var visibleModes: Set<TransportMode> = Set(TransportMode.allCases)
    var biziFocus: BiziFocus = .bikes
    private(set) var favourites: [StopKey] = []
    private(set) var favouritesNearbyFirst: Bool

    var sheet: ActiveSheet?
    /// "Cómo llegar" abierto: el mapa enseña origen, destino y las rutas en su propio panel.
    var journeyOpen = false
    var focus: FocusRequest?
    var selectedTab: AppTab = .map

    private(set) var tramBoard: ArrivalsRepository.TramBoard?
    private(set) var tramBoardFailing = false
    private(set) var isRefreshing = false
    private(set) var lastError: DataError?
    private(set) var failedModes: Set<TransportMode> = []

    // Ubicaciones guardadas
    private(set) var places: PlaceBook
    private(set) var placesVersion = 0
    private static let placesFile = "places.json"

    // Recorrido de una línea de bus dibujado en el mapa
    private(set) var lineRoute: LineRoute?

    // Avisos
    private(set) var alerts = AlertsSnapshot()
    private(set) var alertFailures: [AlertSource: DataError] = [:]
    private(set) var alertsLoading = false
    private(set) var seenAlertIds = AppSettings.seenAlertIds

    init() {
        AppSettings.register()
        let storage = self.storage
        let remote = self.remote
        stopRepository = StopRepository(remote: remote, storage: storage)
        let arrivals = ArrivalsRepository(
            remote: remote,
            tramStopIds: { storage.loadStops(.tram).map { $0.key.apiId } }
        )
        arrivalsRepository = arrivals
        journeyService = JourneyService(
            arrivals: arrivals,
            loadNetwork: { Bundle.main.url(forResource: "network", withExtension: "json", subdirectory: "bus").flatMap { try? Data(contentsOf: $0) } },
            loadStreets: { Bundle.main.url(forResource: "graph", withExtension: "bin", subdirectory: "streets").flatMap { try? Data(contentsOf: $0) } }
        )
        alertsService = AlertsService(storage: storage)
        favouritesNearbyFirst = storage.favouritesNearbyFirst
        favourites = storage.favourites
        places = storage.loadJSON(PlaceBook.self, name: Self.placesFile) ?? PlaceBook()
        setStops(storage.allCachedStops())
        planner.model = self
        navigation.model = self
        navigation.restore()
    }

    // MARK: Paradas

    var selectedKey: StopKey? {
        if case .stop(let key) = sheet { return key }
        return nil
    }

    var selectedStop: Stop? { selectedKey.flatMap { byKey[$0] } }

    func stop(for key: StopKey) -> Stop? { byKey[key] }

    private func setStops(_ newStops: [Stop]) {
        stops = newStops
        byKey = Dictionary(newStops.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        searchIndex = StopSearchIndex(stops: newStops)
        stopsVersion += 1
    }

    /// Carga los listados caducados (todo la primera vez) y deja la caché en pantalla aunque falle la red.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let report = await stopRepository.refresh(modes: Set(TransportMode.allCases), force: force)
        failedModes = Set(report.failed.keys)
        lastError = report.failed.values.first
        if !report.attempted.isEmpty { setStops(await stopRepository.cachedStops()) }
        await refreshTram()
    }

    /// Lo que cambia cada minuto: disponibilidad Bizi y tiempos del tranvía.
    func refreshLive() async {
        let report = await stopRepository.refresh(modes: [.bizi], force: false)
        if report.attempted.contains(.bizi) {
            if let error = report.failed[.bizi] {
                failedModes.insert(.bizi)
                lastError = error
            } else {
                failedModes.remove(.bizi)
                if failedModes.isEmpty { lastError = nil }
            }
            setStops(await stopRepository.cachedStops())
        }
        await refreshTram()
    }

    /// Fuerza la lectura de Bizi (navegando, antes de decidir si cambiar de estación).
    func refreshBizi() async {
        let report = await stopRepository.refresh(modes: [.bizi], force: true)
        if report.attempted.contains(.bizi) && report.failed[.bizi] == nil {
            setStops(await stopRepository.cachedStops())
        }
    }

    private func refreshTram() async {
        tramBoard = await arrivalsRepository.refreshTramBoard()
        tramBoardFailing = await arrivalsRepository.tramBoardFailing
    }

    /// Bucle de actualización mientras la app está activa.
    func runLiveUpdates() async {
        await refresh()
        await refreshAlerts()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Freshness.liveInterval))
            if Task.isCancelled { break }
            await refreshLive()
            await refreshAlerts()
        }
    }

    // MARK: Favoritos

    func isFavourite(_ key: StopKey) -> Bool { favourites.contains(key) }

    func toggleFavourite(_ key: StopKey) {
        storage.toggleFavourite(key)
        favourites = storage.favourites
        // Siri ofrece los favoritos en "Próximos en…".
        ZazaShortcuts.updateAppShortcutParameters()
    }

    func setFavouritesNearbyFirst(_ value: Bool) {
        favouritesNearbyFirst = value
        storage.favouritesNearbyFirst = value
    }

    /// `offsets` y `destination` son posiciones de la lista que se ve (`favouriteStops`).
    func moveFavourites(from offsets: IndexSet, to destination: Int) {
        var shown = favouriteStops.map(\.key)
        shown.move(fromOffsets: offsets, toOffset: destination)
        let hidden = favourites.filter { !shown.contains($0) }
        favourites = shown + hidden
        storage.favourites = favourites
    }

    func removeFavourites(at offsets: IndexSet) {
        let keys = Set(offsets.map { favouriteStops[$0].key })
        favourites.removeAll { keys.contains($0) }
        storage.favourites = favourites
    }

    /// Favoritos que siguen existiendo, en el orden elegido.
    var favouriteStops: [Stop] {
        let list = favourites.compactMap { byKey[$0] }
        guard favouritesNearbyFirst, let here = location.coordinate else { return list }
        return list.sorted { $0.position.distance(to: here) < $1.position.distance(to: here) }
    }

    // MARK: Selección y cámara

    func select(_ stop: Stop, centreMap: Bool = true) {
        sheet = .stop(stop.key)
        if centreMap { focus = FocusRequest(coordinate: stop.position, zoom: 16.5) }
    }

    func openStop(_ key: StopKey?) {
        if let key { sheet = .stop(key) } else if case .stop = sheet { sheet = nil }
    }

    /// Enseña un punto en el mapa con su ficha (resultado de búsqueda, ubicación guardada…).
    func show(_ point: MapPoint, zoom: Double = 16.5) {
        selectedTab = .map
        sheet = .point(point)
        focus = FocusRequest(coordinate: point.position, zoom: zoom)
    }

    /// Mantener pulsado el mapa: un punto suelto, y su nombre en cuanto se sepa.
    func dropPin(at position: Coordinates) {
        let point = MapPoint(dropped: position)
        sheet = .point(point)
        Task {
            let result = await geocode.name(of: position)
            guard case .point(let current) = sheet, current.id == point.id else { return }
            var named = current
            named.resolving = false
            if let result {
                named.name = result.name
                named.detail = result.detail
                named.osmRef = result.osmRef
                named.category = result.category
            }
            sheet = .point(named)
        }
    }

    /// El punto suelto que se ve en el mapa (para dibujar la chincheta).
    var droppedPoint: MapPoint? {
        if case .point(let point) = sheet, point.savedId == nil { return point }
        return nil
    }

    func closeSheet() { sheet = nil }

    func distance(to stop: Stop) -> Double? {
        location.coordinate.map { $0.distance(to: stop.position) }
    }

    // MARK: Líneas de bus

    func showLine(_ line: String) {
        Task {
            guard let route = await journeyService.lineRoute(line) else { return }
            lineRoute = route
            let points = route.shapes.flatMap { $0 }
            if !points.isEmpty {
                selectedTab = .map
                focus = FocusRequest(fitting: points)
            }
        }
    }

    func hideLine() { lineRoute = nil }

    /// Postes de la línea que se enseña, para listarlos.
    func lineStops(_ route: LineRoute) -> [Stop] {
        route.stops.compactMap { number in
            byKey[StopKey(mode: .bus, apiId: "tuzsa-\(number)")]
        }
    }

    // MARK: Ubicaciones guardadas

    private func savePlaces(_ book: PlaceBook) {
        places = book
        placesVersion += 1
        storage.saveJSON(book, name: Self.placesFile)
    }

    func editPlaces(_ change: (inout PlaceBook) -> Void) {
        var book = places
        change(&book)
        savePlaces(book)
    }

    func savedPlace(id: String) -> SavedPlace? { places.places.first { $0.id == id } }

    /// La ubicación guardada en ese sitio con ese nombre, si la hay.
    func savedPlace(matching point: MapPoint) -> SavedPlace? {
        if let id = point.savedId { return savedPlace(id: id) }
        return places.places.first { $0.position.distance(to: point.position) < 15 && $0.name == point.name }
    }

    func importPlaces(_ plan: ImportPlan) -> (ids: Set<String>, folders: [String]) {
        editPlaces { book in
            for folder in plan.newFolders { book.addFolder(folder) }
            for place in plan.places { book.upsert(place) }
        }
        return (Set(plan.places.map(\.id)), plan.newFolders)
    }

    // MARK: Avisos

    func refreshAlerts(force: Bool = false) async {
        guard !alertsLoading else { return }
        alertsLoading = true
        defer { alertsLoading = false }
        if alerts.alerts.isEmpty { alerts = await alertsService.current() }
        let knownLines = Set(stops.filter { $0.mode == .bus }.flatMap(\.lines))
        let (snapshot, failures) = await alertsService.refresh(force: force, knownLines: knownLines)
        alerts = snapshot
        alertFailures = failures
    }

    var activeAlerts: [ServiceAlert] { Alerts.active(alerts, now: Date()) }

    func alerts(for stop: Stop) -> [ServiceAlert] { Alerts.forStop(stop, active: activeAlerts, now: Date()) }

    /// Líneas de las paradas favoritas: sus avisos van primero.
    var favouriteLines: Set<String> {
        Set(favouriteStops.flatMap { $0.mode == .tram ? ["L1"] : $0.lines })
    }

    var unseenAlertCount: Int {
        Alerts.worthNotifying(activeAlerts, now: Date()).filter { !seenAlertIds.contains($0.id) }.count
    }

    func markAlertsSeen() {
        seenAlertIds.formUnion(activeAlerts.map(\.id))
        // Sólo se guardan los que siguen vigentes, para no crecer sin fin.
        seenAlertIds.formIntersection(Set(activeAlerts.map(\.id)))
        AppSettings.seenAlertIds = seenAlertIds
    }

    // MARK: Rutas

    /// Abre "Cómo llegar" con destino `point` (y origen, la ubicación).
    func directions(to point: MapPoint) {
        planner.destination = .point(point)
        if planner.origin == nil { planner.origin = .myLocation }
        openJourney()
        planner.planIfReady()
    }

    func openJourney() {
        if planner.origin == nil { planner.origin = .myLocation }
        sheet = nil
        lineRoute = nil
        selectedTab = .map
        journeyOpen = true
        planner.warmUp()
        if planner.journeys.isEmpty && !planner.loading { planner.planIfReady() }
    }

    func closeJourney() {
        journeyOpen = false
        planner.cancel()
        planner.closeDetail()
        planner.selected = nil
    }

    func directions(to stop: Stop) {
        directions(to: MapPoint(stop: stop))
    }
}

enum AppTab: Hashable {
    case map, nearby, favourites, alerts, settings
}
