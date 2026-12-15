// Port a Swift de es.zazamoving.data.network.JourneyRemoteSource y AlertsRepository
// (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Rutas: Transitous (tranvía, Bizi y a pie) y el bus urbano calculado en el móvil, más las calles
/// del móvil para llevar la Bizi por carril bici y dar trazado a los tramos a pie.
public actor JourneyService {
    /// Lo que se lleva encontrado de una búsqueda. `finished`: ya han contestado todas las fuentes.
    public struct PlanUpdate: Sendable {
        public let journeys: [Journey]
        public let finished: Bool
        public let error: DataError?
    }

    private let client: HttpClient
    private let arrivals: ArrivalsRepository
    private let loadNetwork: @Sendable () -> Data?
    private let loadStreets: @Sendable () -> Data?
    private var planner: BusPlanner?
    private var network: BusNetwork?
    private var graph: StreetGraph?
    private var graphFailed = false
    private var liveCache: [String: (Date, [Arrival])] = [:]

    private static let liveWindow: TimeInterval = 15 * 60
    private static let liveCacheAge: TimeInterval = 60
    private static let liveTimeout: TimeInterval = 6

    public init(
        client: HttpClient = HttpClient(), arrivals: ArrivalsRepository,
        loadNetwork: @escaping @Sendable () -> Data?, loadStreets: @escaping @Sendable () -> Data?
    ) {
        self.client = client
        self.arrivals = arrivals
        self.loadNetwork = loadNetwork
        self.loadStreets = loadStreets
    }

    // MARK: Datos del móvil

    public func busNetwork() -> BusNetwork? {
        if let network { return network }
        guard let data = loadNetwork(), let parsed = BusNetwork.parse(data).value else { return nil }
        network = parsed
        return parsed
    }

    public func streets() -> StreetGraph? {
        if let graph { return graph }
        guard !graphFailed else { return nil }
        guard let data = loadStreets(), let parsed = try? StreetGraph.read(data) else {
            graphFailed = true
            return nil
        }
        graph = parsed
        return parsed
    }

    public func lineRoute(_ line: String) -> LineRoute? {
        busNetwork().flatMap { LineRoute.fromNetwork($0, line: line) }
    }

    /// Al abrir la pantalla de rutas: carga la red y abre las conexiones.
    public func warmUp() async {
        if planner == nil, let network = busNetwork() { planner = BusPlanner(network: network) }
        _ = streets()
        _ = await client.getBytes(Motis.warmUpURL, accept: "*/*", timeout: 5)
    }

    // MARK: Rutas

    /// Pide a la vez a Transitous (transporte público, sólo tranvía y Bizi) y calcula el bus urbano
    /// en el móvil. Emite con cada fuente que contesta; sólo es error si no hay nada que enseñar.
    public nonisolated func plan(from: Coordinates, to: Coordinates, departure: Date?, options: PlanOptions) -> AsyncStream<PlanUpdate> {
        AsyncStream { continuation in
            let task = Task {
                await self.runPlan(from: from, to: to, departure: departure, options: options) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private enum PartResult: Sendable {
        case motis(Outcome<[Journey]>)
        case bus([Journey])
    }

    private func runPlan(from: Coordinates, to: Coordinates, departure: Date?, options: PlanOptions, emit: @Sendable (PlanUpdate) -> Void) async {
        var found: [[Journey]] = []
        var ours: [Journey] = []
        var firstError: DataError?
        var pending = Motis.Query.allCases.count + 1

        await withTaskGroup(of: PartResult.self) { group in
            for query in Motis.Query.allCases {
                let url = Motis.planURL(from: from, to: to, departure: departure, query: query, options: options)
                group.addTask { .motis(await self.fetchPlan(url, options: options)) }
            }
            group.addTask { .bus(await self.planBus(from: from, to: to, departure: departure, options: options)) }

            for await part in group {
                pending -= 1
                switch part {
                case .motis(.success(let journeys)): found.append(journeys)
                case .motis(.failure(let error)): if firstError == nil { firstError = error }
                case .bus(let journeys): ours = journeys
                }
                // Si Transitous ya tiene horarios de Avanza, sus viajes mandan.
                let known = Set(found.joined().map(Self.busLines).filter { !$0.isEmpty })
                let merged = JourneyRanking.merge([ours.filter { !known.contains(Self.busLines($0)) }] + found)
                let finished = pending == 0
                emit(PlanUpdate(journeys: merged, finished: finished, error: finished && merged.isEmpty && found.isEmpty ? firstError : nil))
            }
        }
    }

    private static func busLines(_ journey: Journey) -> String {
        journey.legs.filter { $0.mode == .bus }.compactMap(\.line).joined(separator: "+")
    }

    private func fetchPlan(_ url: String, options: PlanOptions) async -> Outcome<[Journey]> {
        let body = await client.getText(url, timeout: 25)
        guard case .success(let text) = body else { return .failure(body.error ?? .offline) }
        guard case .success(let journeys) = Motis.parsePlan(text) else { return Motis.parsePlan(text) }
        let speed = options.pace.effectiveMetersPerSecond
        return .success(journeys.map { journey in
            shapeWalks(options.preferBikeLanes ? preferBikeLanes(journey) : journey, speed: speed)
        })
    }

    private func planBus(from: Coordinates, to: Coordinates, departure: Date?, options: PlanOptions) async -> [Journey] {
        if planner == nil, let network = busNetwork() { planner = BusPlanner(network: network) }
        guard let planner else { return [] }
        let speed = options.pace.effectiveMetersPerSecond
        let candidates = planner.candidates(from: from, to: to, walkSpeed: speed)
        guard !candidates.isEmpty else { return [] }
        let now = Date()
        let start = departure ?? now
        let live = start.timeIntervalSince(now) <= Self.liveWindow ? await liveArrivals(planner.postesToAsk(candidates)) : [:]
        return planner.journeys(from: from, to: to, candidates: candidates, departure: start, now: now, live: live, walkSpeed: speed)
            .map { shapeWalks($0, speed: speed) }
    }

    /// Tiempos de llegada de varios postes a la vez; los que no contestan a tiempo se quedan fuera.
    private func liveArrivals(_ postes: Set<String>) async -> [String: [Arrival]] {
        let now = Date()
        var result: [String: [Arrival]] = [:]
        var toAsk: [String] = []
        for number in postes {
            if let cached = liveCache[number], now.timeIntervalSince(cached.0) < Self.liveCacheAge {
                result[number] = cached.1
            } else {
                toAsk.append(number)
            }
        }
        let repository = arrivals
        await withTaskGroup(of: (String, [Arrival]?).self) { group in
            for number in toAsk {
                group.addTask {
                    let stop = Stop(key: StopKey(mode: .bus, apiId: "tuzsa-\(number)"), name: "", position: Coordinates(latitude: 0, longitude: 0), number: number)
                    let outcome = await withTimeout(Self.liveTimeout) { await repository.arrivals(for: stop) }
                    return (number, outcome?.value?.arrivals)
                }
            }
            for await (number, arrivals) in group {
                if let arrivals {
                    result[number] = arrivals
                    liveCache[number] = (now, arrivals)
                }
            }
        }
        return result
    }

    private func preferBikeLanes(_ journey: Journey) -> Journey {
        guard let graph = streets() else { return journey }
        let router = BikeRouter(graph: graph)
        var current = journey
        for index in BikeLanes.legsToImprove(current) {
            let leg = current.legs[index]
            guard let route = router.route(from: leg.from.position, to: leg.to.position),
                  let improved = BikeLanes.apply(current, legIndex: index, route: route) else { continue }
            current = improved
        }
        return current
    }

    private func shapeWalks(_ journey: Journey, speed: Double) -> Journey {
        guard let graph = streets() else { return journey }
        let router = WalkRouter(graph: graph)
        var current = journey
        for index in WalkShapes.legsToShape(current) {
            let leg = current.legs[index]
            guard let route = router.route(from: leg.from.position, to: leg.to.position, metersPerSecond: speed),
                  let shaped = WalkShapes.apply(current, legIndex: index, route: route) else { continue }
            current = shaped
        }
        return current
    }

    /// Una ruta a pie o en bici suelta (p. ej. al desviarse navegando).
    public func streetRoute(from: Coordinates, to: Coordinates, bike: Bool, metersPerSecond: Double) -> StreetRoute? {
        guard let graph = streets() else { return nil }
        return bike ? BikeRouter(graph: graph).route(from: from, to: to) : WalkRouter(graph: graph).route(from: from, to: to, metersPerSecond: metersPerSecond)
    }
}

/// Espera como mucho `seconds` a una tarea; `nil` si no acaba a tiempo.
func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// Búsqueda de direcciones y sitios (Photon y Nominatim, datos de OpenStreetMap).
public struct GeocodeService: Sendable {
    private let client: HttpClient

    public init(client: HttpClient = HttpClient()) { self.client = client }

    /// Mientras se escribe (Photon).
    public func search(_ query: String, near: Coordinates) async -> Outcome<[PlaceResult]> {
        let body = await client.getText(Photon.searchURL(query, near: near), timeout: 10)
        guard case .success(let text) = body else { return .failure(body.error ?? .offline) }
        return Photon.parse(text)
    }

    /// Al pulsar "Buscar" (Nominatim: encuentra portales y equipamientos que Photon ordena mal).
    public func searchThoroughly(_ query: String) async -> Outcome<[PlaceResult]> {
        let body = await client.getText(Pois.searchURL(query), timeout: 12)
        guard case .success(let text) = body else { return .failure(body.error ?? .offline) }
        return Pois.parseSearch(text)
    }

    /// Qué hay en un punto (para nombrar un punto pulsado en el mapa).
    public func name(of position: Coordinates) async -> PlaceResult? {
        guard case .success(let text) = await client.getText(Photon.reverseURL(position), timeout: 8) else { return nil }
        return Photon.parse(text).value?.first
    }

    public func details(_ osmRef: String) async -> PoiDetails? {
        guard let url = Pois.detailsURL(osmRef), case .success(let text) = await client.getText(url, timeout: 10) else { return nil }
        return Pois.parseDetails(text).value
    }
}

/// Avisos del tranvía (paneles) y del bus (Avanza), guardados en disco para enseñarlos al momento.
public actor AlertsService {
    private let client: HttpClient
    private let storage: SharedStorage
    private var snapshot: AlertsSnapshot
    private static let fileName = "alerts.json"
    /// El tranvía cambia a menudo; el RSS de Avanza tarda mucho y cambia poco.
    private static let maxAge: [AlertSource: TimeInterval] = [.tram: 5 * 60, .bus: 30 * 60]

    public init(client: HttpClient = HttpClient(), storage: SharedStorage) {
        self.client = client
        self.storage = storage
        snapshot = storage.loadJSON(AlertsSnapshot.self, name: Self.fileName) ?? AlertsSnapshot()
    }

    public func current() -> AlertsSnapshot { snapshot }

    /// Refresca las fuentes caducadas (o todas con `force`). Devuelve el resultado y los fallos.
    public func refresh(force: Bool = false, knownLines: Set<String>) async -> (AlertsSnapshot, [AlertSource: DataError]) {
        let now = Date()
        let stale = AlertSource.allCases.filter { source in
            force || snapshot.fetched(source).map { now.timeIntervalSince($0) > (Self.maxAge[source] ?? 600) } ?? true
        }
        var failures: [AlertSource: DataError] = [:]
        await withTaskGroup(of: (AlertSource, Outcome<[ServiceAlert]>).self) { group in
            for source in stale {
                group.addTask { (source, await self.fetch(source, knownLines: knownLines)) }
            }
            for await (source, outcome) in group {
                switch outcome {
                case .success(let alerts): snapshot = snapshot.replacing(source, with: alerts, at: Date())
                case .failure(let error): failures[source] = error
                }
            }
        }
        storage.saveJSON(snapshot, name: Self.fileName)
        return (snapshot, failures)
    }

    private func fetch(_ source: AlertSource, knownLines: Set<String>) async -> Outcome<[ServiceAlert]> {
        switch source {
        case .tram:
            let body = await client.getText(ZaragozaEndpoints.tramStops(start: 0), timeout: 20)
            guard case .success(let text) = body else { return .failure(body.error ?? .offline) }
            return TramAlertsParser.parse(text)
        case .bus:
            let body = await client.getText(AvanzaAlertsParser.feedURL, accept: "application/rss+xml, text/xml", timeout: 30)
            guard case .success(let text) = body else { return .failure(body.error ?? .offline) }
            return AvanzaAlertsParser.parse(text, knownLines: knownLines)
        }
    }
}
