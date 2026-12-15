// Port a Swift de es.zazamoving.core.journey.Motis (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Planificador MOTIS 2 de Transitous (transitous.org): GTFS del tranvía más el GBFS de Bizi, con
/// rutas a pie y en bici por OpenStreetMap. Se hacen varias consultas y se unen (transporte
/// público, sólo tranvía y con Bizi), para que siempre aparezcan las familias de opciones.
///
/// Autobuses: sólo se aceptan los tramos del GTFS urbano (Avanza Zaragoza); los de ALSA o los
/// regionales paran en Zaragoza pero no sirven para moverse por la ciudad.
public enum Motis {
    static let base = "https://api.transitous.org/api/v6/plan"
    /// Para abrir la conexión antes de la primera búsqueda.
    public static let warmUpURL = "https://api.transitous.org/"
    static let urbanBusFeed = "es-Transporte-urbano-de-Zaragoza_"

    public enum Query: CaseIterable, Sendable { case transit, tram, bizi }

    public static func planURL(
        from: Coordinates, to: Coordinates, departure: Date?, query: Query, options: PlanOptions = PlanOptions()
    ) -> String {
        var params = [
            "fromPlace=\(from.latitude),\(from.longitude)",
            "toPlace=\(to.latitude),\(to.longitude)",
        ]
        if let departure { params.append("time=\(isoFormatter().string(from: departure))") }
        params.append("numItineraries=5")
        params.append("language=es")
        if let speed = options.pace.metersPerSecond { params.append("pedestrianSpeed=\(speed)") }
        if options.accessible { params.append("pedestrianProfile=WHEELCHAIR") }
        switch query {
        case .transit:
            params += ["directModes=WALK", "preTransitModes=WALK", "postTransitModes=WALK"]
        case .tram:
            params += ["directModes=WALK", "preTransitModes=WALK", "postTransitModes=WALK", "transitModes=TRAM"]
        case .bizi:
            params += [
                "directModes=RENTAL", "preTransitModes=WALK,RENTAL", "postTransitModes=WALK,RENTAL",
                // Hasta 20 min de bici para llegar a la parada: Zaragoza es llana.
                "maxPreTransitTime=1200", "maxPostTransitTime=1200", "maxDirectTime=3600",
            ]
        }
        return base + "?" + params.joined(separator: "&")
    }

    public static func parsePlan(_ body: String) -> Outcome<[Journey]> {
        let plan: PlanDto
        do {
            plan = try JSONDecoder().decode(PlanDto.self, from: Data(body.utf8))
        } catch {
            return .failure(.malformedResponse("motis: \(error)"))
        }
        let itineraries = (plan.direct ?? []) + (plan.itineraries ?? [])
        let journeys = itineraries
            .filter { itinerary in (itinerary.legs ?? []).allSatisfy(isAllowedBus) }
            .compactMap(journey)
        return .success(journeys)
    }

    /// Un tramo que no es de bus siempre vale; uno de bus, sólo si es urbano.
    private static func isAllowedBus(_ leg: LegDto) -> Bool {
        let mode = leg.mode ?? ""
        guard mode == "BUS" || mode == "COACH" else { return true }
        if (leg.from?.stopId ?? "").hasPrefix(urbanBusFeed) { return true }
        return (leg.agencyName ?? "").lowercased().hasPrefix("avanza zaragoza")
    }

    private static func journey(_ itinerary: ItineraryDto) -> Journey? {
        let raw = itinerary.legs ?? []
        let parsed = raw.compactMap(leg)
        guard !parsed.isEmpty, parsed.count == raw.count else { return nil }
        // Tramos a pie de 0 m (p. ej. dejar la bici y entrar en la parada) no dicen nada.
        let meaningful = parsed.filter { !($0.mode == .walk && $0.duration < 30 && ($0.distanceMeters ?? 0) < 30) }
        return Journey(legs: meaningful.isEmpty ? parsed : meaningful)
    }

    private static func leg(_ dto: LegDto) -> Leg? {
        guard let start = parseDate(dto.startTime), let end = parseDate(dto.endTime) else { return nil }
        let mode: LegMode
        switch dto.mode ?? "" {
        case "WALK": mode = .walk
        case "RENTAL", "BIKE": mode = .bizi
        case "BUS", "COACH": mode = .bus
        case "TRAM": mode = .tram
        default: mode = .other
        }
        let stops = (dto.intermediateStops ?? []).map(place)
        return Leg(
            mode: mode,
            from: place(dto.from ?? PlaceDto()),
            to: place(dto.to ?? PlaceDto()),
            start: start,
            end: end,
            distanceMeters: dto.distance,
            line: lineName(mode, dto.routeShortName),
            headsign: dto.headsign,
            intermediateStops: stops.count,
            realTime: dto.realTime ?? false,
            shape: dto.legGeometry.map { Polyline.decode($0.points ?? "", precision: $0.precision ?? 6) } ?? [],
            stops: stops
        )
    }

    /// El GTFS del tranvía llama "TRA" a la única línea; en la calle es la L1.
    private static func lineName(_ mode: LegMode, _ shortName: String?) -> String? {
        switch mode {
        case .walk, .bizi: return nil
        case .tram:
            guard let shortName, !shortName.trimmingCharacters(in: .whitespaces).isEmpty, shortName != "TRA" else { return "L1" }
            return shortName
        default:
            guard let shortName, !shortName.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return shortName
        }
    }

    private static func place(_ dto: PlaceDto) -> LegPlace {
        let raw = dto.name ?? ""
        let label = (raw == "START" || raw == "END") ? "" : raw
        // Las estaciones Bizi del GBFS se llaman como en el portal: "105-Dr. Horno: Sacramento".
        let split = ZaragozaParser.splitBiziTitle(label)
        return LegPlace(
            name: split.name.isEmpty ? label : split.name,
            position: Coordinates(latitude: dto.lat ?? 0, longitude: dto.lon ?? 0),
            biziNumber: split.number
        )
    }

    static func isoFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let date = isoFormatter().date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    // MARK: DTO

    struct PlanDto: Decodable {
        var direct: [ItineraryDto]?
        var itineraries: [ItineraryDto]?
    }

    struct ItineraryDto: Decodable {
        var legs: [LegDto]?
    }

    struct LegDto: Decodable {
        var mode: String?
        var from: PlaceDto?
        var to: PlaceDto?
        var startTime: String?
        var endTime: String?
        var distance: Double?
        var routeShortName: String?
        var agencyName: String?
        var headsign: String?
        var realTime: Bool?
        var intermediateStops: [PlaceDto]?
        var legGeometry: PolylineDto?
    }

    struct PlaceDto: Decodable {
        var name: String?
        var stopId: String?
        var lat: Double?
        var lon: Double?
    }

    struct PolylineDto: Decodable {
        var points: String?
        var precision: Int?
    }
}
