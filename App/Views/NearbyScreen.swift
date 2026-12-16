import SwiftUI
import ZazaCore

/// Paradas ordenadas por cercanía, con búsqueda por nombre, número de poste o línea.
struct NearbyScreen: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    private var results: [RankedStop] {
        model.searchIndex.search(
            query: query,
            modes: model.visibleModes,
            from: model.location.coordinate ?? .zaragozaCentre,
            limit: 100
        )
    }

    var body: some View {
        @Bindable var bindable = model
        NavigationStack {
            List {
                Section {
                    ModeFilterBar(modes: $bindable.visibleModes)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                let ranked = results
                if ranked.isEmpty {
                    Text(LocalizedStringKey(model.stops.isEmpty ? "nearby.loading" : "search.no_results"))
                        .foregroundStyle(Color.textSecondary)
                } else {
                    ForEach(ranked, id: \.stop.key) { item in
                        Button {
                            model.select(item.stop)
                        } label: {
                            StopRowLabel(
                                stop: item.stop,
                                distance: model.location.coordinate == nil ? nil : item.distanceMeters
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(Text("nav.nearby"))
            .searchable(text: $query, prompt: Text("search.hint"))
            .refreshable { await model.refresh(force: true) }
        }
    }
}
