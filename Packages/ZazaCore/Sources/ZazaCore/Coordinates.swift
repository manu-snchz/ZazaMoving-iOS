import Foundation

/// Un punto WGS84. La API de Zaragoza da GeoJSON, es decir `[lon, lat]`.
public struct Coordinates: Hashable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Plaza del Pilar: encuadre por defecto del mapa.
    public static let zaragozaCentre = Coordinates(latitude: 41.6563, longitude: -0.8780)

    public static func fromGeoJson(_ coordinates: [Double]) -> Coordinates? {
        coordinates.count >= 2 ? Coordinates(latitude: coordinates[1], longitude: coordinates[0]) : nil
    }

    /// Distancia de gran círculo en metros (haversine).
    public func distance(to other: Coordinates) -> Double {
        let earthRadius = 6_371_008.8
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = pow(sin(dLat / 2), 2)
            + cos(latitude * .pi / 180) * cos(other.latitude * .pi / 180) * pow(sin(dLon / 2), 2)
        return 2 * earthRadius * asin(sqrt(a))
    }
}
