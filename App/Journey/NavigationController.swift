import ActivityKit
import Foundation
import Observation
import UIKit
import UserNotifications
import ZazaCore

/// Sigue un viaje: qué toca en cada momento, tiempos en directo en la parada, aviso antes de bajar,
/// cronómetro y tarifas de la Bizi, cambio de estación si se llena o se vacía, y la Live Activity.
@MainActor
@Observable
final class NavigationController {
    @ObservationIgnored weak var model: AppModel?

    private(set) var journey: Journey?
    private(set) var destinationName = ""
    private(set) var progress: NavProgress?
    private(set) var onboard: Onboard?
    /// Esperando el bus o el tranvía: los próximos pasos de la línea, en minutos.
    private(set) var departures: [Int]?
    /// Un aviso que se enseña en la tarjeta (cambio de estación, etc.).
    private(set) var notice: String?
    /// El mapa sigue a la persona (se desactiva al mover el mapa a mano).
    var followsUser = true

    var isActive: Bool { journey != nil }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastDeparturesFetch: Date?
    @ObservationIgnored private var lastBiziCheck: Date?
    @ObservationIgnored private var lastFareWarning = -1
    @ObservationIgnored private var warnedGetOff = Set<Int>()
    @ObservationIgnored private var warnedBizi = Set<String>()
    @ObservationIgnored private var excludedStations = Set<String>()
    @ObservationIgnored private var activity: Activity<NavActivityAttributes>?
    @ObservationIgnored private var lastActivityState: NavActivityAttributes.ContentState?
    @ObservationIgnored private var arrivedAt: Date?

    private static let file = "navigation.json"

    private struct Saved: Codable {
        var journey: SavedJourney
        var onboard: Onboard?
    }

    // MARK: Empezar y terminar

    func start(_ journey: Journey, destination: String) {
        stopLoop()
        model?.closeJourney()
        model?.sheet = nil
        self.journey = journey
        destinationName = destination
        progress = nil
        onboard = nil
        departures = nil
        notice = nil
        lastFareWarning = -1
        warnedGetOff = []
        warnedBizi = []
        excludedStations = []
        arrivedAt = nil
        followsUser = true
        persist()
        begin()
        startActivity()
    }

    /// Al abrir la app: si se estaba navegando y el viaje no ha caducado, se sigue.
    func restore() {
        guard let model, let saved = model.storage.loadJSON(Saved.self, name: Self.file), saved.journey.navigating else { return }
        guard saved.journey.journey.end.addingTimeInterval(3600) > Date() else {
            model.storage.removeFile(name: Self.file)
            return
        }
        journey = saved.journey.journey
        destinationName = saved.journey.destination
        onboard = saved.onboard
        begin()
        // Si quedó una Live Activity de antes, se reaprovecha.
        activity = Activity<NavActivityAttributes>.activities.first
    }

    func stop() {
        stopLoop()
        journey = nil
        progress = nil
        onboard = nil
        departures = nil
        notice = nil
        model?.location.setNavigating(false)
        model?.storage.removeFile(name: Self.file)
        UIApplication.shared.isIdleTimerDisabled = false
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        let running = Activity<NavActivityAttributes>.activities
        activity = nil
        lastActivityState = nil
        Task {
            for item in running { await item.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func begin() {
        guard let model else { return }
        model.location.setNavigating(true)
        UIApplication.shared.isIdleTimerDisabled = AppSettings.keepsScreenOn
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stopLoop() {
        loop?.cancel()
        loop = nil
    }

    private func persist() {
        guard let model, let journey else { return }
        model.storage.saveJSON(
            Saved(journey: SavedJourney(journey: journey, destination: destinationName, navigating: true), onboard: onboard),
            name: Self.file
        )
    }

    // MARK: Botón "ya voy en…"

    /// El tramo en vehículo que el botón confirmaría ahora.
    var boardingTarget: Int? {
        guard let journey else { return nil }
        return Boarding.target(journey, progress: progress, onboard: onboard)
    }

    func confirmBoarding() {
        guard let journey, let index = boardingTarget else { return }
        let mode = journey.legs[index].mode
        onboard = Onboard(legIndex: index, mode: mode, since: Date())
        lastFareWarning = -1
        if mode == .bizi {
            notice = String(localized: "nav.bike_taken")
        } else {
            notice = String(localized: "nav.boarded")
        }
        persist()
        Task { await tick() }
    }

    // MARK: Cada pocos segundos

    private func tick() async {
        guard let model, let journey else { return }
        let now = Date()
        let position = model.location.freshCoordinate
        let previous = progress
        let current = NavigationTracker.progress(journey, position: position, now: now, previous: previous, onboard: onboard)
        progress = current

        if previous?.legIndex != current.legIndex {
            departures = nil
            lastDeparturesFetch = nil
            if previous != nil { notice = nil }
        }
        if current.phase == .arrived {
            if arrivedAt == nil {
                arrivedAt = now
                notify(id: "arrived", title: String(localized: "nav.arrived"), body: String(localized: "nav.arrived_detail \(destinationName)"))
            }
            updateActivity()
            // A los dos minutos de llegar se termina sola.
            if let arrivedAt, now.timeIntervalSince(arrivedAt) > 120 { stop() }
            return
        }
        let leg = journey.legs[current.legIndex]

        // Esperando: los próximos pasos de verdad de la línea.
        if current.phase == .waiting || (leg.mode.isTransit && onboard?.legIndex != current.legIndex) {
            if lastDeparturesFetch.map({ now.timeIntervalSince($0) > 30 }) ?? true {
                lastDeparturesFetch = now
                await fetchDepartures(leg)
            }
        }

        // En el vehículo: aviso de la próxima parada.
        if current.phase == .riding && current.stopsLeft == 1 && !warnedGetOff.contains(current.legIndex) {
            warnedGetOff.insert(current.legIndex)
            notify(id: "getoff-\(current.legIndex)", title: String(localized: "nav.get_off_next_title"),
                   body: String(localized: "nav.get_off_next \(leg.to.name)"))
        }

        // Bizi: tarifas y estación alternativa.
        if let onboard, onboard.mode == .bizi, onboard.legIndex == current.legIndex {
            checkFare(since: onboard.since, now: now)
        }
        if leg.mode == .bizi, current.phase == .cycling, (current.metersToLegEnd ?? .infinity) < BiziRedirect.approachMeters {
            await checkDropOff(legIndex: current.legIndex, position: position, now: now)
        }
        if leg.mode == .walk, current.legIndex + 1 < journey.legs.count, journey.legs[current.legIndex + 1].mode == .bizi,
           (current.metersToLegEnd ?? .infinity) < BiziPickup.approachMeters {
            await checkPickup(walkLeg: current.legIndex, position: position, now: now)
        }
        updateActivity()
    }

    private func fetchDepartures(_ leg: Leg) async {
        guard let model, let key = JourneyStops.boardingStop(leg, stops: model.stops), let stop = model.stop(for: key) else { return }
        if case .success(let result) = await model.arrivalsRepository.arrivals(for: stop) {
            departures = Departures.forLine(result.arrivals, line: leg.line, headsign: leg.headsign)
        }
    }

    private func checkFare(since: Date, now: Date) {
        let pass = AppSettings.pass
        guard let warning = BiziFare.due(pass, elapsed: now.timeIntervalSince(since), lastGivenMinutes: lastFareWarning) else { return }
        lastFareWarning = warning.atMinutes
        let added = BiziFare.format(warning.addedCents)
        let total = BiziFare.format(warning.totalCents)
        let title: String
        let body: String
        if warning.endsFree {
            if warning.soon {
                title = String(localized: "bizi.warn.free_soon_title")
                body = String(localized: "bizi.warn.free_soon \(BiziFare.warnBeforeMinutes) \(added)")
            } else {
                title = String(localized: "bizi.warn.free_over_title")
                body = String(localized: "bizi.warn.free_over \(added)")
            }
        } else if warning.soon {
            title = String(localized: "bizi.warn.soon_title \(BiziFare.warnBeforeMinutes)")
            body = String(localized: "bizi.warn.soon \(added) \(total)")
        } else {
            title = String(localized: "bizi.warn.now_title \(warning.atMinutes)")
            body = String(localized: "bizi.warn.now \(added) \(total)")
        }
        notice = title
        notify(id: "fare-\(warning.atMinutes)", title: title, body: body)
    }

    private func biziStations() -> [BiziStation] {
        model?.stops.compactMap(BiziStation.init) ?? []
    }

    private func checkDropOff(legIndex: Int, position: Coordinates?, now: Date) async {
        guard let model, let journey, let position else { return }
        if lastBiziCheck.map({ now.timeIntervalSince($0) < 60 }) ?? false { return }
        lastBiziCheck = now
        await model.refreshBizi()
        let leg = journey.legs[legIndex]
        guard let stop = JourneyStops.biziStation(leg.to, stops: model.stops), let station = BiziStation(stop),
              BiziRedirect.needsAlternative(station) else { return }
        let docks = station.docksAvailable
        guard AppSettings.smartBiziEnabled else {
            if warnedBizi.insert("drop-\(station.key.apiId)").inserted {
                let title = String(localized: "nav.dock_low_title \(station.name)")
                notice = title
                notify(id: "dock-low", title: title, body: String(localized: "nav.dock_low_no_smart \(docks)"))
            }
            return
        }
        excludedStations.insert(station.key.apiId)
        let destination = BiziRedirect.finalDestination(journey, bikeLeg: legIndex)
        guard let alternative = BiziRedirect.alternative(biziStations(), rider: position, destination: destination, exclude: excludedStations) else {
            if warnedBizi.insert("drop-none-\(station.key.apiId)").inserted {
                let title = String(localized: "nav.dock_low_title \(station.name)")
                notice = title
                notify(id: "dock-low", title: title, body: String(localized: "nav.dock_low_none \(docks)"))
            }
            return
        }
        self.journey = BiziRedirect.redirect(journey, bikeLeg: legIndex, station: alternative, rider: position)
        let title = String(localized: "nav.dock_changed_title \(alternative.name)")
        let body = String(localized: "nav.dock_changed \(station.name) \(alternative.docksAvailable)")
        notice = body
        notify(id: "dock-changed", title: title, body: body)
        persist()
    }

    private func checkPickup(walkLeg: Int, position: Coordinates?, now: Date) async {
        guard let model, let journey, let position, AppSettings.smartBiziEnabled else { return }
        if lastBiziCheck.map({ now.timeIntervalSince($0) < 60 }) ?? false { return }
        lastBiziCheck = now
        await model.refreshBizi()
        let bike = journey.legs[walkLeg + 1]
        guard let stop = JourneyStops.biziStation(bike.from, stops: model.stops), let station = BiziStation(stop),
              BiziPickup.needsAlternative(station) else { return }
        excludedStations.insert(station.key.apiId)
        guard let alternative = BiziPickup.alternative(
            biziStations(), walker: position, planned: station.position, dropOff: bike.to.position, exclude: excludedStations
        ) else { return }
        self.journey = BiziPickup.redirect(journey, walkLeg: walkLeg, station: alternative, walker: position)
        let title = String(localized: "nav.pickup_changed_title \(alternative.name)")
        let body = String(localized: "nav.pickup_changed \(station.name) \(alternative.bikesAvailable)")
        notice = body
        notify(id: "pickup-changed", title: title, body: body)
        persist()
    }

    private func notify(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: Lo que se enseña

    var currentLeg: Leg? {
        guard let journey, let progress, journey.legs.indices.contains(progress.legIndex) else { return journey?.legs.first }
        return journey.legs[progress.legIndex]
    }

    var nextLeg: Leg? {
        guard let journey, let progress, progress.legIndex + 1 < journey.legs.count else { return nil }
        return journey.legs[progress.legIndex + 1]
    }

    var arrivalETA: Date? {
        guard let journey else { return nil }
        guard let progress else { return journey.end }
        return NavigationTracker.arrivalETA(journey, progress: progress, onboard: onboard, now: Date())
    }

    /// Cuándo se baja del vehículo actual (ya subido, por la marcha real).
    var legEndETA: Date? {
        guard let leg = currentLeg, let progress else { return currentLeg?.end }
        return NavigationTracker.legEndETA(leg, progress: progress, onboard: onboard, now: Date())
    }

    /// La estación Bizi que importa ahora (la de coger o la de dejar), con su disponibilidad.
    var relevantBiziStop: Stop? {
        guard let model, let leg = currentLeg else { return nil }
        switch progress?.phase {
        case .unlocking: return JourneyStops.biziStation(leg.from, stops: model.stops)
        case .cycling: return JourneyStops.biziStation(leg.to, stops: model.stops)
        case .walking:
            if let next = nextLeg, next.mode == .bizi { return JourneyStops.biziStation(next.from, stops: model.stops) }
            return nil
        default: return nil
        }
    }

    var bikeSince: Date? {
        guard let onboard, onboard.mode == .bizi, onboard.legIndex == progress?.legIndex else { return nil }
        return onboard.since
    }

    var title: String {
        guard let leg = currentLeg else { return "" }
        let line = leg.line ?? ""
        let towards = leg.headsign ?? leg.to.name
        switch progress?.phase ?? .walking {
        case .arrived: return String(localized: "nav.arrived")
        case .walking: return String(localized: "nav.walk_to \(leg.to.name.isEmpty ? destinationName : leg.to.name)")
        case .unlocking: return String(localized: "nav.unlock \(leg.from.name)")
        case .cycling: return String(localized: "nav.cycle_to \(leg.to.name)")
        case .waiting:
            return leg.mode == .tram ? String(localized: "nav.wait_tram \(line) \(towards)") : String(localized: "nav.wait_bus \(line) \(towards)")
        case .riding:
            return leg.mode == .tram ? String(localized: "nav.riding_tram \(line) \(towards)") : String(localized: "nav.riding_bus \(line) \(towards)")
        }
    }

    var detail: String {
        guard let leg = currentLeg, let progress else { return "" }
        let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
        switch progress.phase {
        case .arrived:
            return String(localized: "nav.arrived_detail \(destinationName)")
        case .walking, .cycling:
            var parts: [String] = []
            if let meters = progress.metersToLegEnd { parts.append(String(localized: "nav.remaining \(formatDistance(meters))")) }
            if let eta = arrivalETA { parts.append(String(localized: "nav.arrive_at \(eta.formatted(timeFormat))")) }
            return parts.joined(separator: " · ")
        case .unlocking:
            return arrivalETA.map { String(localized: "nav.arrive_at \($0.formatted(timeFormat))") } ?? ""
        case .waiting:
            if let departures, let first = departures.first {
                let then = departures.dropFirst().first
                let live: String
                if first == 0 {
                    live = String(localized: "nav.departure_now")
                } else if let then {
                    live = String(localized: "nav.departure_then \(first) \(then)")
                } else {
                    live = String(localized: "nav.departure_in \(first)")
                }
                return String(localized: "nav.wait_live \(leg.from.name) \(live)")
            }
            return String(localized: "nav.wait_detail \(leg.from.name) \(leg.start.formatted(timeFormat))")
        case .riding:
            let end = legEndETA ?? leg.end
            return String(localized: "nav.riding_detail_at \(leg.to.name) \(end.formatted(timeFormat))")
        }
    }

    var symbol: String {
        guard let leg = currentLeg else { return "flag.checkered" }
        if progress?.phase == .arrived { return "flag.checkered" }
        switch leg.mode {
        case .walk, .other: return "figure.walk"
        case .bizi: return "bicycle"
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        }
    }

    /// "Luego: …" para la Live Activity.
    private var nextDescription: String? {
        guard let next = nextLeg, progress?.phase != .arrived else { return nil }
        let line = next.line ?? ""
        let towards = next.headsign ?? next.to.name
        switch next.mode {
        case .walk, .other:
            return String(localized: "live.nav.then_walk \(next.to.name.isEmpty ? destinationName : next.to.name)")
        case .bizi:
            return String(localized: "live.nav.then_bizi \(next.from.name)")
        case .bus:
            return String(localized: "live.nav.then_bus \(line) \(towards)")
        case .tram:
            return String(localized: "live.nav.then_tram \(line) \(towards)")
        }
    }

    // MARK: Live Activity

    private func activityState() -> NavActivityAttributes.ContentState? {
        guard let leg = currentLeg else { return nil }
        var chip: String?
        if let progress, progress.phase == .riding, progress.stopsLeft > 0 {
            chip = String(localized: "nav.chip_stops \(progress.stopsLeft)")
        } else if let first = departures?.first {
            chip = first == 0 ? String(localized: "nav.chip_now") : String(localized: "nav.chip_minutes \(first)")
        }
        let now = Date()
        var fraction = 1.0
        if let journey, journey.end > journey.start {
            let end = arrivalETA ?? journey.end
            fraction = min(max(now.timeIntervalSince(journey.start) / max(end.timeIntervalSince(journey.start), 60), 0), 1)
        }
        return NavActivityAttributes.ContentState(
            symbol: symbol, mode: leg.mode.rawValue, title: title, detail: detail,
            line: leg.mode.isTransit ? leg.line : nil, chip: chip,
            arrival: arrivalETA ?? now, bikeSince: bikeSince,
            bikeMinutes: bikeSince.map { Int(now.timeIntervalSince($0) / 60) },
            next: nextDescription,
            progress: progress?.phase == .arrived ? 1 : (fraction * 20).rounded() / 20,
            arrived: progress?.phase == .arrived
        )
    }

    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let state = activityState() else { return }
        for running in Activity<NavActivityAttributes>.activities {
            Task { await running.end(nil, dismissalPolicy: .immediate) }
        }
        activity = try? Activity.request(
            attributes: NavActivityAttributes(destination: destinationName),
            content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(600)),
            pushType: nil
        )
        lastActivityState = state
    }

    private func updateActivity() {
        guard let activity, let state = activityState(), state != lastActivityState else { return }
        lastActivityState = state
        Task { await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))) }
    }
}
