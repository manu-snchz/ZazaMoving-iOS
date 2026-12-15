import Foundation

/// Horario del tranvía en Transitous (GTFS, sin tiempo real), respaldo del Ayuntamiento.
/// Mismos andenes y sentidos, con cuatro cifras: 101 → `es-Tranvía-de-Zaragoza_0101`.
public enum TramSchedule {

    /// Un paso previsto: a qué hora y hacia dónde.
    public struct Departure: Hashable, Sendable {
        public var at: Date
        public var line: String
        public var destination: String

        public init(at: Date, line: String, destination: String) {
            self.at = at
            self.line = line
            self.destination = destination
        }
    }

    private static let base = "https://api.transitous.org/api/v5/stoptimes"
    private static let stopPrefix = "es-Tranvía-de-Zaragoza_"

    /// Más allá, un paso previsto ya no ayuda en una lista de "próximos".
    public static let horizonMinutes = 90

    public static func stopId(_ apiId: String) -> String {
        let padded = String(repeating: "0", count: max(0, 4 - apiId.count)) + apiId
        return stopPrefix + padded
    }

    public static func url(apiId: String, count: Int) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = stopId(apiId).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return "\(base)?stopId=\(encoded)&n=\(count)"
    }

    struct StopTimesDto: Decodable { var stopTimes: [StopTimeDto]? }
    struct StopTimeDto: Decodable {
        var place: PlaceDto?
        var headsign: String?
        var routeLongName: String?
        var cancelled: Bool?
        var tripCancelled: Bool?
    }
    struct PlaceDto: Decodable {
        var stopId: String?
        var arrival: String?
        var departure: String?
    }

    /// Los pasos de la respuesta, por andén (número del Ayuntamiento, sin ceros delante).
    /// Transitous a veces trae también el andén de enfrente: se aprovechan los dos.
    public static func parse(_ body: String) -> Outcome<[String: [Departure]]> {
        guard let data = body.data(using: .utf8),
              let dto = try? JSONDecoder().decode(StopTimesDto.self, from: data) else {
            return .failure(.malformedResponse("stoptimes"))
        }
        var result: [String: [Departure]] = [:]
        for time in dto.stopTimes ?? [] {
            if time.cancelled == true || time.tripCancelled == true { continue }
            guard let rawId = time.place?.stopId, rawId.hasPrefix(stopPrefix) else { continue }
            var apiId = String(rawId.dropFirst(stopPrefix.count))
            while apiId.hasPrefix("0") { apiId.removeFirst() }
            guard !apiId.isEmpty,
                  let stamp = time.place?.departure ?? time.place?.arrival,
                  let at = parseInstant(stamp) else { continue }
            let departure = Departure(
                at: at,
                line: lineName(time.routeLongName),
                destination: ZaragozaParser.prettifyUpperCase(time.headsign ?? "")
            )
            result[apiId, default: []].append(departure)
        }
        return .success(result.mapValues { $0.sorted { $0.at < $1.at } })
    }

    private static func parseInstant(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    private static let lineRx = Rx.make(#"\bL\d+\b"#)

    /// "Tranvía L1 Valdespartera - …" → "L1" (como lo llama el Ayuntamiento).
    private static func lineName(_ longName: String?) -> String {
        guard let longName, let groups = Rx.first(lineRx, in: longName) else { return "L1" }
        return groups[0]
    }

    /// Los pasos desde `now` como llegadas de la parada, en minutos, marcadas como horario.
    public static func arrivals(apiId: String, departures: [Departure], now: Date, limit: Int = 4) -> StopArrivals {
        var upcoming: [Arrival] = []
        for departure in departures {
            let seconds = Int(departure.at.timeIntervalSince(now).rounded(.down))
            if seconds < 0 { continue }
            let minutes = (seconds + 59) / 60
            if minutes > horizonMinutes { continue }
            upcoming.append(Arrival(
                line: departure.line,
                destination: departure.destination,
                estimate: minutes <= 0 ? .atStop : .inMinutes(minutes)
            ))
            if upcoming.count == limit { break }
        }
        return StopArrivals(
            key: StopKey(mode: .tram, apiId: apiId), arrivals: upcoming, source: .transitousSchedule
        )
    }
}
