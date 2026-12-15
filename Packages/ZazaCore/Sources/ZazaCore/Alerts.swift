// Port a Swift de es.zazamoving.core.alerts (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// De dónde sale un aviso.
public enum AlertSource: String, Codable, Sendable, CaseIterable {
    /// Paneles de las paradas del tranvía (API municipal, en directo).
    case tram = "TRAM"
    /// "Alteraciones del servicio" de Avanza: desvíos, cortes, manifestaciones.
    case bus = "BUS"
}

/// Un aviso de servicio: una incidencia del tranvía o un desvío de bus.
public struct ServiceAlert: Identifiable, Hashable, Codable, Sendable {
    /// Único y estable entre lecturas: sirve para saber cuáles ya se han visto.
    public var id: String
    public var source: AlertSource
    public var title: String
    public var body: String
    /// Líneas afectadas, si el texto las nombra ("32", "Ci1", "L1").
    public var lines: [String]
    public var url: String?
    public var publishedAt: Date?
    /// Paradas donde se ve el aviso (tranvía), por nombre.
    public var stops: [String]

    public init(id: String, source: AlertSource, title: String, body: String, lines: [String] = [], url: String? = nil, publishedAt: Date? = nil, stops: [String] = []) {
        self.id = id
        self.source = source
        self.title = title
        self.body = body
        self.lines = lines
        self.url = url
        self.publishedAt = publishedAt
        self.stops = stops
    }
}

/// Los avisos leídos de cada fuente y cuándo se leyeron. Se guarda entero en disco: al abrir la app
/// se ven al momento, sin esperar a la red (el RSS de Avanza tarda más de 10 s).
public struct AlertsSnapshot: Codable, Equatable, Sendable {
    public var alerts: [ServiceAlert]
    public var fetchedAt: [String: Date]

    public init(alerts: [ServiceAlert] = [], fetchedAt: [String: Date] = [:]) {
        self.alerts = alerts
        self.fetchedAt = fetchedAt
    }

    public func of(_ source: AlertSource) -> [ServiceAlert] { alerts.filter { $0.source == source } }
    public func fetched(_ source: AlertSource) -> Date? { fetchedAt[source.rawValue] }

    public func replacing(_ source: AlertSource, with fresh: [ServiceAlert], at date: Date) -> AlertsSnapshot {
        var copy = self
        copy.alerts = alerts.filter { $0.source != source } + fresh
        copy.fetchedAt[source.rawValue] = date
        return copy
    }
}

/// Qué avisos enseñar, y dónde.
public enum Alerts {
    private static let day: TimeInterval = 24 * 60 * 60
    /// Avanza no pone fecha de fin: una alteración se da por pasada al mes de publicarse.
    public static let busMaxAge = 30 * day
    /// En la ficha de un poste, sólo las recientes.
    public static let busStopMaxAge = 14 * day
    /// Lo que se cuenta como "nuevo" en la pestaña.
    public static let newMaxAge = 3 * day

    /// Las vigentes, en el orden en que se enseñan: tranvía y bus (más recientes antes).
    public static func active(_ snapshot: AlertsSnapshot, now: Date) -> [ServiceAlert] {
        let tram = snapshot.of(.tram)
        let bus = snapshot.of(.bus)
            .filter { isRecent($0, now, busMaxAge) }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return tram + bus
    }

    /// Los avisos que tocan a una parada: los del tranvía o los de sus líneas de bus.
    public static func forStop(_ stop: Stop, active: [ServiceAlert], now: Date) -> [ServiceAlert] {
        active.filter { alert in
            switch alert.source {
            case .tram: return stop.mode == .tram
            case .bus: return stop.mode == .bus && !stop.isRural && affects(alert, lines: stop.lines) && isRecent(alert, now, busStopMaxAge)
            }
        }
    }

    public static func affects(_ alert: ServiceAlert, lines: [String]) -> Bool {
        alert.lines.contains { line in lines.contains { $0.caseInsensitiveCompare(line) == .orderedSame } }
    }

    /// Los que merecen la marca de "nuevo" en la pestaña.
    public static func worthNotifying(_ active: [ServiceAlert], now: Date) -> [ServiceAlert] {
        active.filter { $0.source == .tram || isRecent($0, now, newMaxAge) }
    }

    static func isRecent(_ alert: ServiceAlert, _ now: Date, _ maxAge: TimeInterval) -> Bool {
        guard let published = alert.publishedAt else { return true }
        return now.timeIntervalSince(published) <= maxAge
    }
}

/// Limpieza de textos de avisos: HTML a texto plano y líneas de bus nombradas.
public enum AlertText {
    private static let namedEntities: [(String, String)] = [
        ("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
        ("&aacute;", "á"), ("&eacute;", "é"), ("&iacute;", "í"), ("&oacute;", "ó"), ("&uacute;", "ú"),
        ("&Aacute;", "Á"), ("&Eacute;", "É"), ("&Iacute;", "Í"), ("&Oacute;", "Ó"), ("&Uacute;", "Ú"),
        ("&ntilde;", "ñ"), ("&Ntilde;", "Ñ"), ("&uuml;", "ü"), ("&ordm;", "º"), ("&ordf;", "ª"),
        ("&hellip;", "…"), ("&ndash;", "–"), ("&mdash;", "—"), ("&laquo;", "«"), ("&raquo;", "»"),
        ("&amp;", "&"),
    ]

    /// HTML a texto: párrafos y viñetas en líneas, sin etiquetas ni entidades.
    public static func fromHtml(_ html: String) -> String {
        var text = Rx.replace(#"<\s*(br|/p|/li|/h\d|/div|/tr)\b[^>]*>"#, in: html, with: "\n", ignoreCase: true)
        text = Rx.replace(#"<\s*li\b[^>]*>"#, in: text, with: "\n• ", ignoreCase: true)
        text = decodeEntities(Rx.replace("<[^>]*>", in: text, with: ""))
        let lines = text.components(separatedBy: "\n").map {
            Rx.replace("[ \\t\\u00A0]+", in: $0, with: " ").trimmingCharacters(in: .whitespaces)
        }
        return Rx.replace(#"\n\s*\n+"#, in: lines.joined(separator: "\n"), with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeEntities(_ text: String) -> String {
        var result = text
        for match in Rx.all(Rx.make("&#(x?)([0-9a-fA-F]+);"), in: result).reversed() {
            let radix = match[1].isEmpty ? 10 : 16
            if let code = UInt32(match[2], radix: radix), let scalar = UnicodeScalar(code) {
                result = result.replacingOccurrences(of: match[0], with: String(Character(scalar)))
            }
        }
        for (entity, value) in namedEntities { result = result.replacingOccurrences(of: entity, with: value) }
        return result
    }

    /// Un nombre de línea: 21–60, 101–605, N1–N7, C1, C4, Ci1–Ci4, CE, CEM.
    private static let token = #"(?:[Cc][Ii]\d|[CNcn]\d{1,2}|\d{2,3}|CEM|CE)\b"#
    private static let lineList = Rx.make(
        #"(?:\b[lL][íiÍI][nN][eE][aA][sS]?(?:\s+[aA][fF][eE][cC][tT][aA][dD][aA][sS]?)?|\bL\.)\s*:?\s*"#
            + "((?:\(token))(?:\\s*(?:,|\\by\\b|\\be\\b|/)\\s*(?:\(token)))*)"
    )
    private static let single = Rx.make(token)

    /// Líneas que nombra un texto, en orden y sin repetir. Con `knownLines`, sólo se aceptan ésas.
    public static func lines(_ text: String, knownLines: Set<String> = []) -> [String] {
        var found: [String] = []
        for match in Rx.all(lineList, in: text) {
            for token in Rx.all(single, in: match[1]) {
                let line = normalizeLine(token[0])
                if !found.contains(line) { found.append(line) }
            }
        }
        guard !knownLines.isEmpty else { return found }
        var byKey: [String: String] = [:]
        for line in knownLines { byKey[line.uppercased()] = line }
        return found.compactMap { byKey[$0.uppercased()] }
    }

    private static func normalizeLine(_ token: String) -> String {
        if token.allSatisfy(\.isNumber) {
            let trimmed = token.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
        if token.lowercased().hasPrefix("ci") { return "Ci" + token.dropFirst(2) }
        return token.uppercased()
    }
}

/// "Alteraciones del servicio" de Avanza: el RSS de esa categoría de su web (WordPress).
public enum AvanzaAlertsParser {
    public static let feedURL = "https://zaragoza.avanzagrupo.com/category/alteraciones-del-servicio/feed/"

    public static func parse(_ xml: String, knownLines: Set<String> = []) -> Outcome<[ServiceAlert]> {
        guard xml.contains("<rss") || xml.contains("<channel") else {
            return .failure(.malformedResponse("el RSS de Avanza no es RSS"))
        }
        let alerts: [ServiceAlert] = Rx.all(Rx.make("<item>(.*?)</item>", dotAll: true), in: xml).compactMap { match in
            let item = match[1]
            let link = tag(item, "link")?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let title = tag(item, "title").map({ AlertText.decodeEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }),
                  !title.isEmpty else { return nil }
            let html = tag(item, "content:encoded") ?? tag(item, "description") ?? ""
            let body = Rx.replace(#"\s*La entrada .{0,200}? apareció primero en .*$"#, in: AlertText.fromHtml(html), with: "", dotAll: true)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let guid = tag(item, "guid")?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ServiceAlert(
                id: "bus:" + (guid ?? link ?? title),
                source: .bus,
                title: title,
                body: body,
                lines: AlertText.lines("\(title)\n\(body)", knownLines: knownLines),
                url: link,
                publishedAt: tag(item, "pubDate").flatMap(parseRFC1123)
            )
        }
        return .success(alerts)
    }

    private static func tag(_ item: String, _ name: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        guard let raw = Rx.first(Rx.make("<\(escaped)(?:\\s[^>]*)?>(.*?)</\(escaped)>", dotAll: true), in: item)?[1] else { return nil }
        return Rx.replace(#"<!\[CDATA\[(.*?)]]>"#, in: raw, with: "$1", dotAll: true)
    }

    static func parseRFC1123(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Incidencias del tranvía: los mensajes de los paneles de parada que no empiezan por "." (los que
/// sí, son textos fijos de publicidad y teléfono). Un mismo mensaje en varias paradas se junta.
public enum TramAlertsParser {
    public static func parse(_ body: String) -> Outcome<[ServiceAlert]> {
        guard let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let result = root["result"] as? [[String: Any]] else {
            return .failure(.malformedResponse("listado del tranvía sin resultados"))
        }
        var order: [String] = []
        var stopsByMessage: [String: [String]] = [:]
        for stop in result {
            let title = ZaragozaParser.prettifyUpperCase(stop["title"] as? String ?? "")
            for raw in stop["mensajes"] as? [String] ?? [] {
                let message = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !message.isEmpty, !message.hasPrefix(".") else { continue }
                if stopsByMessage[message] == nil { order.append(message) }
                stopsByMessage[message, default: []].append(title)
            }
        }
        return .success(order.map { message in
            var seen = Set<String>()
            let stops = (stopsByMessage[message] ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
            return ServiceAlert(
                id: "tram:" + stableHash(message),
                source: .tram,
                title: sentenceCase(message),
                body: "",
                lines: ["L1"],
                url: "https://www.tranviasdezaragoza.es/incidencias/",
                stops: stops
            )
        })
    }

    /// Los paneles escriben en mayúsculas: "SERVICIO INTERRUMPIDO" → "Servicio interrumpido".
    static func sentenceCase(_ text: String) -> String {
        if text.contains(where: \.isLowercase) { return text }
        let lower = text.lowercased()
        let capitalised = lower.prefix(1).uppercased() + lower.dropFirst()
        var result = capitalised
        let ns = capitalised as NSString
        let regex = Rx.make(#"\b(l1|tr)\b"#)
        for match in regex.matches(in: capitalised, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: match.range).uppercased()
            result = (result as NSString).replacingCharacters(in: match.range, with: word)
        }
        return result
    }

    /// Id estable entre ejecuciones (el `hashValue` de Swift cambia en cada arranque).
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
