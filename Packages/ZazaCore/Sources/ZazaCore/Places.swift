// Port a Swift de es.zazamoving.core.places (ZazaMoving, GPL-3.0-or-later).
import Foundation

/// Un punto del mapa que el usuario ha guardado para volver a él de un toque.
public struct SavedPlace: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var position: Coordinates
    public var zoom: Double
    /// Clave del icono ("home", "work"…); la app la traduce a un símbolo. Compatible con la app Android.
    public var icon: String
    /// Carpeta en la que está ("Trabajo"); vacía = suelta, fuera de carpetas.
    public var folder: String
    /// Calle y barrio del sitio, si se sabe.
    public var address: String

    public static let defaultZoom = 16.0
    public static let defaultIcon = "bookmark"
    public static let maxNameLength = 40
    public static let maxAddressLength = 120

    public init(
        id: String = UUID().uuidString, name: String, position: Coordinates, zoom: Double = SavedPlace.defaultZoom,
        icon: String = SavedPlace.defaultIcon, folder: String = "", address: String = ""
    ) {
        self.id = id
        self.name = name
        self.position = position
        self.zoom = zoom
        self.icon = icon
        self.folder = folder
        self.address = address
    }

    /// Quita saltos de línea y tabuladores y recorta.
    public static func cleanName(_ raw: String) -> String {
        String(collapseSpaces(raw).prefix(maxNameLength))
    }

    public static func cleanAddress(_ raw: String) -> String {
        String(collapseSpaces(raw).prefix(maxAddressLength))
    }

    private static func collapseSpaces(_ raw: String) -> String {
        raw.components(separatedBy: CharacterSet(charactersIn: "\t\r\n"))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Una carpeta de ubicaciones, con su icono.
public struct PlaceFolder: Hashable, Codable, Sendable, Identifiable {
    public var name: String
    public var icon: String
    public static let defaultIcon = "folder"

    public init(name: String, icon: String = PlaceFolder.defaultIcon) {
        self.name = name
        self.icon = icon
    }

    public var id: String { name }
}

/// Una carpeta con sus sitios (vacía = las sueltas).
public struct PlaceGroup: Identifiable, Sendable {
    public let folder: String
    public let places: [SavedPlace]
    public var id: String { folder }
}

/// Todo lo guardado: ubicaciones y carpetas, en su orden.
public struct PlaceBook: Codable, Equatable, Sendable {
    public var places: [SavedPlace]
    public var folders: [PlaceFolder]

    public init(places: [SavedPlace] = [], folders: [PlaceFolder] = []) {
        self.places = places
        self.folders = folders
    }

    /// Las carpetas en orden: primero las guardadas y luego las que sólo salen en los sitios.
    public var folderNames: [String] {
        var seen = Set<String>()
        return (folders.map(\.name) + places.map(\.folder)).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Los sitios agrupados: primero los sueltos y luego cada carpeta. Sin carpetas vacías salvo `includeEmpty`.
    public func byFolder(includeEmpty: Bool = false) -> [PlaceGroup] {
        var groups: [String: [SavedPlace]] = [:]
        for place in places { groups[place.folder, default: []].append(place) }
        var result: [PlaceGroup] = []
        if let loose = groups[""] { result.append(PlaceGroup(folder: "", places: loose)) }
        for name in folderNames {
            if let inFolder = groups[name] {
                result.append(PlaceGroup(folder: name, places: inFolder))
            } else if includeEmpty {
                result.append(PlaceGroup(folder: name, places: []))
            }
        }
        return result
    }

    public func folder(named name: String) -> PlaceFolder? { folders.first { $0.name == name } }

    /// Lo que contiene todas las palabras de la búsqueda (sin tildes), en nombre, carpeta o dirección.
    public func search(_ query: String) -> [SavedPlace] {
        let terms = TextNormalizer.normalize(query).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return places }
        return places.filter { place in
            let text = TextNormalizer.normalize("\(place.name) \(place.folder) \(place.address)")
            return terms.allSatisfy { text.contains($0) }
        }
    }

    // MARK: Ediciones

    public mutating func upsert(_ place: SavedPlace) {
        var clean = place
        clean.name = SavedPlace.cleanName(place.name)
        clean.folder = SavedPlace.cleanName(place.folder)
        clean.address = SavedPlace.cleanAddress(place.address)
        if !clean.folder.isEmpty && !folders.contains(where: { $0.name == clean.folder }) {
            folders.append(PlaceFolder(name: clean.folder))
        }
        if let index = places.firstIndex(where: { $0.id == clean.id }) {
            places[index] = clean
        } else {
            places.append(clean)
        }
    }

    public mutating func remove(id: String) {
        places.removeAll { $0.id == id }
    }

    public mutating func addFolder(_ name: String, icon: String = PlaceFolder.defaultIcon) {
        let clean = SavedPlace.cleanName(name)
        guard !clean.isEmpty, !folders.contains(where: { $0.name == clean }) else { return }
        folders.append(PlaceFolder(name: clean, icon: icon))
    }

    public mutating func setFolderIcon(_ name: String, icon: String) {
        if let index = folders.firstIndex(where: { $0.name == name }) {
            folders[index].icon = icon
        } else {
            folders.append(PlaceFolder(name: name, icon: icon))
        }
    }

    /// Cambia el nombre; si ya hay una carpeta con ese nombre, se juntan.
    public mutating func renameFolder(_ old: String, to new: String) {
        let clean = SavedPlace.cleanName(new)
        guard !clean.isEmpty, clean != old else { return }
        if folders.contains(where: { $0.name == clean }) {
            folders.removeAll { $0.name == old }
        } else if let index = folders.firstIndex(where: { $0.name == old }) {
            folders[index].name = clean
        } else {
            folders.append(PlaceFolder(name: clean))
        }
        for i in places.indices where places[i].folder == old { places[i].folder = clean }
    }

    /// Borra la carpeta; sus sitios, si `withPlaces` es falso, quedan sueltos.
    public mutating func deleteFolder(_ name: String, withPlaces: Bool) {
        folders.removeAll { $0.name == name }
        if withPlaces {
            places.removeAll { $0.folder == name }
        } else {
            for i in places.indices where places[i].folder == name { places[i].folder = "" }
        }
    }

    /// Mueve dentro de una carpeta (posiciones relativas a los sitios de esa carpeta).
    public mutating func move(inFolder folder: String, from offsets: IndexSet, to destination: Int) {
        var inFolder = places.filter { $0.folder == folder }
        let others = places.filter { $0.folder != folder }
        let moving = offsets.sorted().map { inFolder[$0] }
        let before = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { inFolder.remove(at: index) }
        inFolder.insert(contentsOf: moving, at: min(max(destination - before, 0), inFolder.count))
        places = others + inFolder
    }

    public mutating func moveFolders(from offsets: IndexSet, to destination: Int) {
        var names = folderNames
        let moving = offsets.sorted().map { names[$0] }
        let before = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { names.remove(at: index) }
        names.insert(contentsOf: moving, at: min(max(destination - before, 0), names.count))
        let byName = Dictionary(folders.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        folders = names.map { byName[$0] ?? PlaceFolder(name: $0) }
    }

    /// Deshace una importación: quita los sitios y las carpetas creadas que se hayan quedado vacías.
    public mutating func undoImport(ids: Set<String>, createdFolders: [String]) {
        places.removeAll { ids.contains($0.id) }
        let used = Set(places.map(\.folder))
        folders.removeAll { createdFolders.contains($0.name) && !used.contains($0.name) }
    }
}

// MARK: - Importar

/// Un marcador leído de un fichero, antes de guardarlo.
public struct ImportedPlace: Equatable, Sendable {
    public var name: String
    public var position: Coordinates
    /// La lista de la que viene (CoMaps: el nombre de la lista); vacía si no hay.
    public var folder: String
    public var icon: String
    public var zoom: Double

    public init(name: String, position: Coordinates, folder: String = "", icon: String = SavedPlace.defaultIcon, zoom: Double = SavedPlace.defaultZoom) {
        self.name = name
        self.position = position
        self.folder = folder
        self.icon = icon
        self.zoom = zoom
    }
}

/// Qué se va a guardar al importar, y qué se deja fuera, para contarlo antes.
public struct ImportPlan: Sendable {
    public var places: [SavedPlace]
    /// Carpetas que aún no existen y se crearán.
    public var newFolders: [String]
    /// Fuera de la zona del mapa (la app no sale de Zaragoza).
    public var outside: Int
    /// Ya guardados (mismo nombre, a menos de 25 m).
    public var duplicates: Int
}

public enum PlaceImport {
    public static let samePlaceMeters = 25.0

    public static func plan(
        _ imported: [ImportedPlace], existing: PlaceBook, area: GeoBounds = .zaragoza, unnamed: String
    ) -> ImportPlan {
        let inside = imported.filter { area.contains($0.position) }
        var kept: [SavedPlace] = []
        var duplicates = 0
        for place in inside {
            let cleaned = SavedPlace.cleanName(place.name)
            let name = cleaned.isEmpty ? unnamed : cleaned
            let folder = SavedPlace.cleanName(place.folder)
            let already = (existing.places + kept).contains {
                $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.position.distance(to: place.position) < samePlaceMeters
            }
            if already {
                duplicates += 1
            } else {
                kept.append(SavedPlace(name: name, position: place.position, zoom: place.zoom, icon: place.icon, folder: folder))
            }
        }
        let existingFolders = Set(existing.folderNames)
        var seen = Set<String>()
        let newFolders = kept.map(\.folder).filter { !$0.isEmpty && !existingFolders.contains($0) && seen.insert($0).inserted }
        return ImportPlan(places: kept, newFolders: newFolders, outside: imported.count - inside.count, duplicates: duplicates)
    }
}
