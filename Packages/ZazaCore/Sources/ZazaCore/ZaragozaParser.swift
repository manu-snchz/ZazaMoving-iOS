import Foundation

/// Una página de un listado paginado. `rows` es cuántas filas trajo el servidor, contando las descartadas.
public struct Page<T: Sendable>: Sendable {
    public var items: [T]
    public var start: Int
    public var totalCount: Int
    public var rows: Int

    public init(items: [T], start: Int, totalCount: Int, rows: Int) {
        self.items = items
        self.start = start
        self.totalCount = totalCount
        self.rows = rows
    }

    /// Índice de la siguiente página, o `nil` si ésta era la última.
    public func nextStart() -> Int? {
        let next = start + rows
        return rows > 0 && next < totalCount ? next : nil
    }
}

// MARK: - DTOs (todo opcional: el portal cambia sin avisar)

/// Un entero que puede llegar como número, número con decimales o texto ("4"); nunca hace fallar la lectura.
struct FlexInt: Decodable {
    var value: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = Int(double)
        } else if let text = try? container.decode(String.self) {
            value = Int(text.trimmingCharacters(in: .whitespaces))
        } else {
            value = nil
        }
    }
}

/// Un texto que puede llegar como número ("279" o 279).
struct FlexString: Decodable {
    var value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            value = text
        } else if let int = try? container.decode(Int.self) {
            value = String(int)
        } else if let double = try? container.decode(Double.self) {
            value = String(Int(double))
        } else {
            value = nil
        }
    }
}

/// Un elemento de una lista que, si está mal formado, queda en `nil` sin tumbar la lista entera.
struct Lossy<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct PageDto<T: Decodable>: Decodable {
    var totalCount: FlexInt?
    var start: FlexInt?
    var result: [Lossy<T>]?
}

struct GeometryDto: Decodable { var coordinates: [Double]? }

struct BiziStationDto: Decodable {
    var id: FlexString?
    var title: String?
    var address: String?
    var estado: String?
    var bicisDisponibles: FlexInt?
    var anclajesDisponibles: FlexInt?
    var geometry: GeometryDto?
    var lastUpdated: String?
}

struct BusStopDto: Decodable {
    var id: FlexString?
    var title: String?
    var geometry: GeometryDto?
    var destinos: [BusDestinationDto]?
}

/// Un número, un texto o nada: los tiempos llegan como "5 minutos." pero podrían llegar como número.
enum FlexValue: Decodable {
    case int(Int)
    case text(String)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .int(Int(value))
        } else if let value = try? container.decode(String.self) {
            self = .text(value)
        } else {
            self = .null
        }
    }
}

struct BusDestinationDto: Decodable {
    var linea: String?
    var destino: String?
    var primero: FlexValue?
    var segundo: FlexValue?
}

struct TramStopDto: Decodable {
    var id: FlexString?
    var title: String?
    var geometry: GeometryDto?
    var mensajes: [String]?
    var destinos: [TramDestinationDto]?
    var lastUpdated: String?
}

struct TramDestinationDto: Decodable {
    var linea: String?
    var destino: String?
    var minutos: FlexInt?
}

// MARK: - Parser

/// Convierte las respuestas JSON del portal en el modelo de dominio. Una entrada sin id o sin
/// coordenadas se descarta sin invalidar la página.
public enum ZaragozaParser {

    public static func parseBiziStations(_ body: String) -> Outcome<Page<Stop>> {
        parsePage(body, BiziStationDto.self) { dto in
            guard let id = dto.id?.value,
                  let position = dto.geometry?.coordinates.flatMap(Coordinates.fromGeoJson) else { return nil }
            let (number, name) = splitBiziTitle(dto.title ?? dto.address ?? id)
            return Stop(
                key: StopKey(mode: .bizi, apiId: id),
                name: name,
                position: position,
                number: number,
                bizi: BiziStatus(
                    bikesAvailable: dto.bicisDisponibles?.value ?? 0,
                    docksAvailable: dto.anclajesDisponibles?.value ?? 0,
                    inService: (dto.estado ?? "").caseInsensitiveCompare("IN_SERVICE") == .orderedSame,
                    lastUpdated: dto.lastUpdated
                )
            )
        }
    }

    public static func parseBusStops(_ body: String) -> Outcome<Page<Stop>> {
        parsePage(body, BusStopDto.self) { dto in
            guard let id = dto.id?.value,
                  let position = dto.geometry?.coordinates.flatMap(Coordinates.fromGeoJson) else { return nil }
            let title = BusStopTitle.parse(dto.title ?? "")
            let number = title.number ?? String(id.split(separator: "-").last ?? Substring(id))
            return Stop(
                key: StopKey(mode: .bus, apiId: id),
                name: title.name.isEmpty ? "Poste \(number)" : title.name,
                position: position,
                lines: title.lines,
                number: number
            )
        }
    }

    public static func parseTramStops(_ body: String) -> Outcome<Page<Stop>> {
        parsePage(body, TramStopDto.self) { dto in
            guard let id = dto.id?.value,
                  let position = dto.geometry?.coordinates.flatMap(Coordinates.fromGeoJson) else { return nil }
            var lines: [String] = []
            for destination in dto.destinos ?? [] {
                let line = (destination.linea ?? "").trimmingCharacters(in: .whitespaces)
                if !line.isEmpty && !lines.contains(line) { lines.append(line) }
            }
            return Stop(
                key: StopKey(mode: .tram, apiId: id),
                name: prettifyUpperCase(dto.title ?? id),
                position: position,
                lines: lines.isEmpty ? ["L1"] : lines
            )
        }
    }

    /// Detalle de un poste de autobús con sus tiempos (`poste-autobus/tuzsa-688.json`).
    public static func parseBusArrivals(apiId: String, body: String) -> Outcome<StopArrivals> {
        parseObject(body, BusStopDto.self) { dto in
            var arrivals: [Arrival] = []
            for destination in dto.destinos ?? [] {
                let line = (destination.linea ?? "").trimmingCharacters(in: .whitespaces)
                let to = cleanDestination(destination.destino)
                for value in [destination.primero, destination.segundo] {
                    if let value, let estimate = estimate(of: value) {
                        arrivals.append(Arrival(line: line, destination: to, estimate: estimate))
                    }
                }
            }
            return StopArrivals(key: StopKey(mode: .bus, apiId: apiId), arrivals: arrivals, source: .cityApi)
        }
    }

    /// Detalle de una parada de tranvía: sus próximos tranvías y avisos.
    public static func parseTramArrivals(apiId: String, body: String) -> Outcome<StopArrivals> {
        parseObject(body, TramStopDto.self) { dto in tramArrivals(apiId: apiId, dto: dto) }
    }

    /// Todas las paradas del tranvía con sus tiempos, del listado: una petición de ~4 KB.
    public static func parseTramBoard(_ body: String) -> Outcome<[StopArrivals]> {
        parsePage(body, TramStopDto.self) { dto in dto.id?.value.map { tramArrivals(apiId: $0, dto: dto) } }
            .map(\.items)
    }

    private static func tramArrivals(apiId: String, dto: TramStopDto) -> StopArrivals {
        let arrivals = (dto.destinos ?? []).map { destination -> Arrival in
            let estimate: ArrivalEstimate
            if let minutes = destination.minutos?.value {
                estimate = minutes <= 0 ? .atStop : .inMinutes(minutes)
            } else {
                estimate = .noEstimate("")
            }
            let line = (destination.linea ?? "").trimmingCharacters(in: .whitespaces)
            return Arrival(
                line: line.isEmpty ? "L1" : line,
                destination: prettifyUpperCase(destination.destino ?? ""),
                estimate: estimate
            )
        }
        // Los que empiezan por "." son fijos (código QR, teléfono): no son avisos.
        let messages = (dto.mensajes ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix(".") }
        return StopArrivals(
            key: StopKey(mode: .tram, apiId: apiId),
            arrivals: arrivals,
            messages: messages,
            source: .cityApi,
            updatedAt: dto.lastUpdated.flatMap { LocalTime.parse($0.trimmingCharacters(in: .whitespaces)) }
        )
    }

    // MARK: - Helpers

    private static func parsePage<D: Decodable, T: Sendable>(
        _ body: String, _ type: D.Type, convert: (D) -> T?
    ) -> Outcome<Page<T>> {
        parseObject(body, PageDto<D>.self) { page in
            let rows = page.result ?? []
            let items = rows.compactMap { $0.value.flatMap(convert) }
            return Page(
                items: items,
                start: page.start?.value ?? 0,
                totalCount: page.totalCount?.value ?? items.count,
                rows: rows.count
            )
        }
    }

    private static func parseObject<D: Decodable, T>(
        _ body: String, _ type: D.Type, convert: (D) -> T
    ) -> Outcome<T> {
        guard let data = body.data(using: .utf8) else {
            return .failure(.malformedResponse("texto no UTF-8"))
        }
        if let error = upstreamError(in: data) { return .failure(error) }
        do {
            return .success(convert(try JSONDecoder().decode(D.self, from: data)))
        } catch {
            return .failure(.malformedResponse(String(describing: error)))
        }
    }

    /// El portal responde 200 con `{"status":400,"mensaje":"..."}` cuando no consigue hablar con Avanza.
    private static func upstreamError(in data: Data) -> DataError? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = (root["status"] as? NSNumber)?.intValue,
              !(200...299).contains(status) else { return nil }
        let message = (root["mensaje"] as? String) ?? ""
        return .upstreamUnavailable("status=\(status) \(message)".trimmingCharacters(in: .whitespaces))
    }

    private static func estimate(of value: FlexValue) -> ArrivalEstimate? {
        switch value {
        case .int(let minutes): return .inMinutes(minutes)
        case .text(let text): return text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : ArrivalText.parse(text)
        case .null: return nil
        }
    }

    private static let biziNumber = Rx.make(#"^\s*(\d+)\s*-\s*(.*)$"#)

    /// `"193- Pza. La Ermita"` → `("193", "Pza. La Ermita")`.
    public static func splitBiziTitle(_ title: String) -> (number: String?, name: String) {
        guard let groups = Rx.first(biziNumber, in: title) else {
            return (nil, title.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (groups[1], groups[2].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Avanza termina los destinos con coma: "FUENTE JUNQUERA,".
    static func cleanDestination(_ raw: String?) -> String {
        var text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, last == "," || last == "." { text.removeLast() }
        return prettifyUpperCase(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static let minorWords: Set<String> = ["de", "del", "la", "las", "los", "el", "y", "a", "en"]
    private static let lineCode = Rx.make(#"^[a-z]?\d+[a-z]?$"#)

    /// "AVENIDA DE LA ACADEMIA" → "Avenida de la Academia". Deja intacto lo que ya trae minúsculas.
    public static func prettifyUpperCase(_ text: String) -> String {
        if text.contains(where: { $0.isLowercase }) { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(separator: " ").map(String.init)
        return words.enumerated().map { index, word -> String in
            if Rx.matches(lineCode, word) { return word.uppercased() } // L1, N4, 23
            if index > 0 && minorWords.contains(word) { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}

/// Horas locales de Zaragoza sin zona, como las da la API (`2026-11-28T19:06:09`).
enum LocalTime {
    static let zone = TimeZone(identifier: "Europe/Madrid") ?? .current

    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }

    static func parse(_ text: String) -> Date? {
        // Se recorta lo que sobre (fracciones de segundo, zona) tras los 19 primeros caracteres.
        formatter().date(from: String(text.prefix(19)))
    }

    static func format(_ date: Date) -> String { formatter().string(from: date) }
}

struct BusStopTitle {
    var number: String?
    var name: String
    var lines: [String]

    private static let numberRx = Rx.make(#"^\s*\((\d+)\)\s*"#)
    private static let linesRx = Rx.make(#"\s*L[íi]neas?\s*:\s*(.*)$"#, ignoreCase: true)

    /// `(688) P. Reyes De Aragón N.º 24 Líneas: 58` → número, nombre y líneas.
    static func parse(_ title: String) -> BusStopTitle {
        var rest = title as NSString
        var number: String?
        if let match = numberRx.firstMatch(in: title, range: NSRange(location: 0, length: rest.length)) {
            number = rest.substring(with: match.range(at: 1))
            rest = rest.substring(from: match.range.location + match.range.length) as NSString
        }
        var lines: [String] = []
        let restString = rest as String
        if let match = linesRx.firstMatch(in: restString, range: NSRange(location: 0, length: rest.length)) {
            lines = rest.substring(with: match.range(at: 1))
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            rest = rest.substring(to: match.range.location) as NSString
        }
        return BusStopTitle(number: number, name: (rest as String).trimmingCharacters(in: .whitespacesAndNewlines), lines: lines)
    }
}
