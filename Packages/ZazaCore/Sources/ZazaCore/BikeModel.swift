// Port a Swift de es.zazamoving.core.bike.BikeModel (ZazaMoving, GPL-3.0-or-later).
// Modelo de bici de CoMaps / Organic Maps (libs/routing_common/bicycle_model.cpp y
// libs/routing/edge_estimator.cpp, Apache-2.0; ver Resources/licences/NOTICE-CoMaps.txt).
import Foundation

/// Cada vía tiene dos velocidades: la de "preferencia" (weight), que decide por dónde ir, y la real
/// (eta), que da la hora. El carril bici tiene la preferencia más alta (21) y una avenida la más baja
/// (10), aunque en realidad vayan igual de rápido: por eso la ruta busca el carril bici.
public enum BikeModel {
    /// km/h de preferencia y reales, dentro de ciudad.
    public struct Speed: Sendable, Equatable {
        public let weight: Double
        public let eta: Double
    }

    private static let speeds: [String: Speed] = [
        "trunk": Speed(weight: 7.0, eta: 17.0),
        "trunk_link": Speed(weight: 6.0, eta: 17.0),
        "primary": Speed(weight: 10.0, eta: 17.0),
        "primary_link": Speed(weight: 8.0, eta: 17.0),
        "secondary": Speed(weight: 13.0, eta: 17.0),
        "secondary_link": Speed(weight: 11.0, eta: 17.0),
        "tertiary": Speed(weight: 14.0, eta: 17.0),
        "tertiary_link": Speed(weight: 13.0, eta: 17.0),
        "unclassified": Speed(weight: 13.0, eta: 17.0),
        "residential": Speed(weight: 12.0, eta: 14.0),
        "service": Speed(weight: 13.0, eta: 15.0),
        "road": Speed(weight: 11.0, eta: 15.0),
        "track": Speed(weight: 8.0, eta: 12.0),
        "path": Speed(weight: 6.0, eta: 10.0),
        "bridleway": Speed(weight: 4.0, eta: 10.0),
        "cycleway": Speed(weight: 21.0, eta: 18.0),
        "living_street": Speed(weight: 12.0, eta: 10.0),
        "steps": Speed(weight: 1.0, eta: 1.0),
        "pedestrian": Speed(weight: 8.0, eta: 10.0),
        "footway": Speed(weight: 2.0, eta: 4.0),
        "pier": Speed(weight: 8.0, eta: 10.0),
    ]

    /// España (NoTrunk): ni autovías ni sus enlaces; bridleway tampoco.
    private static let forbidden: Set<String> = ["trunk", "trunk_link", "bridleway"]
    /// bicycle=yes, carril en la calzada…: 0,9 × carril bici.
    private static let yesBicycle = Speed(weight: 21.0 * 0.9, eta: 18.0 * 0.9)
    private static let unpavedByDefault: Set<String> = ["track", "path", "bridleway"]
    private static let unknownSurface = 0
    private static let pavedGood = 1
    private static let pavedBad = 2
    /// Factor por firme; se queda el menor.
    private static let surfaceFactor: [Double] = [1.0, 1.0, 0.8, 0.9, 0.3]
    private static let noCyclewayFactor = 0.95
    private static let untaggedTrailWeight = 0.6

    /// La preferencia más alta posible, para la estimación de A*.
    public static let maxWeightKmh = 21.0

    /// Velocidad en una vía, o `nil` si en bici no se puede ir por ella.
    public static func speed(highway: String, flags: Int, surface: Int) -> Speed? {
        if forbidden.contains(highway) || flags & StreetGraph.privateAccess != 0 { return nil }
        guard var speed = speeds[highway] else { return nil }
        // En una pista o senda sin asfaltar, bicycle=yes sólo dice que se puede ir en bici.
        let unpavedTrail = unpavedByDefault.contains(highway) && surface != pavedGood && surface != pavedBad
        if flags & StreetGraph.yesBicycle != 0 && !unpavedTrail {
            speed = Speed(weight: max(speed.weight, yesBicycle.weight), eta: max(speed.eta, yesBicycle.eta))
        }
        var factor = surface >= 0 && surface < surfaceFactor.count ? surfaceFactor[surface] : 1.0
        // Una pista sin firme etiquetado es, en la práctica, de tierra: sólo si no hay otra cosa.
        let weightFactor = unpavedTrail && surface == unknownSurface ? untaggedTrailWeight : 1.0
        if flags & StreetGraph.noCycleway != 0 { factor = min(factor, noCyclewayFactor) }
        return Speed(weight: speed.weight * factor * weightFactor, eta: speed.eta * factor)
    }

    /// Sentido único para bici.
    public static func isOneWay(flags: Int) -> Bool {
        if flags & StreetGraph.onedirBicycle != 0 { return true }
        if flags & StreetGraph.bidirBicycle != 0 { return false }
        return flags & StreetGraph.oneWay != 0
    }

    private static let defaultTurnPenalty = 0.0728

    /// Segundos por grado al girar de una vía a otra (kTurnPenaltyMatrix, VehicleType::Bicycle).
    private static let turnPenalties: [String: Double] = [
        "LIVING_STREET>LIVING_STREET": 0.07,
        "LIVING_STREET>PRIMARY": 0.09,
        "LIVING_STREET>PRIMARY_LINK": 0.09,
        "LIVING_STREET>RESIDENTIAL": 0.07,
        "LIVING_STREET>SECONDARY": 0.08,
        "LIVING_STREET>SECONDARY_LINK": 0.08,
        "LIVING_STREET>SERVICE": 0.07,
        "LIVING_STREET>TERTIARY": 0.07,
        "LIVING_STREET>TERTIARY_LINK": 0.07,
        "LIVING_STREET>TRUNK": 0.09,
        "LIVING_STREET>TRUNK_LINK": 0.09,
        "LIVING_STREET>UNCLASSIFIED": 0.07,
        "PRIMARY>LIVING_STREET": 0.11,
        "PRIMARY>PRIMARY": 0.06,
        "PRIMARY>PRIMARY_LINK": 0.06,
        "PRIMARY>RESIDENTIAL": 0.1,
        "PRIMARY>SECONDARY": 0.07,
        "PRIMARY>SECONDARY_LINK": 0.07,
        "PRIMARY>SERVICE": 0.1,
        "PRIMARY>TERTIARY": 0.08,
        "PRIMARY>TERTIARY_LINK": 0.07,
        "PRIMARY>TRUNK": 0.04,
        "PRIMARY>TRUNK_LINK": 0.04,
        "PRIMARY>UNCLASSIFIED": 0.1,
        "PRIMARY_LINK>LIVING_STREET": 0.1,
        "PRIMARY_LINK>PRIMARY": 0.06,
        "PRIMARY_LINK>PRIMARY_LINK": 0.06,
        "PRIMARY_LINK>RESIDENTIAL": 0.1,
        "PRIMARY_LINK>SECONDARY": 0.06,
        "PRIMARY_LINK>SECONDARY_LINK": 0.06,
        "PRIMARY_LINK>SERVICE": 0.09,
        "PRIMARY_LINK>TERTIARY": 0.08,
        "PRIMARY_LINK>TERTIARY_LINK": 0.08,
        "PRIMARY_LINK>TRUNK": 0.07,
        "PRIMARY_LINK>TRUNK_LINK": 0.07,
        "PRIMARY_LINK>UNCLASSIFIED": 0.1,
        "RESIDENTIAL>LIVING_STREET": 0.07,
        "RESIDENTIAL>PRIMARY": 0.09,
        "RESIDENTIAL>PRIMARY_LINK": 0.09,
        "RESIDENTIAL>RESIDENTIAL": 0.08,
        "RESIDENTIAL>SECONDARY": 0.08,
        "RESIDENTIAL>SECONDARY_LINK": 0.08,
        "RESIDENTIAL>SERVICE": 0.07,
        "RESIDENTIAL>TERTIARY": 0.07,
        "RESIDENTIAL>TERTIARY_LINK": 0.07,
        "RESIDENTIAL>TRUNK": 0.09,
        "RESIDENTIAL>TRUNK_LINK": 0.09,
        "RESIDENTIAL>UNCLASSIFIED": 0.07,
        "SECONDARY>LIVING_STREET": 0.1,
        "SECONDARY>PRIMARY": 0.07,
        "SECONDARY>PRIMARY_LINK": 0.07,
        "SECONDARY>RESIDENTIAL": 0.1,
        "SECONDARY>SECONDARY": 0.08,
        "SECONDARY>SECONDARY_LINK": 0.08,
        "SECONDARY>SERVICE": 0.08,
        "SECONDARY>TERTIARY": 0.07,
        "SECONDARY>TERTIARY_LINK": 0.07,
        "SECONDARY>TRUNK": 0.07,
        "SECONDARY>TRUNK_LINK": 0.06,
        "SECONDARY>UNCLASSIFIED": 0.08,
        "SECONDARY_LINK>LIVING_STREET": 0.07,
        "SECONDARY_LINK>PRIMARY": 0.07,
        "SECONDARY_LINK>PRIMARY_LINK": 0.07,
        "SECONDARY_LINK>RESIDENTIAL": 0.07,
        "SECONDARY_LINK>SECONDARY": 0.05,
        "SECONDARY_LINK>SECONDARY_LINK": 0.05,
        "SECONDARY_LINK>SERVICE": 0.06,
        "SECONDARY_LINK>TERTIARY": 0.05,
        "SECONDARY_LINK>TERTIARY_LINK": 0.05,
        "SECONDARY_LINK>TRUNK": 0.08,
        "SECONDARY_LINK>TRUNK_LINK": 0.08,
        "SECONDARY_LINK>UNCLASSIFIED": 0.06,
        "SERVICE>LIVING_STREET": 0.07,
        "SERVICE>PRIMARY": 0.09,
        "SERVICE>PRIMARY_LINK": 0.09,
        "SERVICE>RESIDENTIAL": 0.07,
        "SERVICE>SECONDARY": 0.07,
        "SERVICE>SECONDARY_LINK": 0.07,
        "SERVICE>SERVICE": 0.07,
        "SERVICE>TERTIARY": 0.07,
        "SERVICE>TERTIARY_LINK": 0.07,
        "SERVICE>TRUNK": 0.07,
        "SERVICE>TRUNK_LINK": 0.07,
        "SERVICE>UNCLASSIFIED": 0.07,
        "TERTIARY>LIVING_STREET": 0.08,
        "TERTIARY>PRIMARY": 0.07,
        "TERTIARY>PRIMARY_LINK": 0.07,
        "TERTIARY>RESIDENTIAL": 0.08,
        "TERTIARY>SECONDARY": 0.07,
        "TERTIARY>SECONDARY_LINK": 0.07,
        "TERTIARY>SERVICE": 0.07,
        "TERTIARY>TERTIARY": 0.07,
        "TERTIARY>TERTIARY_LINK": 0.07,
        "TERTIARY>TRUNK": 0.07,
        "TERTIARY>TRUNK_LINK": 0.07,
        "TERTIARY>UNCLASSIFIED": 0.08,
        "TERTIARY_LINK>LIVING_STREET": 0.07,
        "TERTIARY_LINK>PRIMARY": 0.07,
        "TERTIARY_LINK>PRIMARY_LINK": 0.07,
        "TERTIARY_LINK>RESIDENTIAL": 0.07,
        "TERTIARY_LINK>SECONDARY": 0.07,
        "TERTIARY_LINK>SECONDARY_LINK": 0.07,
        "TERTIARY_LINK>SERVICE": 0.07,
        "TERTIARY_LINK>TERTIARY": 0.07,
        "TERTIARY_LINK>TERTIARY_LINK": 0.07,
        "TERTIARY_LINK>TRUNK": 0.07,
        "TERTIARY_LINK>TRUNK_LINK": 0.07,
        "TERTIARY_LINK>UNCLASSIFIED": 0.07,
        "TRUNK>LIVING_STREET": 0.1,
        "TRUNK>PRIMARY": 0.05,
        "TRUNK>PRIMARY_LINK": 0.03,
        "TRUNK>RESIDENTIAL": 0.09,
        "TRUNK>SECONDARY": 0.08,
        "TRUNK>SECONDARY_LINK": 0.08,
        "TRUNK>SERVICE": 0.08,
        "TRUNK>TERTIARY": 0.08,
        "TRUNK>TERTIARY_LINK": 0.08,
        "TRUNK>TRUNK": 0.01,
        "TRUNK>TRUNK_LINK": 0.01,
        "TRUNK>UNCLASSIFIED": 0.08,
        "TRUNK_LINK>LIVING_STREET": 0.11,
        "TRUNK_LINK>PRIMARY": 0.04,
        "TRUNK_LINK>PRIMARY_LINK": 0.04,
        "TRUNK_LINK>RESIDENTIAL": 0.1,
        "TRUNK_LINK>SECONDARY": 0.04,
        "TRUNK_LINK>SECONDARY_LINK": 0.04,
        "TRUNK_LINK>SERVICE": 0.07,
        "TRUNK_LINK>TERTIARY": 0.06,
        "TRUNK_LINK>TERTIARY_LINK": 0.06,
        "TRUNK_LINK>TRUNK": 0.07,
        "TRUNK_LINK>TRUNK_LINK": 0.02,
        "TRUNK_LINK>UNCLASSIFIED": 0.1,
        "UNCLASSIFIED>LIVING_STREET": 0.07,
        "UNCLASSIFIED>PRIMARY": 0.09,
        "UNCLASSIFIED>PRIMARY_LINK": 0.09,
        "UNCLASSIFIED>RESIDENTIAL": 0.07,
        "UNCLASSIFIED>SECONDARY": 0.08,
        "UNCLASSIFIED>SECONDARY_LINK": 0.08,
        "UNCLASSIFIED>SERVICE": 0.08,
        "UNCLASSIFIED>TERTIARY": 0.07,
        "UNCLASSIFIED>TERTIARY_LINK": 0.07,
        "UNCLASSIFIED>TRUNK": 0.09,
        "UNCLASSIFIED>TRUNK_LINK": 0.09,
        "UNCLASSIFIED>UNCLASSIFIED": 0.08,
    ]

    /// Segundos que cuesta girar `angleDegrees` (positivo = a la izquierda). Girar a la izquierda
    /// cruza el tráfico: cuenta el doble.
    public static func turnPenalty(from fromHighway: String, to toHighway: String, angleDegrees: Double) -> Double {
        let perDegree = turnPenalties["\(fromHighway.uppercased())>\(toHighway.uppercased())"] ?? defaultTurnPenalty
        return abs(angleDegrees) * perDegree * (angleDegrees > 0 ? 2.0 : 1.0)
    }
}
