import Foundation

/// Pide los datos a la API de datos abiertos del Ayuntamiento, a la web de Avanza y a Transitous.
public actor ZaragozaRemoteSource {
    private let client: HttpClient
    private var stationInformation: (fetchedAt: Date, body: String)?

    /// Tiempos en directo: Avanza tarda ~1 s; si pasan 6, se reintenta en vez de esperar los 30 generales.
    static let liveTimeout: TimeInterval = 6
    static let scheduleTimeout: TimeInterval = 10
    private static let scheduleCount = 16
    private static let maxPages = 20
    private static let stationInfoLifetime: TimeInterval = 6 * 60 * 60

    public init(client: HttpClient = HttpClient()) {
        self.client = client
    }

    // MARK: Listados

    /// Bizi: primero el GBFS del operador (rápido y con los mismos ids); si falla, el portal.
    public func biziStations() async -> Outcome<[Stop]> {
        let gbfs = await biziFromGbfs()
        if case .success = gbfs { return gbfs }
        let portal = await allPages(url: ZaragozaEndpoints.biziStations, parse: ZaragozaParser.parseBiziStations)
        if case .success(let stops) = portal, !stops.isEmpty { return portal }
        return gbfs
    }

    private func biziFromGbfs() async -> Outcome<[Stop]> {
        let cached = stationInformation.flatMap {
            Date().timeIntervalSince($0.fetchedAt) < Self.stationInfoLifetime ? $0.body : nil
        }
        async let statusTask = client.getText(BiziGbfs.stationStatus)
        let infoBody: String
        if let cached {
            infoBody = cached
        } else {
            switch await client.getText(BiziGbfs.stationInformation) {
            case .success(let body): infoBody = body
            case .failure(let error):
                _ = await statusTask
                return .failure(error)
            }
        }
        let statusResult = await statusTask
        let statusBody: String
        switch statusResult {
        case .success(let body): statusBody = body
        case .failure(let error): return .failure(error)
        }
        let parsed = BiziGbfs.parse(information: infoBody, status: statusBody)
        switch parsed {
        case .success where cached == nil: stationInformation = (Date(), infoBody)
        case .failure: stationInformation = nil
        default: break
        }
        return parsed
    }

    public func busStops() async -> Outcome<[Stop]> {
        await allPages(url: ZaragozaEndpoints.busStops, parse: ZaragozaParser.parseBusStops)
    }

    public func tramStops() async -> Outcome<[Stop]> {
        await allPages(url: ZaragozaEndpoints.tramStops, parse: ZaragozaParser.parseTramStops)
    }

    // MARK: Tiempos

    public func busArrivals(apiId: String) async -> Outcome<StopArrivals> {
        switch await client.getText(ZaragozaEndpoints.busStopArrivals(apiId), timeout: Self.liveTimeout) {
        case .success(let body):
            return ZaragozaParser.parseBusArrivals(apiId: apiId, body: body)
        case .failure(let error):
            // El portal contesta 400 cuando no consigue hablar con Avanza.
            if case .serverRefused(400) = error { return .failure(.upstreamUnavailable("portal 400")) }
            return .failure(error)
        }
    }

    public func tramArrivals(apiId: String) async -> Outcome<StopArrivals> {
        switch await client.getText(ZaragozaEndpoints.tramStop(apiId), timeout: Self.liveTimeout) {
        case .success(let body): return ZaragozaParser.parseTramArrivals(apiId: apiId, body: body)
        case .failure(let error): return .failure(error)
        }
    }

    public func avanzaArrivals(apiId: String, stopNumber: String) async -> Outcome<StopArrivals> {
        let url = ZaragozaEndpoints.avanzaArrivals(stopNumber: stopNumber)
        switch await client.getBytes(url, accept: "text/html", timeout: Self.liveTimeout) {
        case .success(let bytes):
            return AvanzaParser.parse(apiId: apiId, html: AvanzaParser.decode(bytes))
        case .failure(let error):
            // Avanza contesta 500 (con el cuerpo vacío) siempre que no tiene tiempos para ese poste.
            if case .serverRefused(500) = error { return .failure(.noLiveTimes(.notPublished)) }
            return .failure(error)
        }
    }

    /// Horario de un andén del tranvía en Transitous (respaldo, sin tiempo real), por andén.
    public func tramSchedule(apiId: String) async -> Outcome<[String: [TramSchedule.Departure]]> {
        let url = TramSchedule.url(apiId: apiId, count: Self.scheduleCount)
        switch await client.getText(url, timeout: Self.scheduleTimeout) {
        case .success(let body): return TramSchedule.parse(body)
        case .failure(let error): return .failure(error)
        }
    }

    /// Tiempos de todas las paradas del tranvía en una sola petición (~4 KB).
    public func tramBoard() async -> Outcome<[StopArrivals]> {
        switch await client.getText(ZaragozaEndpoints.tramStops(), timeout: Self.liveTimeout) {
        case .success(let body): return ZaragozaParser.parseTramBoard(body)
        case .failure(let error): return .failure(error)
        }
    }

    // MARK: Paginación

    /// Recorre todas las páginas (el portal no da más de 500 filas por petición). La primera dice
    /// cuántas hay; las demás se piden a la vez.
    private func allPages<T: Sendable>(
        url: @escaping @Sendable (Int) -> String,
        parse: @escaping @Sendable (String) -> Outcome<Page<T>>
    ) async -> Outcome<[T]> {
        let first: Page<T>
        switch await fetchPage(url(0), parse) {
        case .success(let page): first = page
        case .failure(let error): return .failure(error)
        }
        // El tamaño de página es lo que trajo la primera (el servidor puede dar menos de lo pedido).
        let step = first.rows
        guard let next = first.nextStart(), step > 0 else { return .success(first.items) }
        let starts = Array(stride(from: next, to: first.totalCount, by: step).prefix(Self.maxPages - 1))

        let client = self.client
        let pages: [IndexedPage<T>] = await withTaskGroup(of: IndexedPage<T>.self) { group in
            for start in starts {
                group.addTask {
                    IndexedPage(start: start, outcome: await Self.fetchPage(client, url(start), parse))
                }
            }
            var collected: [IndexedPage<T>] = []
            for await page in group { collected.append(page) }
            return collected.sorted { $0.start < $1.start }
        }
        var items = first.items
        for indexed in pages {
            switch indexed.outcome {
            case .success(let page): items += page.items
            case .failure(let error): return .failure(error)
            }
        }
        return .success(items)
    }

    private func fetchPage<T: Sendable>(
        _ url: String, _ parse: @Sendable (String) -> Outcome<Page<T>>
    ) async -> Outcome<Page<T>> {
        await Self.fetchPage(client, url, parse)
    }

    private static func fetchPage<T: Sendable>(
        _ client: HttpClient, _ url: String, _ parse: @Sendable (String) -> Outcome<Page<T>>
    ) async -> Outcome<Page<T>> {
        switch await client.getText(url) {
        case .success(let text): return parse(text)
        case .failure(let error): return .failure(error)
        }
    }
}

/// Una página con el índice por el que se pidió, para reordenar las que llegan a la vez.
private struct IndexedPage<T: Sendable>: Sendable {
    let start: Int
    let outcome: Outcome<Page<T>>
}
