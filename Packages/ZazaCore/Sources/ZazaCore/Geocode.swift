// Port a Swift de es.zazamoving.core.geocode (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Un resultado de búsqueda de direcciones: lo que se pinta en la lista.
public struct PlaceResult: Hashable, Codable, Sendable, Identifiable {
    public var name: String
    /// Segunda línea: calle y barrio, p. ej. "Plaza de Roma · Delicias".
    public var detail: String
    public var position: Coordinates
    /// Su elemento en OpenStreetMap ("node/259497568"), para enlazar a su ficha.
    public var osmRef: String?
    /// Tipo de sitio ("Restaurante"), si se sabe.
    public var category: String?

    public init(name: String, detail: String, position: Coordinates, osmRef: String? = nil, category: String? = nil) {
        self.name = name
        self.detail = detail
        self.position = position
        self.osmRef = osmRef
        self.category = category
    }

    public var id: String { osmRef ?? "\(name)@\(position.latitude),\(position.longitude)" }
}

/// Buscador de direcciones Photon (datos de OpenStreetMap), acotado a Zaragoza.
public enum Photon {
    static let base = "https://photon.komoot.io/api/"
    public static let warmUpURL = "https://photon.komoot.io/"
    /// Caja que cubre Zaragoza y su área (Utebo, Cuarte, Villanueva…).
    static let bbox = "-1.05,41.55,-0.75,41.78"

    public static func searchURL(_ query: String, near: Coordinates, limit: Int = 8) -> String {
        base + "?q=" + encode(query) + "&bbox=\(bbox)&lat=\(near.latitude)&lon=\(near.longitude)&limit=\(limit)"
    }

    /// Qué hay en un punto (la calle o el sitio más cercano).
    public static func reverseURL(_ position: Coordinates) -> String {
        "https://photon.komoot.io/reverse?lat=\(position.latitude)&lon=\(position.longitude)&limit=1"
    }

    public static func parse(_ body: String) -> Outcome<[PlaceResult]> {
        let collection: PhotonCollection
        do {
            collection = try JSONDecoder().decode(PhotonCollection.self, from: Data(body.utf8))
        } catch {
            return .failure(.malformedResponse("photon"))
        }
        var seen = Set<String>()
        let results = (collection.features ?? []).compactMap(result).filter { seen.insert("\($0.name)|\($0.detail)").inserted }
        return .success(results)
    }

    private static func result(_ feature: PhotonFeature) -> PlaceResult? {
        guard let position = feature.geometry?.coordinates.flatMap(Coordinates.fromGeoJson) else { return nil }
        let p = feature.properties ?? PhotonProperties()
        let street = [p.street, p.housenumber].compactMap { $0 }.joined(separator: " ")
        let streetOrNil = street.trimmingCharacters(in: .whitespaces).isEmpty ? nil : street
        guard let name = p.name ?? streetOrNil else { return nil }
        let area = p.district ?? p.locality ?? p.city
        var parts: [String] = []
        if let streetOrNil, streetOrNil != name { parts.append(streetOrNil) }
        if let area { parts.append(area) }
        if let city = p.city, city != area, city != "Zaragoza" { parts.append(city) }
        let category = p.osm_value.map { PoiCategory.label(key: p.osm_key ?? "", value: $0) }
        return PlaceResult(
            name: name, detail: parts.joined(separator: " · "), position: position,
            osmRef: Pois.osmRef(type: p.osm_type, id: p.osm_id),
            category: category == "Sitio" ? nil : category
        )
    }

    static func encode(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    struct PhotonCollection: Decodable { var features: [PhotonFeature]? }
    struct PhotonFeature: Decodable {
        var geometry: PhotonGeometry?
        var properties: PhotonProperties?
    }
    struct PhotonGeometry: Decodable { var coordinates: [Double]? }
    struct PhotonProperties: Decodable {
        var name: String?
        var street: String?
        var housenumber: String?
        var district: String?
        var locality: String?
        var city: String?
        var osm_type: String?
        var osm_id: Int64?
        var osm_key: String?
        var osm_value: String?
    }
}

/// Lo que se lee al tocar un sitio (Nominatim, con sus etiquetas de OSM).
public struct PoiDetails: Equatable, Sendable {
    public var openingHours: String?
    public var phone: String?
    public var website: String?
    public var cuisine: String?
    public var wheelchair: Bool?

    public var isEmpty: Bool { openingHours == nil && phone == nil && website == nil && cuisine == nil && wheelchair == nil }
}

public enum Pois {
    /// Las etiquetas de un sitio en Nominatim (una petición, sólo al tocarlo).
    public static func detailsURL(_ osmRef: String) -> String? {
        let parts = osmRef.split(separator: "/")
        guard parts.count == 2 else { return nil }
        let letter: String
        switch parts[0] {
        case "node": letter = "N"
        case "way": letter = "W"
        case "relation": letter = "R"
        default: return nil
        }
        return "https://nominatim.openstreetmap.org/lookup?osm_ids=\(letter)\(parts[1])&format=jsonv2&extratags=1&addressdetails=0"
    }

    public static func parseDetails(_ body: String) -> Outcome<PoiDetails> {
        guard let items = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [[String: Any]] else {
            return .failure(.malformedResponse("nominatim"))
        }
        let tags = items.first?["extratags"] as? [String: Any] ?? [:]
        func tag(_ keys: String...) -> String? {
            for key in keys {
                if let value = (tags[key] as? String)?.trimmingCharacters(in: .whitespaces), !value.isEmpty { return value }
            }
            return nil
        }
        return .success(PoiDetails(
            openingHours: tag("opening_hours"),
            phone: tag("phone", "contact:phone"),
            website: tag("website", "contact:website", "url"),
            cuisine: tag("cuisine"),
            wheelchair: tag("wheelchair").map { $0 == "yes" || $0 == "designated" }
        ))
    }

    /// Búsqueda en Nominatim acotada a Zaragoza: encuentra cosas que Photon ordena mal. Sus normas
    /// no permiten buscar mientras se escribe: sólo al pulsar "Buscar".
    public static func searchURL(_ query: String) -> String {
        "https://nominatim.openstreetmap.org/search?q=" + Photon.encode(query)
            + "&format=jsonv2&limit=10&viewbox=-1.05,41.78,-0.75,41.55&bounded=1"
    }

    public static func parseSearch(_ body: String) -> Outcome<[PlaceResult]> {
        guard let items = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [[String: Any]] else {
            return .failure(.malformedResponse("nominatim"))
        }
        return .success(items.compactMap { item in
            guard let lat = (item["lat"] as? String).flatMap(Double.init),
                  let lon = (item["lon"] as? String).flatMap(Double.init) else { return nil }
            let parts = (item["display_name"] as? String ?? "").components(separatedBy: ", ")
            let given = (item["name"] as? String)?.trimmingCharacters(in: .whitespaces)
            guard let name = (given?.isEmpty == false ? given : nil) ?? parts.first, !name.isEmpty else { return nil }
            let detail = parts.dropFirst().prefix(2).filter { $0 != "Zaragoza" }.joined(separator: " · ")
            var ref: String?
            if let type = item["osm_type"] as? String, let id = (item["osm_id"] as? NSNumber)?.int64Value { ref = "\(type)/\(id)" }
            return PlaceResult(name: name, detail: detail, position: Coordinates(latitude: lat, longitude: lon), osmRef: ref)
        })
    }

    static func osmRef(type: String?, id: Int64?) -> String? {
        guard let id else { return nil }
        switch type {
        case "N": return "node/\(id)"
        case "W": return "way/\(id)"
        case "R": return "relation/\(id)"
        default: return nil
        }
    }

    /// El horario de OSM un poco más legible: "Mo-Fr 09:00-14:00; Sa off" → "L-V 09:00-14:00 · S cerrado".
    public static func readableHours(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: ";", with: " ·")
            .replacingOccurrences(of: "24/7", with: "24 h, todos los días")
        text = Rx.replace(#"\boff\b"#, in: text, with: "cerrado")
        let days = [("Mo", "L"), ("Tu", "M"), ("We", "X"), ("Th", "J"), ("Fr", "V"), ("Sa", "S"), ("Su", "D"), ("PH", "festivos")]
        for (en, es) in days { text = Rx.replace("\\b\(en)\\b", in: text, with: es) }
        return Rx.replace(#"\s+"#, in: text, with: " ").trimmingCharacters(in: .whitespaces)
    }
}

/// Nombre en español del tipo de sitio ("restaurant" → "Restaurante").
public enum PoiCategory {
    private static let names: [String: String] = [
        "restaurant": "Restaurante", "cafe": "Cafetería", "bar": "Bar", "pub": "Pub", "fast_food": "Comida rápida",
        "ice_cream": "Heladería", "pharmacy": "Farmacia", "bank": "Banco", "atm": "Cajero", "post_office": "Correos",
        "library": "Biblioteca", "cinema": "Cine", "theatre": "Teatro", "school": "Colegio", "university": "Universidad",
        "hospital": "Hospital", "clinic": "Clínica", "dentist": "Dentista", "doctors": "Médico", "fuel": "Gasolinera",
        "marketplace": "Mercado", "police": "Policía", "townhall": "Ayuntamiento", "place_of_worship": "Templo",
        "supermarket": "Supermercado", "convenience": "Tienda de alimentación", "bakery": "Panadería", "butcher": "Carnicería",
        "clothes": "Ropa", "shoes": "Zapatería", "hairdresser": "Peluquería", "beauty": "Estética", "books": "Librería",
        "optician": "Óptica", "mobile_phone": "Telefonía", "telecommunication": "Telefonía", "electronics": "Electrónica",
        "hardware": "Ferretería", "florist": "Floristería", "jewelry": "Joyería", "kiosk": "Quiosco", "lottery": "Lotería",
        "tobacco": "Estanco", "pastry": "Pastelería", "greengrocer": "Frutería", "chemist": "Droguería", "furniture": "Muebles",
        "sports": "Deportes", "bicycle": "Tienda de bicis", "car_repair": "Taller", "laundry": "Lavandería", "dry_cleaning": "Tintorería",
        "department_store": "Grandes almacenes", "mall": "Centro comercial", "pet": "Mascotas", "toys": "Juguetería",
        "museum": "Museo", "hotel": "Hotel", "hostel": "Albergue", "guest_house": "Pensión", "attraction": "Atracción",
        "gallery": "Galería", "information": "Información turística", "fitness_centre": "Gimnasio", "sports_centre": "Polideportivo",
        "swimming_pool": "Piscina", "park": "Parque", "playground": "Parque infantil",
    ]
    private static let families: [String: String] = [
        "shop": "Tienda", "amenity": "Servicio", "tourism": "Turismo", "leisure": "Ocio", "craft": "Taller", "office": "Oficina",
    ]

    public static func label(key: String, value: String) -> String {
        names[value] ?? families[key] ?? "Sitio"
    }
}
