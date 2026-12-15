import Foundation

/// Una parada con su distancia al usuario, si se conoce.
public struct RankedStop: Hashable, Sendable {
    public let stop: Stop
    public let distanceMeters: Double?
}

/// Índice de búsqueda: quitar tildes de ~1 400 nombres es lo caro, así que se hace una vez por lista.
/// Filtra y ordena paradas por texto (nombre, número de poste/estación o línea) y por cercanía.
public struct StopSearchIndex: Sendable {
    private struct Entry: Sendable {
        let stop: Stop
        let name: String
        let words: [String]
        let number: String?
        let lines: [String]
    }

    private let entries: [Entry]

    public init(stops: [Stop]) {
        entries = stops.map { stop in
            let name = TextNormalizer.normalize(stop.name)
            return Entry(
                stop: stop,
                name: name,
                words: name.split(separator: " ").map(String.init),
                number: stop.mode == .tram ? nil : stop.number,
                lines: stop.lines.map(TextNormalizer.normalize)
            )
        }
    }

    public func search(
        query: String, modes: Set<TransportMode>, from: Coordinates?, limit: Int = .max
    ) -> [RankedStop] {
        let terms = TextNormalizer.normalize(query).split(separator: " ").map(String.init)
        let candidates = entries.filter { modes.contains($0.stop.mode) }

        if terms.isEmpty {
            return candidates
                .map { RankedStop(stop: $0.stop, distanceMeters: from?.distance(to: $0.stop.position)) }
                .sorted { Self.byDistanceThenName($0.distanceMeters, $0.stop.name, $1.distanceMeters, $1.stop.name) }
                .prefix(limit).map { $0 }
        }

        var scored: [(stop: Stop, score: Int, distance: Double?)] = []
        for entry in candidates {
            guard let score = Self.score(entry, terms) else { continue }
            scored.append((entry.stop, score, from?.distance(to: entry.stop.position)))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return Self.byDistanceThenName(lhs.distance, lhs.stop.name, rhs.distance, rhs.stop.name)
        }
        return scored.prefix(limit).map { RankedStop(stop: $0.stop, distanceMeters: $0.distance) }
    }

    private static func byDistanceThenName(_ ld: Double?, _ ln: String, _ rd: Double?, _ rn: String) -> Bool {
        let l = ld ?? .greatestFiniteMagnitude, r = rd ?? .greatestFiniteMagnitude
        return l != r ? l < r : ln < rn
    }

    /// `nil` si algún término no casa. Más puntos cuanto más exacta: número exacto > línea exacta >
    /// inicio de palabra > subcadena.
    private static func score(_ entry: Entry, _ terms: [String]) -> Int? {
        var total = 0
        for term in terms {
            if let number = entry.number, term == number {
                total += 100
            } else if entry.lines.contains(term) {
                total += 60
            } else if entry.words.contains(where: { $0.hasPrefix(term) }) {
                total += 20
            } else if entry.name.contains(term) {
                total += 5
            } else if let number = entry.number, number.hasPrefix(term) {
                total += 3
            } else {
                return nil
            }
        }
        return total
    }
}
