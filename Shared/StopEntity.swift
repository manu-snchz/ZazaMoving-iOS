import AppIntents
import Foundation
import ZazaCore

// Compartido por la app (atajos de Siri) y el widget (configuración): una parada elegible.

struct StopEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "widget.stop")
    static let defaultQuery = StopEntityQuery()

    /// `StopKey.encode()`.
    var id: String
    var name: String
    var mode: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: Self.symbol(mode)))
    }

    static func symbol(_ mode: String) -> String {
        switch mode {
        case "BIZI": return "bicycle"
        case "BUS": return "bus.fill"
        default: return "tram.fill"
        }
    }

    init(stop: Stop) {
        id = stop.key.encode()
        name = stop.name
        mode = stop.mode.rawValue
    }
}

struct StopEntityQuery: EntityQuery {
    private func favouriteStops() -> [Stop] {
        let storage = SharedStorage()
        let cached = Dictionary(storage.allCachedStops().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return storage.favourites.compactMap { cached[$0] }
    }

    func entities(for identifiers: [String]) async throws -> [StopEntity] {
        let storage = SharedStorage()
        let wanted = Set(identifiers.compactMap(StopKey.decode))
        return storage.allCachedStops().filter { wanted.contains($0.key) }.map(StopEntity.init)
    }

    func suggestedEntities() async throws -> [StopEntity] {
        favouriteStops().map(StopEntity.init)
    }
}

/// Buscar paradas por nombre o número desde Atajos y Siri.
extension StopEntityQuery: EntityStringQuery {
    func entities(matching string: String) async throws -> [StopEntity] {
        let stops = SharedStorage().allCachedStops()
        let index = StopSearchIndex(stops: stops)
        return index.search(query: string, modes: Set(TransportMode.allCases), from: .zaragozaCentre, limit: 20)
            .map { StopEntity(stop: $0.stop) }
    }
}
