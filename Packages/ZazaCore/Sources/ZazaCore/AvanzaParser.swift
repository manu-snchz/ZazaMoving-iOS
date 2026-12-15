import Foundation

/// Página de tiempos de Avanza (`frm_esquemaparadatime.php?poste=N`): HTML con filas
/// `<td class="digital">` de línea, destino, minutos y accesibilidad.
public enum AvanzaParser {
    private static let row = Rx.make(#"<tr[^>]*>(.*?)</tr>"#, dotAll: true, ignoreCase: true)
    private static let cell = Rx.make(#"<td[^>]*class="digital"[^>]*>(.*?)</td>"#, dotAll: true, ignoreCase: true)
    private static let tag = Rx.make(#"<[^>]*>"#)
    private static let spaces = Rx.make(#"\s+"#)

    public static func parse(apiId: String, html: String) -> Outcome<StopArrivals> {
        if html.range(of: "POSTE", options: .caseInsensitive) == nil && !html.contains("digital") {
            return .failure(.malformedResponse("la página de Avanza no tiene la tabla esperada"))
        }
        var arrivals: [Arrival] = []
        for rowGroups in Rx.all(row, in: html) {
            let cells = Rx.all(cell, in: rowGroups[1]).map { $0[1] }
            guard cells.count >= 3 else { continue }
            let line = stripTags(cells[0])
            guard !line.isEmpty else { continue }
            arrivals.append(Arrival(
                line: line,
                destination: ZaragozaParser.cleanDestination(stripTags(cells[1])),
                estimate: ArrivalText.parse(stripTags(cells[2])),
                accessible: cells.count > 3 ? cells[3].range(of: "Accesible", options: .caseInsensitive) != nil : nil
            ))
        }
        return .success(StopArrivals(key: StopKey(mode: .bus, apiId: apiId), arrivals: arrivals, source: .avanzaWeb))
    }

    private static func stripTags(_ text: String) -> String {
        let range = NSRange(location: 0, length: (text as NSString).length)
        var result = tag.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
        result = result.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
        let collapsed = spaces.stringByReplacingMatches(
            in: result, options: [], range: NSRange(location: 0, length: (result as NSString).length), withTemplate: " "
        )
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Avanza declara `charset=iso-8859-1` pero sirve UTF-8 con BOM. Se intenta UTF-8 estricto y, si falla, Latin-1.
    public static func decode(_ bytes: Data) -> String {
        var data = bytes
        if data.count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            data = data.dropFirst(3)
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
}
