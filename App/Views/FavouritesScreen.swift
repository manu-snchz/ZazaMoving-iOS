import SwiftUI
import ZazaCore

struct FavouritesScreen: View {
    @Environment(AppModel.self) private var model

    /// Arrastrar para reordenar sólo tiene sentido en "tu orden", no cuando se ordena por cercanía.
    private var mover: ((IndexSet, Int) -> Void)? {
        if model.favouritesNearbyFirst { return nil }
        return { offsets, destination in model.moveFavourites(from: offsets, to: destination) }
    }

    @State private var segment: Segment = .stops

    enum Segment: String, CaseIterable {
        case stops, places
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("favourites.section", selection: $segment) {
                    Text("favourites.section.stops").tag(Segment.stops)
                    Text("favourites.section.places").tag(Segment.places)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)
                if segment == .stops {
                    stopsList
                } else {
                    PlacesList()
                }
            }
            .navigationTitle(Text("nav.favourites"))
        }
    }

    private var stopsList: some View {
            let stops = model.favouriteStops
            return Group {
                if stops.isEmpty {
                    ContentUnavailableView {
                        Label("favourites.empty.title", systemImage: "star")
                    } description: {
                        Text("favourites.empty")
                    }
                } else {
                    List {
                        ForEach(stops) { stop in
                            Button {
                                model.select(stop)
                            } label: {
                                FavouriteRow(stop: stop, distance: model.distance(to: stop))
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { model.removeFavourites(at: $0) }
                        .onMove(perform: mover)
                    }
                    .refreshable { await model.refresh(force: true) }
                }
            }
            .toolbar {
                if !stops.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            model.setFavouritesNearbyFirst(!model.favouritesNearbyFirst)
                        } label: {
                            Label(
                                LocalizedStringKey(model.favouritesNearbyFirst ? "favourites.sort.nearby" : "favourites.sort.mine"),
                                systemImage: model.favouritesNearbyFirst ? "location" : "line.3.horizontal"
                            )
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) { EditButton() }
                }
            }
    }
}

/// Una parada favorita con sus próximos pasos (o las bicis, en Bizi).
private struct FavouriteRow: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    let distance: Double?
    @State private var loader = ArrivalsLoader()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StopRowLabel(stop: stop, distance: distance)
            if stop.mode != .bizi { arrivals }
        }
        .padding(.vertical, 4)
        .task(id: stop.key) {
            await loader.run(stop, repository: model.arrivalsRepository, interval: .seconds(30))
        }
    }

    @ViewBuilder
    private var arrivals: some View {
        switch loader.phase {
        case .loading:
            Text("favourites.loading").font(.footnote).foregroundStyle(Color.textSecondary)
        case .loaded(let value):
            list(value)
        case .failed(let error, let last):
            if let last { list(last) } else {
                Text(error.shortKey).font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func list(_ value: StopArrivals) -> some View {
        let next = Array(value.sorted().prefix(3))
        if next.isEmpty {
            Text("favourites.no_times").font(.footnote).foregroundStyle(Color.textSecondary)
        } else {
            VStack(spacing: 6) {
                ForEach(Array(next.enumerated()), id: \.offset) { _, arrival in
                    ArrivalRow(arrival: arrival, mode: stop.mode, isSchedule: value.source.isSchedule)
                        .font(.subheadline)
                }
            }
        }
    }
}
