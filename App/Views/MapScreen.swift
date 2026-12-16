import SwiftUI
import ZazaCore

/// El mapa, en tres modos: normal (buscador y filtros), "Cómo llegar" (origen/destino y panel de
/// rutas) y navegación (tarjeta de lo que toca). Mide lo que tapa cada cosa para que la cámara centre
/// lo importante en la parte que se ve y la brújula no quede debajo de nada.
struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppSettings.showPlacesOnMap) private var showPlaces = true
    @AppStorage(AppSettings.navigation3D) private var tilt = false
    @State private var topHeight: CGFloat = 0
    @State private var bottomHeight: CGFloat = 0
    @State private var panelExpanded = false
    @State private var picking: EndpointTarget?
    @State private var choosingTime = false

    private var navigation: NavigationController { model.navigation }
    /// Hay panel propio abajo (rutas o navegación); si no, su alto medido ya no vale.
    private var panelVisible: Bool { journeyMode || navigation.isActive }
    private var journeyMode: Bool { model.journeyOpen && !navigation.isActive }

    /// La ruta que se dibuja: la que se sigue o la elegida en "Cómo llegar".
    private var route: Journey? {
        if navigation.isActive { return navigation.journey }
        if journeyMode { return model.planner.selected }
        return nil
    }

    /// Origen y destino de "Cómo llegar" aunque aún no haya ruta.
    private var endpoints: [Coordinates] {
        guard journeyMode, route == nil else { return [] }
        return [model.planner.coordinate(of: model.planner.origin ?? .myLocation), model.planner.coordinate(of: model.planner.destination)]
            .compactMap { $0 }
    }

    /// Lo que tapan las hojas del sistema (ficha de parada o de punto), en puntos.
    private func sheetCover(_ height: CGFloat) -> CGFloat {
        switch model.sheet {
        case .stop: return height * 0.42
        case .point: return height * 0.35
        case .search, nil: return 0
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let fullHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            ZStack(alignment: .top) {
                StopMapView(
                    stops: model.stops,
                    stopsVersion: model.stopsVersion,
                    modes: model.visibleModes,
                    biziFocus: navigation.progress?.phase == .cycling ? .docks : model.biziFocus,
                    selectedKey: model.selectedKey,
                    focus: model.focus,
                    showsUserLocation: model.location.isAuthorized,
                    overlays: MapOverlays(
                        route: route,
                        endpoints: endpoints,
                        line: journeyMode || navigation.isActive ? nil : model.lineRoute,
                        places: showPlaces ? model.places.places : [],
                        placesVersion: model.placesVersion * 2 + (showPlaces ? 1 : 0),
                        pin: model.droppedPoint?.position,
                        tracking: navigation.isActive && navigation.followsUser,
                        tilt: tilt
                    ),
                    topInset: topHeight,
                    bottomCover: max(panelVisible ? bottomHeight + proxy.safeAreaInsets.bottom : 0, sheetCover(fullHeight)),
                    navigationInset: navigation.isActive ? bottomHeight + proxy.safeAreaInsets.bottom : 0,
                    onSelect: { key in
                        if key == nil, model.droppedPoint != nil {
                            model.closeSheet()
                        } else {
                            model.openStop(key)
                        }
                    },
                    onSelectPlace: { id in
                        if let place = model.savedPlace(id: id) { model.show(MapPoint(saved: place), zoom: max(place.zoom, 16)) }
                    },
                    onLongPress: { model.dropPin(at: $0) },
                    onTrackingLost: { navigation.followsUser = false }
                )
                .ignoresSafeArea()

                topControls
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .background(GeometryReader { inner in
                        Color.clear.onAppear { topHeight = inner.size.height }
                            .onChange(of: inner.size.height) { _, value in topHeight = value }
                    })

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    mapButtons
                        .padding(.trailing, 12)
                        .padding(.bottom, 10)
                    // El panel puede subir hasta justo debajo de la cabecera (dejando el botón de ubicación).
                    bottomPanel(available: max(proxy.size.height - topHeight - 72, 240))
                        .background(GeometryReader { inner in
                            Color.clear.onAppear { bottomHeight = inner.size.height }
                                .onChange(of: inner.size.height) { _, value in bottomHeight = value }
                        })
                }
            }
        }
        .sheet(item: $picking) { target in
            EndpointPicker(target: target) { picking = nil }
                .environment(model)
        }
        .sheet(isPresented: $choosingTime) {
            DeparturePicker().environment(model)
        }
        .onAppear { if model.location.status == .notDetermined { model.location.request() } }
        .onChange(of: model.journeyOpen) { _, open in
            panelExpanded = false
            // Sin destino, se pide nada más abrir (tras cerrarse cualquier ficha que hubiera abierta).
            if open, model.planner.destination == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if model.journeyOpen && model.planner.destination == nil && model.sheet == nil { picking = .destination }
                }
            }
        }
    }

    // MARK: Arriba

    @ViewBuilder
    private var topControls: some View {
        if navigation.isActive {
            ModeFilterBar(modes: bindableModes)
        } else if journeyMode {
            JourneyHeader(picking: $picking, choosingTime: $choosingTime)
        } else {
            VStack(spacing: 8) {
                searchBar
                ModeFilterBar(modes: bindableModes)
                if model.visibleModes.contains(.bizi) {
                    Picker("bizi.focus", selection: Binding(get: { model.biziFocus }, set: { model.biziFocus = $0 })) {
                        Text("bizi.focus.bikes").tag(BiziFocus.bikes)
                        Text("bizi.focus.docks").tag(BiziFocus.docks)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                    .padding(2)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                statusPill
                if let line = model.lineRoute {
                    LineBanner(route: line)
                }
            }
        }
    }

    private var bindableModes: Binding<Set<TransportMode>> {
        Binding(get: { model.visibleModes }, set: { model.visibleModes = $0 })
    }

    private var searchBar: some View {
        Button {
            model.sheet = .search
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                Text("search.place_hint").foregroundStyle(Color.textSecondary).lineLimit(1)
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isSearchField)
    }

    /// Aviso breve si algún listado no se ha podido actualizar.
    @ViewBuilder
    private var statusPill: some View {
        if model.isRefreshing && model.stops.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                Text("map.loading").font(.footnote)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
        } else if let error = model.lastError {
            Button {
                Task { await model.refresh(force: true) }
            } label: {
                Label {
                    Text(error.shortKey)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("map.retry_hint"))
        } else if model.visibleModes.contains(.tram) && model.tramBoardFailing {
            Label("map.tram_failing", systemImage: "tram.fill")
                .font(.footnote)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
        }
    }

    // MARK: Abajo

    private var mapButtons: some View {
        HStack {
            Spacer()
            VStack(spacing: 10) {
                if navigation.isActive {
                    if !navigation.followsUser {
                        mapButton(systemImage: "location.north.line.fill", label: "nav.recenter") {
                            navigation.followsUser = true
                        }
                    }
                } else if journeyMode {
                    mapButton(systemImage: "location.fill", label: "map.my_location", action: locate)
                } else {
                    mapButton(systemImage: "location.fill", label: "map.my_location", action: locate)
                    mapButton(systemImage: "arrow.clockwise", label: "map.refresh") {
                        Task { await model.refresh(force: true) }
                    }
                    Button {
                        model.openJourney()
                    } label: {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(Color.accentColor, in: Circle())
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("journey.title"))
                }
            }
        }
    }

    @ViewBuilder
    private func bottomPanel(available: CGFloat) -> some View {
        if navigation.isActive {
            NavigationCard()
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
        } else if journeyMode {
            JourneyPanel(available: available, expanded: $panelExpanded, picking: $picking)
        }
    }

    private func mapButton(systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 46, height: 46)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func locate() {
        if model.location.isDenied || model.location.status == .notDetermined {
            model.location.request()
        }
        if let here = model.location.coordinate {
            model.focus = FocusRequest(coordinate: here, zoom: 16)
        }
    }
}

/// El recorrido de una línea de bus que se está viendo, con su destino y para quitarlo.
private struct LineBanner: View {
    @Environment(AppModel.self) private var model
    let route: LineRoute

    var body: some View {
        HStack(spacing: 10) {
            LineChip(line: route.line, mode: .bus)
            VStack(alignment: .leading, spacing: 1) {
                Text("line.title \(route.line)").font(.subheadline.weight(.semibold))
                if !route.headsigns.isEmpty {
                    Text(route.headsigns.prefix(2).map { "→ \($0)" }.joined(separator: "  "))
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Button {
                model.hideLine()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.textSecondary)
            }
            .accessibilityLabel(Text("line.close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
