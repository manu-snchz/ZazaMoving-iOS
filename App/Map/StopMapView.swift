import CoreLocation
import MapLibre
import SwiftUI
import ZazaCore

/// Lo que se dibuja encima de las paradas: la ruta, el recorrido de una línea, las ubicaciones
/// guardadas y el punto suelto.
struct MapOverlays: Equatable {
    var route: Journey?
    /// "Cómo llegar" sin ruta todavía: origen y destino.
    var endpoints: [Coordinates] = []
    var line: LineRoute?
    var places: [SavedPlace] = []
    var placesVersion = 0
    var pin: Coordinates?
    /// Navegando: la cámara sigue a la persona.
    var tracking = false
    var tilt = false
}

/// El mapa de Zaragoza con las paradas de Bizi, bus y tranvía. Envuelve `MLNMapView` (MapLibre Native).
/// Recibe todo como valores para que SwiftUI lo vuelva a pintar cuando cambie; las pulsaciones suben por
/// los cierres `on…`.
struct StopMapView: UIViewRepresentable {
    var stops: [Stop]
    var stopsVersion: Int
    var modes: Set<TransportMode>
    var biziFocus: BiziFocus
    var selectedKey: StopKey?
    var focus: FocusRequest?
    var showsUserLocation: Bool
    var overlays = MapOverlays()
    /// Alto de los controles de SwiftUI de arriba (buscador, filtros…), desde el área segura.
    var topInset: CGFloat = 0
    /// Lo que tapa el mapa por abajo (panel de rutas, ficha abierta…), en puntos desde el borde de abajo
    /// del mapa. Lo que se centra o se encuadra queda en la parte que se ve.
    var bottomCover: CGFloat = 0
    /// Navegando: alto de la tarjeta, para que la posición quede por encima (contentInset).
    var navigationInset: CGFloat = 0
    var onSelect: (StopKey?) -> Void
    var onSelectPlace: (String) -> Void = { _ in }
    var onLongPress: (Coordinates) -> Void = { _ in }
    var onTrackingLost: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MLNMapView {
        let mapView = MLNMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.minimumZoomLevel = 10
        mapView.maximumZoomLevel = 19
        mapView.automaticallyAdjustsContentInset = false
        mapView.setCenter(
            CLLocationCoordinate2D(
                latitude: Coordinates.zaragozaCentre.latitude, longitude: Coordinates.zaragozaCentre.longitude
            ),
            zoomLevel: 13.5, animated: false
        )
        mapView.accessibilityLabel = String(localized: "map.accessibility")
        // Ornamentos: la brújula arriba a la derecha (bajo los controles), la atribución abajo a la
        // izquierda (a la derecha están los botones) y sin el logo.
        mapView.logoView.isHidden = true
        mapView.compassViewPosition = .topRight
        mapView.compassViewMargins = CGPoint(x: 14, y: topInset + 10)
        mapView.attributionButtonPosition = .bottomLeft
        mapView.attributionButtonMargins = CGPoint(x: 10, y: 10)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        if let doubleTap = mapView.gestureRecognizers?.first(where: {
            ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }) {
            tap.require(toFail: doubleTap)
        }
        mapView.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        press.minimumPressDuration = 0.5
        mapView.addGestureRecognizer(press)

        context.coordinator.mapView = mapView
        context.coordinator.parent = self
        context.coordinator.applyStyle(dark: colorScheme == .dark)
        return mapView
    }

    func updateUIView(_ mapView: MLNMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.appliedDark != (colorScheme == .dark) {
            coordinator.applyStyle(dark: colorScheme == .dark)
        }
        mapView.showsUserLocation = showsUserLocation || overlays.tracking
        if coordinator.appliedTopInset != topInset {
            coordinator.appliedTopInset = topInset
            mapView.compassViewMargins = CGPoint(x: 14, y: topInset + 10)
        }
        // Sólo navegando se mueve el centro del mapa (la flecha queda encima de la tarjeta). En el resto
        // de casos el centrado se calcula a mano, para que el mapa no salte al abrir y cerrar paneles.
        let inset = overlays.tracking ? navigationInset : 0
        if coordinator.appliedBottomInset != inset {
            coordinator.appliedBottomInset = inset
            mapView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: inset, right: 0)
        }
        coordinator.sync()
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: StopMapView!
        weak var mapView: MLNMapView?

        private(set) var appliedDark: Bool?
        var appliedTopInset: CGFloat = -1
        var appliedBottomInset: CGFloat = -1
        private var styleReady = false
        private var appliedVersion = -1
        private var appliedFocusMode: BiziFocus?
        private var appliedSelection: StopKey?
        private var appliedFocusId: UUID?
        private var appliedRoute: Journey?
        private var appliedEndpoints: [Coordinates] = []
        private var appliedLine: LineRoute?
        private var appliedPlacesVersion = -1
        private var appliedPin: Coordinates?
        private var appliedTracking = false
        private var routeApplied = false
        private var lineApplied = false
        private var pinApplied = false

        private static let modeLayers: [(mode: TransportMode, ids: [String])] = [
            (.bizi, ["stops-bizi", "stops-bizi-label"]),
            (.bus, ["stops-bus"]),
            (.tram, ["stops-tram"]),
        ]

        // MARK: Estilo

        func applyStyle(dark: Bool) {
            guard let mapView, let json = MapStyle.json(dark: dark) else { return }
            appliedDark = dark
            styleReady = false
            appliedVersion = -1
            appliedFocusMode = nil
            appliedSelection = nil
            appliedPlacesVersion = -1
            routeApplied = false
            lineApplied = false
            pinApplied = false
            mapView.styleJSON = json
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            let traits = mapView.traitCollection
            for (name, image) in StopImages.all(traits: traits) {
                style.setImage(image, forName: name)
            }
            style.setImage(PlaceIcons.pin(), forName: "dropped-pin")
            style.setImage(PlaceIcons.pin(), forName: "route-destination")
            style.setImage(Self.originImage(), forName: "route-origin")
            installOverlayLayers(in: style)
            installStopLayers(in: style)
            installPlaceLayers(in: style)
            styleReady = true
            sync()
        }

        /// No se deja salir del área que cubren las teselas.
        func mapView(_ mapView: MLNMapView, shouldChangeFrom oldCamera: MLNMapCamera, to newCamera: MLNMapCamera) -> Bool {
            MapStyle.contains(
                latitude: newCamera.centerCoordinate.latitude, longitude: newCamera.centerCoordinate.longitude
            )
        }

        /// Si la persona mueve el mapa navegando, deja de seguirla (hasta que pulse "centrar").
        func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
            if mode == .none && appliedTracking {
                appliedTracking = false
                parent?.onTrackingLost()
            }
        }

        private func zoomScale(_ stops: [NSNumber: NSNumber]) -> NSExpression {
            NSExpression(
                format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)",
                argumentArray: [stops]
            )
        }

        /// Ruta y recorrido de línea: debajo de los iconos de las paradas.
        private func installOverlayLayers(in style: MLNStyle) {
            let lineSource = MLNShapeSource(identifier: "line-route", features: [], options: nil)
            style.addSource(lineSource)
            let lineCasing = MLNLineStyleLayer(identifier: "line-route-casing", source: lineSource)
            lineCasing.lineColor = NSExpression(forConstantValue: UIColor.white)
            lineCasing.lineWidth = NSExpression(forConstantValue: 8)
            lineCasing.lineCap = NSExpression(forConstantValue: "round")
            lineCasing.lineJoin = NSExpression(forConstantValue: "round")
            lineCasing.lineOpacity = NSExpression(forConstantValue: 0.8)
            style.addLayer(lineCasing)
            let line = MLNLineStyleLayer(identifier: "line-route", source: lineSource)
            line.lineColor = NSExpression(forConstantValue: ModeStyle.uiColor(.bus))
            line.lineWidth = NSExpression(forConstantValue: 5)
            line.lineCap = NSExpression(forConstantValue: "round")
            line.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(line)

            let routeSource = MLNShapeSource(identifier: "route", features: [], options: nil)
            style.addSource(routeSource)
            let casing = MLNLineStyleLayer(identifier: "route-casing", source: routeSource)
            casing.predicate = NSPredicate(format: "mode != %@", LegMode.walk.rawValue)
            casing.lineColor = NSExpression(forConstantValue: UIColor.white)
            casing.lineWidth = NSExpression(forConstantValue: 12)
            casing.lineCap = NSExpression(forConstantValue: "round")
            casing.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(casing)

            let walk = MLNLineStyleLayer(identifier: "route-walk", source: routeSource)
            walk.predicate = NSPredicate(format: "mode == %@", LegMode.walk.rawValue)
            walk.lineColor = NSExpression(forConstantValue: UIColor(white: 0.35, alpha: 1))
            walk.lineWidth = NSExpression(forConstantValue: 6)
            walk.lineCap = NSExpression(forConstantValue: "round")
            walk.lineDashPattern = NSExpression(forConstantValue: [0.1, 1.8])
            style.addLayer(walk)

            for (mode, color) in [
                (LegMode.bizi, ModeStyle.uiColor(.bizi)), (.bus, ModeStyle.uiColor(.bus)),
                (.tram, ModeStyle.uiColor(.tram)), (.other, UIColor.systemIndigo),
            ] {
                let layer = MLNLineStyleLayer(identifier: "route-\(mode.rawValue.lowercased())", source: routeSource)
                layer.predicate = NSPredicate(format: "mode == %@", mode.rawValue)
                layer.lineColor = NSExpression(forConstantValue: color)
                layer.lineWidth = NSExpression(forConstantValue: 7)
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(layer)
            }

            // Origen, transbordos y destino.
            let endsSource = MLNShapeSource(identifier: "route-ends", features: [], options: nil)
            style.addSource(endsSource)
            let transfers = MLNCircleStyleLayer(identifier: "route-transfers", source: endsSource)
            transfers.predicate = NSPredicate(format: "kind == %@", "transfer")
            transfers.circleRadius = NSExpression(forConstantValue: 6)
            transfers.circleColor = NSExpression(forConstantValue: UIColor.white)
            transfers.circleStrokeWidth = NSExpression(forConstantValue: 3)
            transfers.circleStrokeColor = NSExpression(forConstantValue: UIColor(white: 0.2, alpha: 1))
            style.addLayer(transfers)
            let ends = MLNSymbolStyleLayer(identifier: "route-ends", source: endsSource)
            ends.predicate = NSPredicate(format: "kind != %@", "transfer")
            ends.iconImageName = NSExpression(forKeyPath: "icon")
            ends.iconAllowsOverlap = NSExpression(forConstantValue: true)
            ends.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            style.addLayer(ends)
        }

        private func installStopLayers(in style: MLNStyle) {
            let scale = zoomScale([12: 0.45, 14: 0.7, 16.5: 1.0])
            let busScale = zoomScale([14.5: 0.5, 16.5: 1.0])

            // Selección: un anillo bajo los iconos.
            let selectedSource = MLNShapeSource(identifier: "selected", features: [], options: nil)
            style.addSource(selectedSource)
            let ring = MLNCircleStyleLayer(identifier: "selected-ring", source: selectedSource)
            ring.circleRadius = NSExpression(forConstantValue: 22)
            ring.circleColor = NSExpression(forConstantValue: UIColor.clear)
            ring.circleStrokeWidth = NSExpression(forConstantValue: 4)
            ring.circleStrokeColor = NSExpression(forConstantValue: UIColor(hex: 0xFFB300))
            style.addLayer(ring)

            for (mode, minZoom, iconScale) in [
                (TransportMode.tram, 11.0, scale), (.bizi, 11.5, scale), (.bus, 14.5, busScale),
            ] {
                let source = MLNShapeSource(identifier: "stops-\(mode.rawValue.lowercased())", features: [], options: nil)
                style.addSource(source)
                let layer = MLNSymbolStyleLayer(identifier: "stops-\(mode.rawValue.lowercased())", source: source)
                layer.iconImageName = NSExpression(forKeyPath: "icon")
                layer.iconScale = iconScale
                layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
                layer.iconIgnoresPlacement = NSExpression(forConstantValue: true)
                layer.minimumZoomLevel = Float(minZoom)
                style.addLayer(layer)

                if mode == .bizi {
                    // El número de bicis (o de anclajes) sobre la estación, sólo de cerca.
                    let label = MLNSymbolStyleLayer(identifier: "stops-bizi-label", source: source)
                    label.text = NSExpression(forKeyPath: "label")
                    label.textFontNames = NSExpression(forConstantValue: [MapStyle.figuresFont])
                    label.textFontSize = NSExpression(forConstantValue: 13)
                    label.textColor = NSExpression(forConstantValue: UIColor.white)
                    label.textAllowsOverlap = NSExpression(forConstantValue: true)
                    label.textIgnoresPlacement = NSExpression(forConstantValue: true)
                    label.minimumZoomLevel = 15.5
                    style.addLayer(label)
                }
            }
        }

        /// Ubicaciones guardadas y punto suelto: encima de todo.
        private func installPlaceLayers(in style: MLNStyle) {
            let placesSource = MLNShapeSource(identifier: "saved-places", features: [], options: nil)
            style.addSource(placesSource)
            let places = MLNSymbolStyleLayer(identifier: "saved-places", source: placesSource)
            places.iconImageName = NSExpression(forKeyPath: "icon")
            places.iconScale = zoomScale([11: 0.7, 15: 1.0])
            places.iconAllowsOverlap = NSExpression(forConstantValue: true)
            places.text = NSExpression(forKeyPath: "name")
            places.textFontNames = NSExpression(forConstantValue: [MapStyle.labelFont])
            places.textFontSize = NSExpression(forConstantValue: 12)
            places.textColor = NSExpression(forConstantValue: PlaceIcons.tint)
            places.textHaloColor = NSExpression(forConstantValue: UIColor.white)
            places.textHaloWidth = NSExpression(forConstantValue: 1.5)
            places.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.6)))
            places.textAnchor = NSExpression(forConstantValue: "top")
            places.textOptional = NSExpression(forConstantValue: true)
            style.addLayer(places)

            let pinSource = MLNShapeSource(identifier: "pin", features: [], options: nil)
            style.addSource(pinSource)
            let pin = MLNSymbolStyleLayer(identifier: "pin", source: pinSource)
            pin.iconImageName = NSExpression(forConstantValue: "dropped-pin")
            pin.iconAllowsOverlap = NSExpression(forConstantValue: true)
            pin.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            style.addLayer(pin)
        }

        // MARK: Sincronización con el estado de SwiftUI

        func sync() {
            guard styleReady, let mapView, let style = mapView.style, let parent else { return }

            if appliedVersion != parent.stopsVersion || appliedFocusMode != parent.biziFocus {
                updateSources(style: style)
                appliedVersion = parent.stopsVersion
                appliedFocusMode = parent.biziFocus
            }
            for (mode, ids) in Self.modeLayers {
                for id in ids { style.layer(withIdentifier: id)?.isVisible = parent.modes.contains(mode) }
            }
            if appliedSelection != parent.selectedKey {
                appliedSelection = parent.selectedKey
                updateSelection(style: style)
            }
            let overlays = parent.overlays
            if !routeApplied || appliedRoute != overlays.route || appliedEndpoints != overlays.endpoints {
                appliedRoute = overlays.route
                appliedEndpoints = overlays.endpoints
                routeApplied = true
                updateRoute(style: style)
            }
            if !lineApplied || appliedLine != overlays.line {
                appliedLine = overlays.line
                lineApplied = true
                updateLine(style: style)
            }
            if appliedPlacesVersion != overlays.placesVersion {
                appliedPlacesVersion = overlays.placesVersion
                updatePlaces(style: style)
            }
            if !pinApplied || appliedPin != overlays.pin {
                appliedPin = overlays.pin
                pinApplied = true
                updatePin(style: style)
            }
            if overlays.tracking != appliedTracking {
                appliedTracking = overlays.tracking
                if overlays.tracking {
                    mapView.setUserTrackingMode(.followWithHeading, animated: true, completionHandler: nil)
                    if overlays.tilt {
                        let camera = mapView.camera
                        camera.pitch = 45
                        mapView.setCamera(camera, animated: true)
                    }
                } else {
                    mapView.setUserTrackingMode(.none, animated: true, completionHandler: nil)
                    if mapView.camera.pitch > 0 {
                        let camera = mapView.camera
                        camera.pitch = 0
                        mapView.setCamera(camera, animated: true)
                    }
                }
            }
            if let focus = parent.focus, focus.id != appliedFocusId, !overlays.tracking {
                appliedFocusId = focus.id
                if let points = focus.bounds, points.count >= 2 {
                    fit(points, in: mapView)
                } else {
                    mapView.setCenter(
                        visibleCenter(for: focus.coordinate, zoom: focus.zoom, in: mapView),
                        zoomLevel: focus.zoom, animated: true
                    )
                }
            }
        }

        private func fit(_ points: [Coordinates], in mapView: MLNMapView) {
            var south = 90.0, north = -90.0, west = 180.0, east = -180.0
            for p in points {
                south = min(south, p.latitude)
                north = max(north, p.latitude)
                west = min(west, p.longitude)
                east = max(east, p.longitude)
            }
            let bounds = MLNCoordinateBounds(
                sw: CLLocationCoordinate2D(latitude: south, longitude: west),
                ne: CLLocationCoordinate2D(latitude: north, longitude: east)
            )
            // Arriba quedan los controles y abajo el panel: la ruta se encuadra en el hueco del medio.
            let height = mapView.bounds.height
            var top = mapView.safeAreaInsets.top + parent.topInset + 24
            var bottom = parent.bottomCover + 40
            if top + bottom > height - 120 {
                // Hueco demasiado pequeño (panel subido): se reparte lo que hay.
                let scale = max(height - 120, 0) / max(top + bottom, 1)
                top *= scale
                bottom *= scale
            }
            mapView.setVisibleCoordinateBounds(
                bounds, edgePadding: UIEdgeInsets(top: top, left: 36, bottom: bottom, right: 36),
                animated: true, completionHandler: nil
            )
        }

        /// El centro de cámara con el que `target` queda en medio de la parte visible del mapa
        /// (entre los controles de arriba y lo que tape abajo), al zoom `zoom`.
        private func visibleCenter(for target: Coordinates, zoom: Double, in mapView: MLNMapView) -> CLLocationCoordinate2D {
            let height = mapView.bounds.height
            guard height > 0 else { return Self.coordinate(target) }
            let top = mapView.safeAreaInsets.top + parent.topInset
            let bottom = min(parent.bottomCover, height * 0.7)
            let visibleMiddle = (top + (height - bottom)) / 2
            let shift = height / 2 - visibleMiddle // puntos: positivo = el objetivo tiene que subir
            // Metros por punto en la proyección de MapLibre (mundo de 512 puntos a zoom 0).
            let metersPerPoint = 40_075_016.686 * cos(target.latitude * .pi / 180) / (512 * pow(2, zoom))
            let latitude = target.latitude - Double(shift) * metersPerPoint / 111_320
            return CLLocationCoordinate2D(latitude: latitude, longitude: target.longitude)
        }

        /// Origen de la ruta: un círculo azul con borde blanco.
        static func originImage(size: CGFloat = 22) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
                let rect = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
                UIColor.white.setFill()
                context.cgContext.fillEllipse(in: rect)
                UIColor.systemBlue.setFill()
                context.cgContext.fillEllipse(in: rect.insetBy(dx: 4, dy: 4))
            }
        }

        private static func coordinate(_ c: Coordinates) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
        }

        private func updateSources(style: MLNStyle) {
            var byMode: [TransportMode: [MLNPointFeature]] = [:]
            for stop in parent.stops {
                let feature = MLNPointFeature()
                feature.coordinate = Self.coordinate(stop.position)
                var attributes: [String: Any] = [
                    "key": stop.key.encode(),
                    "icon": StopImages.name(for: stop, focus: parent.biziFocus),
                ]
                if let bizi = stop.bizi {
                    attributes["label"] = bizi.inService
                        ? String(parent.biziFocus == .bikes ? bizi.bikesAvailable : bizi.docksAvailable) : "–"
                }
                feature.attributes = attributes
                byMode[stop.mode, default: []].append(feature)
            }
            for mode in TransportMode.allCases {
                guard let source = style.source(withIdentifier: "stops-\(mode.rawValue.lowercased())") as? MLNShapeSource else { continue }
                let shapes: [MLNShape & MLNFeature] = byMode[mode] ?? []
                source.shape = MLNShapeCollectionFeature(shapes: shapes)
            }
        }

        private func updateSelection(style: MLNStyle) {
            guard let source = style.source(withIdentifier: "selected") as? MLNShapeSource else { return }
            guard let key = appliedSelection, let stop = parent.stops.first(where: { $0.key == key }) else {
                source.shape = MLNShapeCollectionFeature(shapes: [])
                return
            }
            let feature = MLNPointFeature()
            feature.coordinate = Self.coordinate(stop.position)
            source.shape = feature
        }

        private func polyline(_ points: [Coordinates], attributes: [String: Any]) -> MLNPolylineFeature? {
            guard points.count >= 2 else { return nil }
            let coordinates = points.map(Self.coordinate)
            let feature = coordinates.withUnsafeBufferPointer { buffer in
                MLNPolylineFeature(coordinates: buffer.baseAddress!, count: UInt(buffer.count))
            }
            feature.attributes = attributes
            return feature
        }

        private func updateRoute(style: MLNStyle) {
            guard let source = style.source(withIdentifier: "route") as? MLNShapeSource,
                  let endsSource = style.source(withIdentifier: "route-ends") as? MLNShapeSource else { return }
            func marker(_ position: Coordinates, kind: String) -> MLNPointFeature {
                let feature = MLNPointFeature()
                feature.coordinate = Self.coordinate(position)
                feature.attributes = ["kind": kind, "icon": "route-\(kind)"]
                return feature
            }
            guard let journey = appliedRoute, let first = journey.legs.first, let last = journey.legs.last else {
                source.shape = MLNShapeCollectionFeature(shapes: [])
                // Sin ruta todavía: sólo origen y destino.
                var ends: [MLNShape & MLNFeature] = []
                if appliedEndpoints.count == 2 {
                    ends = [marker(appliedEndpoints[0], kind: "origin"), marker(appliedEndpoints[1], kind: "destination")]
                } else if let only = appliedEndpoints.first {
                    ends = [marker(only, kind: "destination")]
                }
                endsSource.shape = MLNShapeCollectionFeature(shapes: ends)
                return
            }
            let lines: [MLNShape & MLNFeature] = journey.legs.compactMap { leg in
                polyline(leg.path, attributes: ["mode": leg.mode.rawValue])
            }
            source.shape = MLNShapeCollectionFeature(shapes: lines)
            var ends: [MLNShape & MLNFeature] = [marker(first.from.position, kind: "origin")]
            for (index, leg) in journey.legs.enumerated() where index > 0 && leg.mode != .walk {
                ends.append(marker(leg.from.position, kind: "transfer"))
            }
            for (index, leg) in journey.legs.enumerated() where index < journey.legs.count - 1 && leg.mode != .walk {
                ends.append(marker(leg.to.position, kind: "transfer"))
            }
            ends.append(marker(last.to.position, kind: "destination"))
            endsSource.shape = MLNShapeCollectionFeature(shapes: ends)
        }

        private func updateLine(style: MLNStyle) {
            guard let source = style.source(withIdentifier: "line-route") as? MLNShapeSource else { return }
            guard let line = appliedLine else {
                source.shape = MLNShapeCollectionFeature(shapes: [])
                return
            }
            let shapes: [MLNShape & MLNFeature] = line.shapes.compactMap { polyline($0, attributes: [:]) }
            source.shape = MLNShapeCollectionFeature(shapes: shapes)
            if let layer = style.layer(withIdentifier: "line-route") as? MLNLineStyleLayer {
                let color = UInt32(line.color, radix: 16).map { UIColor(hex: $0) } ?? ModeStyle.uiColor(.bus)
                layer.lineColor = NSExpression(forConstantValue: color)
            }
        }

        private func updatePlaces(style: MLNStyle) {
            guard let source = style.source(withIdentifier: "saved-places") as? MLNShapeSource else { return }
            var features: [MLNShape & MLNFeature] = []
            for place in parent.overlays.places {
                let imageName = "place-\(place.icon)"
                if style.image(forName: imageName) == nil {
                    style.setImage(PlaceIcons.image(for: place.icon), forName: imageName)
                }
                let feature = MLNPointFeature()
                feature.coordinate = Self.coordinate(place.position)
                feature.attributes = ["id": place.id, "name": place.name, "icon": imageName]
                features.append(feature)
            }
            source.shape = MLNShapeCollectionFeature(shapes: features)
        }

        private func updatePin(style: MLNStyle) {
            guard let source = style.source(withIdentifier: "pin") as? MLNShapeSource else { return }
            guard let pin = appliedPin else {
                source.shape = MLNShapeCollectionFeature(shapes: [])
                return
            }
            let feature = MLNPointFeature()
            feature.coordinate = Self.coordinate(pin)
            source.shape = feature
        }

        // MARK: Pulsaciones

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let mapView, recognizer.state == .ended else { return }
            let point = recognizer.location(in: mapView)
            let area = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)

            // Primero las ubicaciones guardadas: son las que ha puesto la persona.
            let placeHits = mapView.visibleFeatures(in: area, styleLayerIdentifiers: ["saved-places"])
            if let id = nearest(placeHits, to: point, in: mapView, key: "id") {
                parent.onSelectPlace(id)
                return
            }
            let hits = mapView.visibleFeatures(in: area, styleLayerIdentifiers: ["stops-bizi", "stops-bus", "stops-tram"])
            parent.onSelect(nearest(hits, to: point, in: mapView, key: "key").flatMap(StopKey.decode))
        }

        private func nearest(_ features: [MLNFeature], to point: CGPoint, in mapView: MLNMapView, key: String) -> String? {
            var best: (value: String, distance: CGFloat)?
            for feature in features {
                guard let value = feature.attribute(forKey: key) as? String,
                      let pointFeature = feature as? MLNPointFeature else { continue }
                let onScreen = mapView.convert(pointFeature.coordinate, toPointTo: mapView)
                let distance = hypot(onScreen.x - point.x, onScreen.y - point.y)
                if best == nil || distance < best!.distance { best = (value, distance) }
            }
            return best?.value
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let mapView, recognizer.state == .began else { return }
            let coordinate = mapView.convert(recognizer.location(in: mapView), toCoordinateFrom: mapView)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onLongPress(Coordinates(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
    }
}
