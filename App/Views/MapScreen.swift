import SwiftUI
import ZazaCore

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppSettings.showPlacesOnMap) private var showPlaces = true
    @AppStorage(AppSettings.navigation3D) private var tilt = false

    private var navigation: NavigationController { model.navigation }

    /// La ruta que se dibuja: la que se sigue o la que se mira en "Cómo llegar".
    private var route: Journey? {
        if navigation.isActive { return navigation.journey }
        if model.sheet == .journey { return model.planner.selected }
        return nil
    }

    private var overlays: MapOverlays {
        MapOverlays(
            route: route,
            line: model.lineRoute,
            places: showPlaces ? model.places.places : [],
            placesVersion: model.placesVersion * 2 + (showPlaces ? 1 : 0),
            pin: model.droppedPoint?.position,
            tracking: navigation.isActive && navigation.followsUser,
            tilt: tilt
        )
    }

    var body: some View {
        @Bindable var bindable = model
        return ZStack {
            StopMapView(
                stops: model.stops,
                stopsVersion: model.stopsVersion,
                modes: model.visibleModes,
                biziFocus: navigation.progress?.phase == .cycling ? .docks : model.biziFocus,
                selectedKey: model.selectedKey,
                focus: model.focus,
                showsUserLocation: model.location.isAuthorized,
                overlays: overlays,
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
            .ignoresSafeArea(edges: .top)

            VStack(spacing: 8) {
                if !navigation.isActive {
                    searchBar
                }
                ModeFilterBar(modes: $bindable.visibleModes)
                if model.visibleModes.contains(.bizi) && !navigation.isActive {
                    Picker("bizi.focus", selection: $bindable.biziFocus) {
                        Text("bizi.focus.bikes").tag(BiziFocus.bikes)
                        Text("bizi.focus.docks").tag(BiziFocus.docks)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                    .padding(2)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                statusPill
                if let line = model.lineRoute {
                    LineBanner(route: line)
                }
                Spacer()
            }
            .padding(.top, 8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)

            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Spacer()
                    VStack(spacing: 10) {
                        if navigation.isActive && !navigation.followsUser {
                            mapButton(systemImage: "location.north.line.fill", label: "nav.recenter") {
                                navigation.followsUser = true
                            }
                        } else if !navigation.isActive {
                            mapButton(systemImage: "location.fill", label: "map.my_location", action: locate)
                            mapButton(systemImage: "arrow.triangle.turn.up.right.diamond.fill", label: "journey.title") {
                                if model.planner.origin == nil { model.planner.origin = .myLocation }
                                model.sheet = .journey
                            }
                            mapButton(systemImage: "arrow.clockwise", label: "map.refresh") {
                                Task { await model.refresh(force: true) }
                            }
                        }
                    }
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
                }
                if navigation.isActive {
                    NavigationCard()
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
            }
        }
        .onAppear { if model.location.status == .notDetermined { model.location.request() } }
    }

    private var searchBar: some View {
        Button {
            model.sheet = .search
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("search.place_hint").foregroundStyle(.secondary)
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule())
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

    private func mapButton(systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 46, height: 46)
                .background(.regularMaterial, in: Circle())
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
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button {
                model.hideLine()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel(Text("line.close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
