// Port a Swift de es.zazamoving.core.geo (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Un rectángulo geográfico.
public struct GeoBounds: Hashable, Codable, Sendable {
    public let north: Double
    public let east: Double
    public let south: Double
    public let west: Double

    public init(north: Double, east: Double, south: Double, west: Double) {
        self.north = north
        self.east = east
        self.south = south
        self.west = west
    }

    public func contains(_ point: Coordinates) -> Bool {
        point.latitude >= south && point.latitude <= north && point.longitude >= west && point.longitude <= east
    }

    /// Lo que cubren las teselas del mapa: Zaragoza y su área. Fuera no hay ni Bizi ni bus urbano.
    public static let zaragoza = GeoBounds(north: 41.714955, east: -0.786982, south: 41.581231, west: -0.998425)
}

/// Decodifica una polilínea en el formato de Google, que es el que devuelve MOTIS.
/// `precision` es el número de decimales (5 de Google y de la red de bus, 6 en la API v2+ de MOTIS).
public enum Polyline {
    public static func decode(_ encoded: String, precision: Int) -> [Coordinates] {
        let factor = pow(10.0, Double(precision))
        let bytes = Array(encoded.utf8)
        var points: [Coordinates] = []
        points.reserveCapacity(bytes.count / 4)
        var index = 0
        var lat = 0
        var lon = 0
        while index < bytes.count {
            guard let dLat = next(bytes, &index), let dLon = next(bytes, &index) else { break }
            lat += dLat
            lon += dLon
            points.append(Coordinates(latitude: Double(lat) / factor, longitude: Double(lon) / factor))
        }
        return points
    }

    /// Codifica (para guardar trazados y en los tests).
    public static func encode(_ points: [Coordinates], precision: Int) -> String {
        let factor = pow(10.0, Double(precision))
        var out = ""
        var lastLat = 0
        var lastLon = 0
        for point in points {
            let lat = Int((point.latitude * factor).rounded())
            let lon = Int((point.longitude * factor).rounded())
            append(lat - lastLat, to: &out)
            append(lon - lastLon, to: &out)
            lastLat = lat
            lastLon = lon
        }
        return out
    }

    private static func append(_ value: Int, to out: inout String) {
        var v = value < 0 ? ~(value << 1) : value << 1
        while v >= 0x20 {
            out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63)))
            v >>= 5
        }
        out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
    }

    /// Lee un valor con signo; `nil` si el texto se acaba a medias.
    private static func next(_ bytes: [UInt8], _ index: inout Int) -> Int? {
        var result = 0
        var shift = 0
        while index < bytes.count {
            let b = Int(bytes[index]) - 63
            index += 1
            result |= (b & 0x1f) << shift
            shift += 5
            if b < 0x20 {
                return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
            }
        }
        return nil
    }
}

/// Dónde cae un punto respecto a un trazado.
public struct Projection: Sendable, Equatable {
    /// Distancia del punto al trazado, en metros.
    public var offsetMeters: Double
    /// Metros recorridos por el trazado hasta el pie del punto.
    public var alongMeters: Double
    /// Longitud total del trazado.
    public var lengthMeters: Double
    /// El punto del trazado más cercano.
    public var nearest: Coordinates
    /// Índice del tramo (entre `index` e `index + 1`) donde cae.
    public var index: Int

    public var remainingMeters: Double { max(lengthMeters - alongMeters, 0) }
}

/// Proyección de un punto sobre una polilínea, con una aproximación plana local:
/// en una ciudad el error es de centímetros.
public enum PolylineProjection {
    private static let metersPerDegree = 111_320.0

    public static func project(_ shape: [Coordinates], _ point: Coordinates) -> Projection? {
        guard let first = shape.first else { return nil }
        if shape.count == 1 {
            let d = first.distance(to: point)
            return Projection(offsetMeters: d, alongMeters: 0, lengthMeters: 0, nearest: first, index: 0)
        }
        let kx = metersPerDegree * cos(point.latitude * .pi / 180)
        let ky = metersPerDegree
        func x(_ c: Coordinates) -> Double { (c.longitude - point.longitude) * kx }
        func y(_ c: Coordinates) -> Double { (c.latitude - point.latitude) * ky }

        var best: Projection?
        var walked = 0.0
        for i in 0..<(shape.count - 1) {
            let a = shape[i]
            let b = shape[i + 1]
            let ax = x(a)
            let ay = y(a)
            let dx = x(b) - ax
            let dy = y(b) - ay
            let segment = hypot(dx, dy)
            let t = segment == 0 ? 0 : min(max((-ax * dx - ay * dy) / (segment * segment), 0), 1)
            let px = ax + t * dx
            let py = ay + t * dy
            let offset = hypot(px, py)
            if best == nil || offset < best!.offsetMeters {
                let nearest = Coordinates(latitude: point.latitude + py / ky, longitude: point.longitude + px / kx)
                best = Projection(offsetMeters: offset, alongMeters: walked + t * segment, lengthMeters: 0, nearest: nearest, index: i)
            }
            walked += segment
        }
        best?.lengthMeters = walked
        return best
    }

    /// Longitud de una polilínea en metros.
    public static func length(_ shape: [Coordinates]) -> Double {
        guard shape.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(shape.count - 1) { total += shape[i].distance(to: shape[i + 1]) }
        return total
    }

    /// El trazado hasta `alongMeters` (para recortar una ruta al desviarla).
    public static func cut(_ shape: [Coordinates], _ alongMeters: Double) -> [Coordinates] {
        guard shape.count >= 2 else { return shape }
        var out = [shape[0]]
        var walked = 0.0
        for i in 0..<(shape.count - 1) {
            let a = shape[i]
            let b = shape[i + 1]
            let segment = a.distance(to: b)
            if walked + segment >= alongMeters {
                let t = segment == 0 ? 0 : (alongMeters - walked) / segment
                out.append(Coordinates(
                    latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: a.longitude + (b.longitude - a.longitude) * t
                ))
                return out
            }
            out.append(b)
            walked += segment
        }
        return out
    }

    /// El trazado desde `alongMeters` hasta el final.
    public static func rest(_ shape: [Coordinates], from alongMeters: Double) -> [Coordinates] {
        guard shape.count >= 2 else { return shape }
        let total = length(shape)
        return Array(cut(shape.reversed(), max(total - alongMeters, 0)).reversed())
    }
}
