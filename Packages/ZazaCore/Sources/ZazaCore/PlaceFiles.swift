// Port a Swift de es.zazamoving.core.places.PlaceFiles / PlaceExport (ZazaMoving, GPL-3.0-or-later).
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(Compression)
import Compression
#endif

/// Un elemento XML mínimo: nombre sin prefijo de espacio de nombres (`mwm:icon` → `icon`).
final class XmlElement {
    let name: String
    let attributes: [String: String]
    var children: [XmlElement] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    var ownText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    func child(_ name: String) -> XmlElement? { children.first { $0.name == name } }
    func childText(_ name: String) -> String? {
        guard let text = child(name)?.ownText, !text.isEmpty else { return nil }
        return text
    }

    func descendants(_ name: String) -> [XmlElement] {
        var result: [XmlElement] = []
        func walk(_ element: XmlElement) {
            for child in element.children {
                if child.name == name { result.append(child) }
                walk(child)
            }
        }
        walk(self)
        return result
    }
}

/// Árbol XML con `XMLParser` (sin entidades externas). Si el fichero está mal a medias, se queda lo leído.
final class XmlTreeBuilder: NSObject, XMLParserDelegate {
    private let root = XmlElement(name: "#document", attributes: [:])
    private var stack: [XmlElement] = []

    static func parse(_ data: Data) -> XmlElement? {
        let builder = XmlTreeBuilder()
        builder.stack = [builder.root]
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = builder
        _ = parser.parse()
        return builder.root.children.first
    }

    private static func localName(_ raw: String) -> String {
        raw.split(separator: ":").last.map(String.init) ?? raw
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var attributes: [String: String] = [:]
        for (key, value) in attributeDict { attributes[Self.localName(key)] = value }
        let element = XmlElement(name: Self.localName(elementName), attributes: attributes)
        stack.last?.children.append(element)
        stack.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if stack.count > 1 { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
    }
}

/// Lee marcadores de GPX, KML y KMZ (lo que exportan CoMaps, Organic Maps y casi cualquier app de
/// mapas). Sólo se quedan los puntos; las rutas y trazas se ignoran.
public enum PlaceFiles {
    public static let maxBytes = 20 * 1024 * 1024

    /// Los marcadores del fichero, o `nil` si no es GPX, KML ni KMZ (o no se puede leer).
    public static func read(_ data: Data, fileName: String = "") -> [ImportedPlace]? {
        guard data.count <= maxBytes else { return nil }
        let baseName = ((fileName as NSString).lastPathComponent as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        if ZipArchive.isZip(data) { return readKmz(data, baseName: baseName) }
        return readXml(data, baseName: baseName)
    }

    private static func readKmz(_ data: Data, baseName: String) -> [ImportedPlace]? {
        guard let entries = ZipArchive.read(data, maxTotal: maxBytes) else { return nil }
        let documents = entries.filter { $0.name.lowercased().hasSuffix(".kml") }
        guard !documents.isEmpty else { return nil }
        let single = documents.count == 1
        let results = documents.map { entry -> [ImportedPlace]? in
            let entryName = ((entry.name as NSString).lastPathComponent as NSString).deletingPathExtension
            return readXml(entry.data, baseName: single ? baseName : entryName)
        }
        if results.allSatisfy({ $0 == nil }) { return nil }
        return results.compactMap { $0 }.flatMap { $0 }
    }

    private static func readXml(_ data: Data, baseName: String) -> [ImportedPlace]? {
        guard let root = XmlTreeBuilder.parse(data) else { return nil }
        switch root.name {
        case "gpx": return readGpx(root, baseName: baseName)
        case "kml": return readKml(root, baseName: baseName)
        default: return nil
        }
    }

    private static func readGpx(_ root: XmlElement, baseName: String) -> [ImportedPlace] {
        let list = root.child("metadata")?.childText("name") ?? baseName
        return root.descendants("wpt").compactMap { wpt in
            guard let position = coordinates(
                lat: wpt.attributes["lat"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) },
                lon: wpt.attributes["lon"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            ) else { return nil }
            return ImportedPlace(name: wpt.childText("name") ?? "", position: position, folder: list)
        }
    }

    private static func readKml(_ root: XmlElement, baseName: String) -> [ImportedPlace] {
        var result: [ImportedPlace] = []
        func walk(_ element: XmlElement, _ folder: String) {
            for child in element.children {
                switch child.name {
                case "Document", "Folder":
                    // Las sueltas que exporta ZazaMoving vuelven a quedar sueltas.
                    walk(child, isLoose(child) ? "" : (child.childText("name") ?? folder))
                case "Placemark":
                    if let place = placemark(child, folder) { result.append(place) }
                default:
                    walk(child, folder)
                }
            }
        }
        walk(root, baseName)
        return result
    }

    private static func isLoose(_ element: XmlElement) -> Bool {
        element.child("ExtendedData")?.descendants(PlaceExport.looseTag).first?.ownText == "1"
    }

    private static func placemark(_ placemark: XmlElement, _ folder: String) -> ImportedPlace? {
        guard let point = placemark.child("Point") ?? placemark.child("MultiGeometry")?.descendants("Point").first,
              let raw = point.childText("coordinates") else { return nil }
        let parts = raw.split { ",\n\t ".contains($0) }.map(String.init)
        guard parts.count >= 2,
              let position = coordinates(lat: Double(parts[1]), lon: Double(parts[0])) else { return nil }
        let extended = placemark.child("ExtendedData")
        let icons = extended?.descendants("icon") ?? []
        let own = icons.first { $0.attributes.values.contains(PlaceExport.namespace) }?.ownText
        let other = icons.first { !$0.attributes.values.contains(PlaceExport.namespace) }?.ownText
        let scale = extended?.descendants("scale").first.flatMap { Double($0.ownText) }
        let ownValid = own.flatMap { value -> String? in
            !value.isEmpty && value.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) ? value : nil
        }
        return ImportedPlace(
            name: placemark.childText("name") ?? "",
            position: position,
            folder: folder,
            icon: ownValid ?? other.flatMap { comapsIcons[$0] } ?? SavedPlace.defaultIcon,
            zoom: scale.flatMap { (12...19).contains($0) ? $0 : nil } ?? SavedPlace.defaultZoom
        )
    }

    private static func coordinates(lat: Double?, lon: Double?) -> Coordinates? {
        guard let lat, let lon, lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return Coordinates(latitude: lat, longitude: lon)
    }

    /// Iconos de CoMaps (`<mwm:icon>`) → los de la app.
    public static let comapsIcons: [String: String] = [
        "Hotel": "apartment", "Animals": "pets", "Buddhism": "temple_buddhist", "Building": "business",
        "Christianity": "church", "Entertainment": "attractions", "Exchange": "local_atm", "Food": "restaurant",
        "Gas": "local_gas_station", "Judaism": "synagogue", "Medicine": "medical_services", "Mountain": "terrain",
        "Museum": "museum", "Islam": "mosque", "Park": "park", "Parking": "local_parking", "Shop": "shopping",
        "Sights": "photo_camera", "Swim": "pool", "Water": "water", "Bar": "local_bar", "Transport": "directions_bus",
        "Viewpoint": "landscape", "Sport": "fitness", "Pub": "sports_bar", "Art": "palette", "Bank": "account_balance",
        "Cafe": "local_cafe", "Pharmacy": "local_pharmacy", "Stadium": "stadium", "Theatre": "theater_comedy",
        "ChargingStation": "ev_station", "BicycleParking": "pedal_bike", "BicycleParkingCovered": "pedal_bike",
        "BicycleRental": "pedal_bike", "FastFood": "fastfood",
    ]
}

/// Exporta ubicaciones a KMZ: un KML por carpeta, como el "exportar todas" de CoMaps. Las sueltas van
/// en un KML marcado como tal, para que ZazaMoving las vuelva a dejar sueltas.
public enum PlaceExport {
    public static let looseList = "ZazaMoving"
    static let looseTag = "loose"
    static let namespace = "https://zazamoving.es/kml"

    public static func kmz(_ book: PlaceBook) -> Data {
        var used = Set<String>()
        let entries = book.byFolder().map { group in
            ZipArchive.Entry(
                name: fileName(group.folder.isEmpty ? looseList : group.folder, used: &used),
                data: Data(kml(folder: group.folder, places: group.places).utf8)
            )
        }
        return ZipArchive.write(entries)
    }

    /// Un documento KML; `folder` vacío = las sueltas.
    public static func kml(folder: String, places: [SavedPlace]) -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\">\n<Document>\n"
        out += "  <name>\(cdata(folder.isEmpty ? looseList : folder))</name>\n"
        if folder.isEmpty {
            out += "  <ExtendedData xmlns:zm=\"\(namespace)\"><zm:\(looseTag)>1</zm:\(looseTag)></ExtendedData>\n"
        }
        for place in places {
            out += "  <Placemark>\n"
            out += "    <name>\(cdata(place.name))</name>\n"
            if !place.address.isEmpty { out += "    <description>\(cdata(place.address))</description>\n" }
            out += "    <Point><coordinates>\(place.position.longitude),\(place.position.latitude)</coordinates></Point>\n"
            out += "    <ExtendedData xmlns:mwm=\"https://comaps.app\">\n"
            out += "      <mwm:scale>\(Int(place.zoom))</mwm:scale>\n"
            if let comaps = iconToComaps[place.icon] { out += "      <mwm:icon>\(comaps)</mwm:icon>\n" }
            out += "      <zm:icon xmlns:zm=\"\(namespace)\">\(place.icon)</zm:icon>\n"
            out += "    </ExtendedData>\n  </Placemark>\n"
        }
        out += "</Document>\n</kml>\n"
        return out
    }

    private static func cdata(_ text: String) -> String {
        "<![CDATA[" + text.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>") + "]]>"
    }

    private static func fileName(_ list: String, used: inout Set<String>) -> String {
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        var base = String(list.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) })
            .trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "lista" }
        base = String(base.prefix(60))
        var name = "\(base).kml"
        var n = 2
        while !used.insert(name.lowercased()).inserted {
            name = "\(base) (\(n)).kml"
            n += 1
        }
        return name
    }

    private static let iconToComaps: [String: String] = {
        var map: [String: String] = [:]
        for (comaps, ours) in PlaceFiles.comapsIcons.sorted(by: { $0.key < $1.key }) where map[ours] == nil {
            map[ours] = comaps
        }
        return map
    }()
}

/// ZIP mínimo: leer (guardado o deflate) y escribir (guardado, sin comprimir).
public enum ZipArchive {
    public struct Entry: Sendable {
        public let name: String
        public let data: Data
    }

    static func isZip(_ data: Data) -> Bool {
        data.count >= 4 && Array(data.prefix(4)) == [0x50, 0x4B, 0x03, 0x04]
    }

    /// Las entradas del zip, o `nil` si no se puede leer o descomprime a más de `maxTotal`.
    public static func read(_ data: Data, maxTotal: Int) -> [Entry]? {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { o + 1 < bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }
        // Fin del directorio central: buscando desde el final (puede llevar comentario).
        var eocd = -1
        var i = bytes.count - 22
        while i >= max(0, bytes.count - 22 - 65_535) {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = u16(eocd + 10)
        var offset = u32(eocd + 16)
        var entries: [Entry] = []
        var total = 0
        for _ in 0..<count {
            guard u32(offset) == 0x0201_4B50 else { return nil }
            let method = u16(offset + 10)
            let compressed = u32(offset + 20)
            let size = u32(offset + 24)
            let nameLength = u16(offset + 28)
            let extraLength = u16(offset + 30)
            let commentLength = u16(offset + 32)
            let local = u32(offset + 42)
            guard offset + 46 + nameLength <= bytes.count else { return nil }
            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            offset += 46 + nameLength + extraLength + commentLength
            if name.hasSuffix("/") { continue }
            guard u32(local) == 0x0403_4B50 else { return nil }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + compressed <= bytes.count else { return nil }
            total += size
            guard total <= maxTotal else { return nil }
            let raw = Data(bytes[start..<(start + compressed)])
            switch method {
            case 0: entries.append(Entry(name: name, data: raw))
            case 8:
                guard let inflated = inflate(raw, size: size) else { return nil }
                entries.append(Entry(name: name, data: inflated))
            default: return nil
            }
        }
        return entries
    }

    private static func inflate(_ data: Data, size: Int) -> Data? {
        #if canImport(Compression)
        guard size > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: size)
        let written = data.withUnsafeBytes { source -> Int in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(&output, size, base, data.count, nil, COMPRESSION_ZLIB)
        }
        return written == size ? Data(output) : nil
        #else
        return nil
        #endif
    }

    /// Un zip sin comprimir (los KML pesan poco).
    public static func write(_ entries: [Entry]) -> Data {
        var out = [UInt8]()
        var central = [UInt8]()
        func le16(_ v: Int, _ a: inout [UInt8]) { a += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int, _ a: inout [UInt8]) { le16(v & 0xFFFF, &a); le16((v >> 16) & 0xFFFF, &a) }
        for entry in entries {
            let name = Array(entry.name.utf8)
            let crc = Int(crc32(entry.data))
            let offset = out.count
            le32(0x0403_4B50, &out); le16(20, &out); le16(0x0800, &out); le16(0, &out)
            le16(0, &out); le16(0x21, &out) // hora y fecha (1980-01-01)
            le32(crc, &out); le32(entry.data.count, &out); le32(entry.data.count, &out)
            le16(name.count, &out); le16(0, &out)
            out += name
            out += entry.data

            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0x0800, &central); le16(0, &central)
            le16(0, &central); le16(0x21, &central)
            le32(crc, &central); le32(entry.data.count, &central); le32(entry.data.count, &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(0, &central); le32(offset, &central)
            central += name
        }
        let centralOffset = out.count
        out += central
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out)
        le16(entries.count, &out); le16(entries.count, &out)
        le32(central.count, &out); le32(centralOffset, &out); le16(0, &out)
        return Data(out)
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}
