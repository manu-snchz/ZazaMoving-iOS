import XCTest
@testable import ZazaCore

final class SearchAndStorageTests: XCTestCase {

    private func bus(_ id: String, _ number: String, _ name: String, _ lines: [String], lat: Double = 41.65) -> Stop {
        Stop(
            key: StopKey(mode: .bus, apiId: id), name: name,
            position: Coordinates(latitude: lat, longitude: -0.88), lines: lines, number: number
        )
    }

    func testSearchByNumberLineAndText() {
        let stops = [
            bus("tuzsa-688", "688", "P. Reyes De Aragón N.º 24", ["58"]),
            bus("tuzsa-544", "544", "Av. Juan Pablo Ii", ["N4", "53"]),
            bus("tuzsa-100", "100", "Paseo Independencia", ["22"]),
        ]
        let index = StopSearchIndex(stops: stops)
        let all: Set<TransportMode> = [.bizi, .bus, .tram]

        XCTAssertEqual(index.search(query: "688", modes: all, from: nil).first?.stop.number, "688")
        XCTAssertEqual(index.search(query: "n4", modes: all, from: nil).map(\.stop.number), ["544"])
        XCTAssertEqual(index.search(query: "independencia", modes: all, from: nil).count, 1)
        XCTAssertTrue(index.search(query: "zzz", modes: all, from: nil).isEmpty)
        XCTAssertTrue(index.search(query: "688", modes: [.tram], from: nil).isEmpty)
    }

    func testSearchWithoutTextSortsByDistance() {
        let near = bus("a", "1", "Cerca", [], lat: 41.6563)
        let far = bus("b", "2", "Lejos", [], lat: 41.70)
        let index = StopSearchIndex(stops: [far, near])
        let ranked = index.search(query: "", modes: [.bus], from: .zaragozaCentre)
        XCTAssertEqual(ranked.map(\.stop.name), ["Cerca", "Lejos"])
        XCTAssertNotNil(ranked.first?.distanceMeters)
    }

    func testHaversineDistance() {
        let pilar = Coordinates.zaragozaCentre
        let other = Coordinates(latitude: 41.6563, longitude: -0.8680)
        XCTAssertEqual(pilar.distance(to: other), 830, accuracy: 30)
    }

    func testStorageFavouritesAndStopCache() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = SharedStorage(directory: directory, defaultsSuite: nil)
        defer { try? FileManager.default.removeItem(at: directory) }

        let key = StopKey(mode: .bus, apiId: "tuzsa-688")
        let before = storage.favourites
        storage.toggleFavourite(key)
        XCTAssertTrue(storage.favourites.contains(key))
        storage.toggleFavourite(key)
        XCTAssertEqual(storage.favourites, before)

        let stops = [bus("tuzsa-688", "688", "Poste", ["58"])]
        try storage.saveStops(stops, mode: .bus)
        XCTAssertEqual(storage.loadStops(.bus), stops)
        XCTAssertTrue(storage.loadStops(.tram).isEmpty)
    }
}
