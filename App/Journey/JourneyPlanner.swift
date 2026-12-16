import Foundation
import Observation
import ZazaCore

/// Un extremo de la búsqueda de rutas.
enum Endpoint: Hashable {
    case myLocation
    case point(MapPoint)

    var titleKey: String? {
        if case .myLocation = self { return "search.my_location" }
        return nil
    }

    var name: String {
        switch self {
        case .myLocation: return String(localized: "search.my_location")
        case .point(let point): return point.name
        }
    }
}

/// "Cómo llegar": origen, destino, hora y las rutas encontradas.
@MainActor
@Observable
final class JourneyPlanner {
    @ObservationIgnored weak var model: AppModel?

    var origin: Endpoint? = .myLocation
    var destination: Endpoint?
    /// `nil` = salir ahora.
    var departure: Date?
    private(set) var filter: JourneyFilter = .all

    func setFilter(_ value: JourneyFilter) {
        filter = value
        if let selected, !visibleJourneys.contains(selected) { self.selected = nil }
        if selected == nil, let first = visibleJourneys.first { preview(first) }
    }

    private(set) var journeys: [Journey] = []
    private(set) var loading = false
    private(set) var finished = false
    private(set) var error: DataError?
    private(set) var problem: Problem?
    /// La ruta que se ve en el mapa.
    var selected: Journey?
    /// La ruta abierta en detalle en el panel (con el botón "Iniciar").
    private(set) var detail: Journey?

    func openDetail(_ journey: Journey) {
        preview(journey)
        detail = journey
    }

    func closeDetail() { detail = nil }

    enum Problem: Equatable {
        case needDestination, needLocation, samePlace
    }

    @ObservationIgnored private var planTask: Task<Void, Never>?

    var visibleJourneys: [Journey] { JourneyRanking.filter(journeys, filter) }

    func count(for filter: JourneyFilter) -> Int { JourneyRanking.filter(journeys, filter).count }

    func swap() {
        let previous = origin
        origin = destination
        destination = previous
        planIfReady()
    }

    func coordinate(of endpoint: Endpoint?) -> Coordinates? {
        switch endpoint {
        case .myLocation: return model?.location.coordinate
        case .point(let point): return point.position
        case nil: return nil
        }
    }

    func planIfReady() {
        planTask?.cancel()
        journeys = []
        selected = nil
        detail = nil
        error = nil
        finished = false
        guard destination != nil else {
            problem = .needDestination
            loading = false
            return
        }
        guard let from = coordinate(of: origin ?? .myLocation), let to = coordinate(of: destination) else {
            problem = .needLocation
            loading = false
            model?.location.request()
            return
        }
        if from.distance(to: to) < 40 {
            problem = .samePlace
            loading = false
            return
        }
        problem = nil
        loading = true
        focusEndpoints()
        let departure = departure
        let options = AppSettings.planOptions
        guard let service = model?.journeyService else { return }
        planTask = Task { [weak self] in
            for await update in service.plan(from: from, to: to, departure: departure, options: options) {
                guard let self, !Task.isCancelled else { return }
                self.journeys = update.journeys
                self.finished = update.finished
                self.error = update.error
                // La primera opción se ve en el mapa en cuanto llega (antes había que tocarla).
                if self.selected == nil, let first = self.visibleJourneys.first { self.preview(first) }
                if update.finished { self.loading = false }
            }
            self?.loading = false
        }
    }

    func cancel() {
        planTask?.cancel()
        loading = false
    }

    /// Lo que hay que encuadrar en el mapa para ver la ruta elegida.
    func preview(_ journey: Journey) {
        guard selected != journey else { return }
        selected = journey
        model?.focus = FocusRequest(fitting: journey.legs.flatMap(\.path))
    }

    /// Lo que se ve en el mapa antes de tener rutas: origen y destino.
    func focusEndpoints() {
        let points = [coordinate(of: origin ?? .myLocation), coordinate(of: destination)].compactMap { $0 }
        if points.count == 2 {
            model?.focus = FocusRequest(fitting: points)
        } else if let only = points.first {
            model?.focus = FocusRequest(coordinate: only, zoom: 15.5)
        }
    }

    /// Salir a otra hora: `nil` = ahora.
    func setDeparture(_ date: Date?) {
        departure = date
        planIfReady()
    }

    /// Precalienta la red de bus, las calles y la conexión con Transitous.
    func warmUp() {
        guard let service = model?.journeyService else { return }
        Task.detached(priority: .utility) { await service.warmUp() }
    }

    var destinationName: String {
        switch destination {
        case .point(let point): return point.name
        default: return ""
        }
    }

    var usesEstimatedBus: Bool { visibleJourneys.contains { $0.legs.contains { $0.mode == .bus && $0.estimated } } }
}
