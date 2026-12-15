import Foundation
import Observation
import ZazaCore

/// Carga y refresca los tiempos de una parada mientras su vista está en pantalla.
@MainActor
@Observable
final class ArrivalsLoader {
    enum Phase {
        case loading
        case loaded(StopArrivals)
        /// El error y, si lo hay, lo último que se leyó bien.
        case failed(DataError, last: StopArrivals?)
    }

    private(set) var phase: Phase = .loading
    private(set) var updatedAt: Date?

    func load(_ stop: Stop, repository: ArrivalsRepository, force: Bool) async {
        let outcome = await repository.arrivals(for: stop, force: force)
        if Task.isCancelled { return }
        switch outcome {
        case .success(let arrivals):
            phase = .loaded(arrivals)
            updatedAt = Date()
        case .failure(let error):
            var last: StopArrivals?
            switch phase {
            case .loaded(let value): last = value
            case .failed(_, let previous): last = previous
            case .loading: break
            }
            // Unos minutos de hace rato serían minutos falsos: sólo se conservan si son recientes.
            if let updatedAt, Date().timeIntervalSince(updatedAt) > 120 { last = nil }
            phase = .failed(error, last: last)
        }
    }

    /// Bucle de actualización; se cancela solo al desaparecer la vista (`.task`).
    func run(_ stop: Stop, repository: ArrivalsRepository, interval: Duration = .seconds(15)) async {
        guard stop.mode != .bizi else { return }
        while !Task.isCancelled {
            await load(stop, repository: repository, force: false)
            try? await Task.sleep(for: interval)
        }
    }
}
