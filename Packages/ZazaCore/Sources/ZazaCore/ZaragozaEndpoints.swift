import Foundation

/// Direcciones de la API de datos abiertos del Ayuntamiento de Zaragoza y de las webs de los operadores.
///
/// Los listados están paginados con `rows` y `start`; el servidor no devuelve más de `maxRows`
/// filas por petición. Con `fl` se piden sólo los campos que se usan.
public enum ZaragozaEndpoints {
    public static let base = "https://www.zaragoza.es/sede/servicio/urbanismo-infraestructuras"
    public static let maxRows = 500

    private static let biziFields = "id,title,address,estado,bicisDisponibles,anclajesDisponibles,geometry,lastUpdated"
    private static let busFields = "id,title,geometry"

    public static func biziStations(start: Int = 0) -> String {
        "\(base)/estacion-bicicleta.json?rows=\(maxRows)&start=\(start)&fl=\(biziFields)"
    }

    public static func busStops(start: Int = 0) -> String {
        "\(base)/transporte-urbano/poste-autobus.json?rows=\(maxRows)&start=\(start)&fl=\(busFields)"
    }

    /// Tiempos de llegada de un poste. `apiId` es el id completo: `tuzsa-688`.
    public static func busStopArrivals(_ apiId: String) -> String {
        "\(base)/transporte-urbano/poste-autobus/\(apiId).json"
    }

    /// Todas las paradas del tranvía con sus tiempos y los mensajes de sus paneles (~4 KB).
    public static func tramStops(start: Int = 0) -> String {
        "\(base)/transporte-urbano/parada-tranvia.json?rows=\(maxRows)&start=\(start)"
    }

    public static func tramStop(_ id: String) -> String {
        "\(base)/transporte-urbano/parada-tranvia/\(id).json"
    }

    /// Página de Avanza con los tiempos de un poste.
    public static func avanzaArrivals(stopNumber: String) -> String {
        "https://zaragoza-pasobus.avanzagrupo.com/frm_esquemaparadatime.php?poste=\(stopNumber)"
    }
}
