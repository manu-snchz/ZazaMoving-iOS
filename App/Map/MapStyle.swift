import UIKit

/// Mapa base incluido en la app: teselas de OpenStreetMap (`map/zaragoza.mbtiles`) y estilo
/// (`map/style.json`), derivados de Roue Libre (GPLv3). Los huecos `{{...}}` del estilo se rellenan
/// al cargar: colores del tema y ruta de las teselas. Las fuentes (SIL OFL) van en `glyphs/`.
enum MapStyle {
    static let figuresFont = "Bricolage Grotesque Bold"
    static let labelFont = "Atkinson Hyperlegible Bold"

    /// Lo que cubren las teselas (el "bounds" de su metadato): Zaragoza y su área.
    static let tilesArea = (north: 41.714955, east: -0.786982, south: 41.581231, west: -0.998425)

    static func contains(latitude: Double, longitude: Double) -> Bool {
        latitude <= tilesArea.north && latitude >= tilesArea.south
            && longitude <= tilesArea.east && longitude >= tilesArea.west
    }

    /// El estilo listo para MapLibre, o `nil` si faltan los recursos del paquete.
    static func json(dark: Bool) -> String? {
        guard let styleURL = Bundle.main.url(forResource: "style", withExtension: "json", subdirectory: "map"),
              var style = try? String(contentsOf: styleURL, encoding: .utf8),
              let tiles = Bundle.main.url(forResource: "zaragoza", withExtension: "mbtiles", subdirectory: "map"),
              let root = Bundle.main.resourceURL else { return nil }
        for (token, hex) in palette(dark: dark) {
            style = style.replacingOccurrences(of: "{{\(token)}}", with: hex)
        }
        style = style.replacingOccurrences(of: "{{tilesPath}}", with: tiles.path)
        // `asset://glyphs/...` y `asset://map/places.geojson` → ficheros del paquete.
        return style.replacingOccurrences(of: "asset://", with: root.absoluteString)
    }

    /// Colores del mapa. El agua es azul y los parques verdes con cualquier tema, o el mapa dejaría de leerse.
    static func palette(dark: Bool) -> [String: String] {
        if dark {
            return [
                "map_water": "#17303A", "map_greenery": "#17241A", "map_wood": "#1D2E1E",
                "map_water_label": "#79A9B4", "map_greenery_label": "#86AE80",
                "map_road_motorway": "#6B5524", "map_road_primary": "#4E4329", "map_tram": "#00A800",
                "map_land": "#1D1F1C", "map_building": "#292B27", "map_building_edge": "#363832",
                "map_road_major": "#4A4C46", "map_road_minor": "#34362F",
                "map_road_major_edge": "#111210", "map_road_minor_edge": "#181917",
                "map_path": "#70726A", "map_rail": "#70726A", "map_bridge_edge": "#8C8E85",
                "map_boundary": "#3A3C36", "map_cycleway": "#B79CDB", "map_cycleway_casing": "#34362F",
                "map_cycleway_mark": "#1D1F1C", "map_label": "#B5B7AE", "map_label_strong": "#E7E8DF",
                "map_label_halo": "#1D1F1C",
            ]
        }
        return [
            "map_water": "#B3CFD3", "map_greenery": "#CFE0C9", "map_wood": "#B6D0AE",
            "map_water_label": "#3D6570", "map_greenery_label": "#3D5B3B",
            "map_road_motorway": "#F3CE7E", "map_road_primary": "#FBE6B3", "map_tram": "#009900",
            "map_land": "#EFEDE6", "map_building": "#E2DFD6", "map_building_edge": "#CBC7BB",
            "map_road_major": "#FFFFFF", "map_road_minor": "#FFFFFF",
            "map_road_major_edge": "#A9A69B", "map_road_minor_edge": "#D3D0C5",
            "map_path": "#9A978C", "map_rail": "#9A978C", "map_bridge_edge": "#6F6C62",
            "map_boundary": "#CBC7BB", "map_cycleway": "#8A5BB5", "map_cycleway_casing": "#FFFFFF",
            "map_cycleway_mark": "#FFFFFF", "map_label": "#5C5A51", "map_label_strong": "#1C1B18",
            "map_label_halo": "#EFEDE6",
        ]
    }
}
