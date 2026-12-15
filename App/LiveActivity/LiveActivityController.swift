import ActivityKit
import Foundation
import Observation
import ZazaCore

/// Inicia y actualiza la Live Activity de una parada.
///
/// Limitación: las actualizaciones las envía la propia app, así que sólo llegan mientras iOS la
/// mantiene en ejecución. Fuera de ella, la tarjeta se marca como desactualizada (`staleDate`) en vez
/// de enseñar minutos falsos. Para actualizarla con la app cerrada hace falta un servidor que envíe
/// notificaciones push de ActivityKit.
@MainActor
@Observable
final class LiveActivityController {
    private(set) var activeKey: StopKey?
    private var activity: Activity<StopActivityAttributes>?
    private var updateTask: Task<Void, Never>?

    static var isAvailable: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func isTracking(_ key: StopKey) -> Bool { activeKey == key }

    func start(stop: Stop, arrivals: ArrivalsRepository) async {
        await endAll()
        let attributes = StopActivityAttributes(
            stopKey: stop.key.encode(), stopName: stop.name, mode: stop.mode.rawValue
        )
        let state = await Self.state(for: stop, arrivals: arrivals)
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)),
                pushType: nil
            )
            activeKey = stop.key
            beginUpdates(stop: stop, arrivals: arrivals)
        } catch {
            activity = nil
            activeKey = nil
        }
    }

    func end() async { await endAll() }

    private func endAll() async {
        updateTask?.cancel()
        updateTask = nil
        for running in Activity<StopActivityAttributes>.activities {
            await running.end(nil, dismissalPolicy: .immediate)
        }
        activity = nil
        activeKey = nil
    }

    private func beginUpdates(stop: Stop, arrivals: ArrivalsRepository) {
        let startedAt = Date()
        updateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { break }
                guard let self, let activity = self.activity else { break }
                let state = await Self.state(for: stop, arrivals: arrivals, force: true)
                await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)))
                // No se deja una tarjeta olvidada en la pantalla de bloqueo más de dos horas.
                if Date().timeIntervalSince(startedAt) > 2 * 3600 { await self.endAll() }
            }
        }
    }

    static func state(
        for stop: Stop, arrivals: ArrivalsRepository, force: Bool = false
    ) async -> StopActivityAttributes.ContentState {
        let outcome = await arrivals.arrivals(for: stop, force: force)
        guard case .success(let result) = outcome else {
            return .init(rows: [], updatedAt: Date(), isSchedule: false)
        }
        let rows = result.sorted().prefix(3).map { arrival in
            StopActivityAttributes.Row(
                line: arrival.line, destination: arrival.destination, minutes: arrival.estimate.minutes
            )
        }
        return .init(rows: Array(rows), updatedAt: Date(), isSchedule: result.source.isSchedule)
    }
}
