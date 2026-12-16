import SwiftUI
import ZazaCore

/// Lo elegido en el buscador.
enum SearchPick {
    case myLocation
    case point(MapPoint)
    case stop(Stop)
}

/// Busca a la vez en las ubicaciones guardadas, las paradas y las direcciones de OpenStreetMap
/// (Photon mientras se escribe; Nominatim, más a fondo, al pulsar "Buscar").
struct PlaceSearchView: View {
    @Environment(AppModel.self) private var model
    var allowsMyLocation = false
    let onPick: (SearchPick) -> Void

    @State private var query = ""
    @State private var addresses: [PlaceResult] = []
    @State private var thorough: [PlaceResult] = []
    @State private var searching = false
    @State private var failed = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private var savedMatches: [SavedPlace] {
        trimmed.isEmpty ? Array(model.places.places.prefix(8)) : Array(model.places.search(trimmed).prefix(8))
    }

    private var stopMatches: [RankedStop] {
        guard trimmed.count >= 2 else { return [] }
        return model.searchIndex.search(
            query: trimmed, modes: Set(TransportMode.allCases), from: model.location.coordinate ?? .zaragozaCentre, limit: 6
        )
    }

    var body: some View {
        List {
            if allowsMyLocation {
                Button {
                    onPick(.myLocation)
                } label: {
                    Label("search.my_location", systemImage: "location.fill")
                }
            }
            let saved = savedMatches
            if !saved.isEmpty {
                Section("search.saved") {
                    ForEach(saved) { place in
                        Button {
                            onPick(.point(MapPoint(saved: place)))
                        } label: {
                            PlaceRow(icon: PlaceIcons.symbol(place.icon), tint: PlaceIcons.color, name: place.name,
                                     detail: place.folder.isEmpty ? place.address : place.folder)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            let stops = stopMatches
            if !stops.isEmpty {
                Section("search.stops") {
                    ForEach(stops, id: \.stop.key) { item in
                        Button {
                            onPick(.stop(item.stop))
                        } label: {
                            StopRowLabel(stop: item.stop, distance: model.location.coordinate == nil ? nil : item.distanceMeters)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !trimmed.isEmpty {
                Section {
                    ForEach(merged) { result in
                        Button {
                            onPick(.point(MapPoint(result: result)))
                        } label: {
                            PlaceRow(icon: "mappin.circle.fill", tint: .red, name: result.name,
                                     detail: [result.category, result.detail.isEmpty ? nil : result.detail].compactMap { $0 }.joined(separator: " · "))
                        }
                        .buttonStyle(.plain)
                    }
                    if searching {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("search.searching").foregroundStyle(Color.textSecondary)
                        }
                    } else if merged.isEmpty {
                        Text(LocalizedStringKey(failed ? "search.failed" : "search.nothing")).foregroundStyle(Color.textSecondary)
                    }
                    if thorough.isEmpty && !searching {
                        Button {
                            Task { await searchThoroughly() }
                        } label: {
                            Label("search.more", systemImage: "magnifyingglass")
                        }
                    }
                } header: {
                    Text("search.addresses")
                } footer: {
                    Text("search.osm_credit")
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("search.place_hint"))
        .onSubmit(of: .search) { Task { await searchThoroughly() } }
        .task(id: trimmed) {
            thorough = []
            guard trimmed.count >= 3 else {
                addresses = []
                return
            }
            // Se espera a que se deje de escribir.
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            searching = true
            let outcome = await model.geocode.search(trimmed, near: model.location.coordinate ?? .zaragozaCentre)
            if Task.isCancelled { return }
            searching = false
            failed = outcome.error != nil
            addresses = outcome.value ?? []
        }
    }

    /// Photon y Nominatim juntos, sin repetir.
    private var merged: [PlaceResult] {
        var seen = Set<String>()
        return (addresses + thorough).filter { seen.insert("\($0.name)|\(Int($0.position.latitude * 2000))|\(Int($0.position.longitude * 2000))").inserted }
    }

    private func searchThoroughly() async {
        guard trimmed.count >= 2 else { return }
        searching = true
        let outcome = await model.geocode.searchThoroughly(trimmed)
        searching = false
        thorough = outcome.value ?? []
        if outcome.error != nil && addresses.isEmpty { failed = true }
    }
}

struct PlaceRow: View {
    let icon: String
    let tint: Color
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(2)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// La hoja del buscador del mapa.
struct SearchSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            PlaceSearchView { pick in
                switch pick {
                case .myLocation: model.closeSheet()
                case .point(let point): model.show(point)
                case .stop(let stop):
                    model.selectedTab = .map
                    model.select(stop)
                }
            }
            .navigationTitle(Text("search.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { model.closeSheet() }
                }
            }
        }
        .presentationDetents([.large])
    }
}
