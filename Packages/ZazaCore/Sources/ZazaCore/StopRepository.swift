import Foundation

/// Fuente única de paradas: lee la caché en disco (que está disponible sin red) y la refresca desde
/// la red según su antigüedad. Una respuesta vacía o incompleta no sustituye a la caché.
public actor StopRepository {
    public struct RefreshReport: Sendable {
        public var attempted: Set<TransportMode>
        public var failed: [TransportMode: DataError]
        public var anySucceeded: Bool { !attempted.subtracting(failed.keys).isEmpty }
    }

    private let remote: ZaragozaRemoteSource
    private let storage: SharedStorage

    public init(remote: ZaragozaRemoteSource, storage: SharedStorage) {
        self.remote = remote
        self.storage = storage
    }

    public func cachedStops() -> [Stop] { storage.allCachedStops() }

    /// Refresca los modos caducados (o todos si `force`); devuelve lo que falló. Lo que se leyó bien queda guardado.
    public func refresh(modes: Set<TransportMode>, force: Bool) async -> RefreshReport {
        let now = Date()
        let due = modes.filter { mode in
            force || storage.loadStops(mode).isEmpty
                || Freshness.isStale(mode: mode, lastRefresh: storage.lastRefresh(mode), now: now)
        }
        var failed: [TransportMode: DataError] = [:]
        await withTaskGroup(of: (TransportMode, DataError?).self) { group in
            for mode in due {
                group.addTask { (mode, await self.refreshMode(mode)) }
            }
            for await (mode, error) in group {
                if let error { failed[mode] = error }
            }
        }
        return RefreshReport(attempted: Set(due), failed: failed)
    }

    private func refreshMode(_ mode: TransportMode) async -> DataError? {
        let fetched: Outcome<[Stop]>
        switch mode {
        case .bizi: fetched = await remote.biziStations()
        case .bus: fetched = await remote.busStops()
        case .tram: fetched = await remote.tramStops()
        }
        switch fetched {
        case .failure(let error):
            return error
        case .success(let stops):
            // Una respuesta vacía no borra la caché: más vale un dato viejo que ninguno.
            if stops.isEmpty { return .malformedResponse("listado vacío de \(mode.rawValue)") }
            // Ni una a medias: si llega menos de la mitad de lo guardado, algo ha ido mal en el portal.
            let cached = storage.loadStops(mode).count
            if stops.count < cached / 2 { return .malformedResponse("listado incompleto de \(mode.rawValue)") }
            do {
                try storage.saveStops(stops, mode: mode)
                storage.setLastRefresh(mode, Date())
                return nil
            } catch {
                return .localStorageFailure(error.localizedDescription)
            }
        }
    }
}
