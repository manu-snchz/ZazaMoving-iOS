import Foundation

/// Feed GBFS oficial de Bizi (el del operador). Sus `station_id` son los ids del portal del
/// Ayuntamiento, así que favoritos y caché valen igual con las dos fuentes. Es la fuente principal;
/// el portal queda de respaldo.
public enum BiziGbfs {
    private static let base = "https://zaragoza.publicbikesystem.net/customer/gbfs/v2/es"
    public static let stationInformation = "\(base)/station_information"
    public static let stationStatus = "\(base)/station_status"

    struct InformationDto: Decodable {
        var data: InformationData?
    }
    struct InformationData: Decodable { var stations: [InfoStation]? }
    struct InfoStation: Decodable {
        var stationId: String?
        var name: String?
        var lat: Double?
        var lon: Double?
    }

    struct StatusDto: Decodable { var data: StatusData? }
    struct StatusData: Decodable { var stations: [StatusStation]? }
    struct StatusStation: Decodable {
        var stationId: String?
        var numBikesAvailable: Int?
        var numDocksAvailable: Int?
        var status: String?
        var isInstalled: Bool?
        var isRenting: Bool?
        var isReturning: Bool?
        var lastReported: Int?
    }

    private static func decode<T: Decodable>(_ body: String, as type: T.Type) -> T? {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let data = body.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(T.self, from: data)
    }

    /// Une la información fija (nombre, sitio) con el estado de cada estación.
    public static func parse(information: String, status: String) -> Outcome<[Stop]> {
        guard let info = decode(information, as: InformationDto.self) else { return malformed("station_information") }
        guard let live = decode(status, as: StatusDto.self) else { return malformed("station_status") }
        var byId: [String: StatusStation] = [:]
        for station in live.data?.stations ?? [] {
            if let id = station.stationId { byId[id] = station }
        }
        var stops: [Stop] = []
        for station in info.data?.stations ?? [] {
            guard let id = station.stationId, !id.isEmpty, let state = byId[id] else { continue }
            let lat = station.lat ?? 0, lon = station.lon ?? 0
            if lat == 0 || lon == 0 { continue }
            let (number, name) = ZaragozaParser.splitBiziTitle(station.name ?? "")
            let inService = (state.isInstalled ?? true) && (state.isRenting ?? true) && (state.isReturning ?? true)
                && (state.status ?? "IN_SERVICE").caseInsensitiveCompare("IN_SERVICE") == .orderedSame
            let reported = (state.lastReported ?? 0) > 0
                ? LocalTime.format(Date(timeIntervalSince1970: TimeInterval(state.lastReported ?? 0)))
                : nil
            stops.append(Stop(
                key: StopKey(mode: .bizi, apiId: id),
                name: name,
                position: Coordinates(latitude: lat, longitude: lon),
                number: number,
                bizi: BiziStatus(
                    bikesAvailable: state.numBikesAvailable ?? 0,
                    docksAvailable: state.numDocksAvailable ?? 0,
                    inService: inService,
                    lastUpdated: reported
                )
            ))
        }
        return stops.isEmpty ? malformed("sin estaciones") : .success(stops)
    }

    private static func malformed(_ detail: String) -> Outcome<[Stop]> {
        .failure(.malformedResponse("GBFS Bizi: \(detail)"))
    }
}
