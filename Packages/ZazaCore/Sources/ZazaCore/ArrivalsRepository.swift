import Foundation

/// Tiempos de llegada en directo. Sólo se guardan unos segundos: un tiempo viejo es falso.
///
/// - Peticiones simultáneas a una parada se comparten; lo leído vale `freshInterval`.
/// - Bus: primero Avanza; el portal municipal (que sólo le hace de proxy) de respaldo, con pausa
///   si falla. Los rurales no tienen tiempos.
/// - Tranvía: el Ayuntamiento a veces da los del minuto anterior (`FreshestArrivals`); si no da
///   ninguno, el horario de Transitous (`TramSchedule`).
public actor ArrivalsRepository {
    public struct TramBoard: Sendable {
        public var arrivals: [StopKey: StopArrivals]
        public var fetchedAt: Date
    }

    private let remote: ZaragozaRemoteSource
    /// Andenes del tranvía (ids del Ayuntamiento), para el horario de respaldo de todo el tranvía.
    private let tramStopIds: @Sendable () async -> [String]
    private let clock: @Sendable () -> Date

    private var inFlight: [StopKey: Task<Outcome<StopArrivals>, Never>] = [:]
    private var recent: [StopKey: (at: Date, value: StopArrivals)] = [:]
    private var cityDownUntil = Date.distantPast
    private let freshestTram = FreshestArrivals()
    private var boardInFlight = false

    public private(set) var tramBoard: TramBoard?
    public private(set) var tramBoardFailing = false

    private var schedules: [String: (at: Date, departures: [TramSchedule.Departure])] = [:]
    private var scheduleDownUntil = Date.distantPast

    private static let staleRetries = 2
    private static let freshInterval: TimeInterval = 10
    private static let cityBackoff: TimeInterval = 3 * 60
    private static let retryPause: UInt64 = 400_000_000
    private static let scheduleSoonMinutes = 30
    private static let scheduleMaxAge: TimeInterval = 30 * 60
    private static let scheduleMinLeft = 3
    private static let scheduleBackoff: TimeInterval = 2 * 60
    private static let scheduleParallel = 4
    private static let boardMaxAge: TimeInterval = 2 * 60

    public init(
        remote: ZaragozaRemoteSource,
        tramStopIds: @escaping @Sendable () async -> [String] = { [] },
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.remote = remote
        self.tramStopIds = tramStopIds
        self.clock = clock
    }

    // MARK: Tranvía: todo el tablero en una petición

    /// Todo el tranvía en una petición (~4 KB) para el mapa y las listas; de paso deja cada parada
    /// en `recent` para que su ficha abra sin esperar.
    @discardableResult
    public func refreshTramBoard() async -> TramBoard? {
        if boardInFlight { return tramBoard }
        boardInFlight = true
        defer { boardInFlight = false }

        let live = await retryOnce { await self.remote.tramBoard() }.value
        // Sin tiempos del Ayuntamiento (caído o todo vacío), el horario de Transitous.
        let board: [StopArrivals]?
        if let live, live.contains(where: { !$0.arrivals.isEmpty }) {
            board = live
        } else {
            let ids: [String]
            if let live { ids = live.map { $0.key.apiId } } else { ids = await tramStopIds() }
            board = await scheduleBoard(ids: ids, live: live) ?? live
        }
        tramBoardFailing = board == nil
        guard let board else {
            // Sin lectura nueva, unos minutos viejos serían minutos falsos: se dejan de enseñar.
            if let current = tramBoard, clock().timeIntervalSince(current.fetchedAt) > Self.boardMaxAge {
                tramBoard = nil
            }
            return tramBoard
        }
        let now = clock()
        var merged: [StopKey: StopArrivals] = [:]
        for arrivals in board {
            let freshest = freshestTram.isStale(arrivals) ? (freshestTram.newest(for: arrivals.key) ?? arrivals) : arrivals
            merged[freshest.key] = freshest
            recent[freshest.key] = (now, freshest)
        }
        tramBoard = TramBoard(arrivals: merged, fetchedAt: now)
        return tramBoard
    }

    // MARK: Una parada

    /// Llegadas de `stop`. Con `force` (botón de actualizar) no se usa lo leído hace un momento,
    /// pero sí se comparte una petición que ya esté en marcha.
    public func arrivals(for stop: Stop, force: Bool = false) async -> Outcome<StopArrivals> {
        if stop.mode == .bizi { return .failure(.malformedResponse("Bizi no tiene llegadas")) }
        if !force, let hit = recent[stop.key], clock().timeIntervalSince(hit.at) < Self.freshInterval {
            return .success(hit.value)
        }
        let task: Task<Outcome<StopArrivals>, Never>
        if let existing = inFlight[stop.key] {
            task = existing
        } else {
            task = Task { await self.fetch(stop) }
            inFlight[stop.key] = task
        }
        let outcome = await task.value
        inFlight[stop.key] = nil
        if case .success(let value) = outcome { recent[stop.key] = (clock(), value) }
        return outcome
    }

    private func fetch(_ stop: Stop) async -> Outcome<StopArrivals> {
        switch stop.mode {
        case .bizi:
            return .failure(.malformedResponse("Bizi no tiene llegadas"))
        case .bus:
            // Barrio rural: el portal los lista sin tiempos y Avanza no los lleva.
            return stop.isRural ? .failure(.noLiveTimes(.ruralBus)) : await busArrivals(stop)
        case .tram:
            return await tramArrivals(stop)
        }
    }

    // MARK: Tranvía

    /// Los del Ayuntamiento; si no da ninguno y el horario dice que pasa un tranvía pronto, el horario.
    private func tramArrivals(_ stop: Stop) async -> Outcome<StopArrivals> {
        let city = await cityTramArrivals(stop)
        if case .success(let value) = city, !value.arrivals.isEmpty { return city }
        guard let planned = await scheduleArrivals(apiId: stop.key.apiId) else { return city }
        if !planned.arrivals.contains(where: { $0.estimate.isWithin(Self.scheduleSoonMinutes) }) { return city }
        // Los avisos de los paneles, si el Ayuntamiento los dio, se conservan.
        var result = planned
        if case .success(let value) = city { result.messages = value.messages }
        return .success(result)
    }

    private func cityTramArrivals(_ stop: Stop) async -> Outcome<StopArrivals> {
        for _ in 0...Self.staleRetries {
            let outcome = await retryOnce { await self.remote.tramArrivals(apiId: stop.key.apiId) }
            guard case .success(let value) = outcome, freshestTram.isStale(value) else { return outcome }
        }
        // Sólo se llega aquí si hubo respuestas viejas, así que hay una más nueva guardada.
        if let newest = freshestTram.newest(for: stop.key) { return .success(newest) }
        return .failure(.emptyResponse)
    }

    /// Los próximos pasos previstos de un andén, del horario guardado si aún cubre un rato; si no, se pide.
    private func scheduleArrivals(apiId: String) async -> StopArrivals? {
        let now = clock()
        let cached = schedules[apiId]
        let usable = cached.map { entry in
            now.timeIntervalSince(entry.at) < Self.scheduleMaxAge
                && entry.departures.filter { $0.at > now }.count >= Self.scheduleMinLeft
        } ?? false
        if !usable {
            if now < scheduleDownUntil { return cached.map { arrivalsFrom(apiId, $0.departures) } }
            switch await remote.tramSchedule(apiId: apiId) {
            case .success(let byStop):
                scheduleDownUntil = .distantPast
                // El andén pedido se guarda aunque venga vacío (de noche), para no repetir.
                var all = byStop
                if all[apiId] == nil { all[apiId] = [] }
                for (id, list) in all { schedules[id] = (now, list) }
            case .failure:
                scheduleDownUntil = now.addingTimeInterval(Self.scheduleBackoff)
                return cached.map { arrivalsFrom(apiId, $0.departures) }
            }
        }
        return schedules[apiId].map { arrivalsFrom(apiId, $0.departures) }
    }

    private func arrivalsFrom(_ apiId: String, _ departures: [TramSchedule.Departure]) -> StopArrivals {
        TramSchedule.arrivals(apiId: apiId, departures: departures, now: clock())
    }

    /// Todo el tranvía con el horario, o `nil` si no hay ninguno o no pasa ninguno pronto.
    private func scheduleBoard(ids: [String], live: [StopArrivals]?) async -> [StopArrivals]? {
        if ids.isEmpty { return nil }
        var messages: [String: [String]] = [:]
        for item in live ?? [] { messages[item.key.apiId] = item.messages }
        var board: [StopArrivals] = []
        // Pocas peticiones a la vez a Transitous (es un servicio comunitario).
        for batch in stride(from: 0, to: ids.count, by: Self.scheduleParallel) {
            let slice = Array(ids[batch..<min(batch + Self.scheduleParallel, ids.count)])
            let results = await withTaskGroup(of: StopArrivals?.self) { group -> [StopArrivals] in
                for id in slice {
                    group.addTask { await self.scheduleArrivals(apiId: id) }
                }
                var collected: [StopArrivals] = []
                for await item in group {
                    if let item { collected.append(item) }
                }
                return collected
            }
            for var arrivals in results {
                arrivals.messages = messages[arrivals.key.apiId] ?? []
                board.append(arrivals)
            }
        }
        let soon = board.contains { $0.arrivals.contains { $0.estimate.isWithin(Self.scheduleSoonMinutes) } }
        return soon ? board : nil
    }

    // MARK: Bus

    /// Primero Avanza, que contesta en ~1 s; el portal sólo hace de intermediario suyo, así que se
    /// le pregunta únicamente si Avanza no responde (y no si dice que no tiene tiempos).
    private func busArrivals(_ stop: Stop) async -> Outcome<StopArrivals> {
        let number = stop.number ?? ""
        let avanza = await retryOnce { await self.remote.avanzaArrivals(apiId: stop.key.apiId, stopNumber: number) }
        guard case .failure(let error) = avanza else { return avanza }
        if case .noLiveTimes = error { return avanza }
        if clock() < cityDownUntil { return avanza }
        let city = await remote.busArrivals(apiId: stop.key.apiId)
        noteCityHealth(city)
        if case .success = city { return city }
        return avanza
    }

    /// Si el portal no consigue hablar con Avanza, se deja de preguntarle un rato.
    private func noteCityHealth(_ outcome: Outcome<StopArrivals>) {
        guard case .failure(let error) = outcome else {
            cityDownUntil = .distantPast
            return
        }
        switch error {
        case .upstreamUnavailable, .serverRefused, .timeout:
            cityDownUntil = clock().addingTimeInterval(Self.cityBackoff)
        default:
            break
        }
    }

    /// Repite una vez, tras una pausa corta, si el fallo es de los que se arreglan solos.
    private func retryOnce<T>(_ request: @Sendable () async -> Outcome<T>) async -> Outcome<T> {
        let outcome = await request()
        guard case .failure(let error) = outcome, error.isTransient else { return outcome }
        try? await Task.sleep(nanoseconds: Self.retryPause)
        return await request()
    }
}
