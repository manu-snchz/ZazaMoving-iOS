import Foundation

/// Almacenamiento compartido entre la app, el widget y la Live Activity mediante un App Group:
/// caché de paradas (ficheros JSON) y favoritos (UserDefaults).
public struct SharedStorage: Sendable {
    /// Debe coincidir con el App Group de los `.entitlements` y de `project.yml`.
    public static let appGroup = "group.es.zazamoving.ios"

    private let directory: URL
    private let defaultsSuite: String?

    public init(appGroup: String = SharedStorage.appGroup) {
        let manager = FileManager.default
        let groupURL = Self.groupContainer(appGroup)
        let container = groupURL ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = container.appendingPathComponent("ZazaMoving", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Sin App Group (p. ej. en tests o sin firmar) se usan los UserDefaults normales.
        defaultsSuite = groupURL == nil ? nil : appGroup
    }

    private static func groupContainer(_ appGroup: String) -> URL? {
        #if os(Linux)
        return nil
        #else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        #endif
    }

    /// Para tests: un directorio y unos UserDefaults propios.
    init(directory: URL, defaultsSuite: String?) {
        self.directory = directory
        self.defaultsSuite = defaultsSuite
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var defaults: UserDefaults {
        defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    // MARK: Caché de paradas

    public func loadStops(_ mode: TransportMode) -> [Stop] {
        guard let data = try? Data(contentsOf: stopsURL(mode)) else { return [] }
        return (try? JSONDecoder().decode([Stop].self, from: data)) ?? []
    }

    public func saveStops(_ stops: [Stop], mode: TransportMode) throws {
        let data = try JSONEncoder().encode(stops)
        try data.write(to: stopsURL(mode), options: .atomic)
    }

    private func stopsURL(_ mode: TransportMode) -> URL {
        directory.appendingPathComponent("stops-\(mode.rawValue.lowercased()).json")
    }

    public func lastRefresh(_ mode: TransportMode) -> Date? {
        let value = defaults.double(forKey: "lastRefresh.\(mode.rawValue)")
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    public func setLastRefresh(_ mode: TransportMode, _ date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: "lastRefresh.\(mode.rawValue)")
    }

    // MARK: Favoritos

    private static let favouritesKey = "favourites.v1"
    private static let nearbyFirstKey = "favourites.nearbyFirst"

    /// Favoritos en el orden del usuario. Se guardan con la misma forma que la app Android ("BUS:tuzsa-688").
    public var favourites: [StopKey] {
        get { (defaults.stringArray(forKey: Self.favouritesKey) ?? []).compactMap(StopKey.decode) }
        nonmutating set { defaults.set(newValue.map { $0.encode() }, forKey: Self.favouritesKey) }
    }

    public func toggleFavourite(_ key: StopKey) {
        var current = favourites
        if let index = current.firstIndex(of: key) { current.remove(at: index) } else { current.append(key) }
        favourites = current
    }

    public var favouritesNearbyFirst: Bool {
        get { defaults.object(forKey: Self.nearbyFirstKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.nearbyFirstKey) }
    }

    /// Todas las paradas en caché, para el widget y la Live Activity.
    public func allCachedStops() -> [Stop] {
        TransportMode.allCases.flatMap(loadStops)
    }

    // MARK: Ficheros JSON genéricos (ubicaciones, avisos, viaje en curso)

    public func loadJSON<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    public func saveJSON<T: Encodable>(_ value: T, name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    public func removeFile(name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    /// Ajustes sueltos compartidos con el widget.
    public var userDefaults: UserDefaults { defaults }
}
