import SwiftUI
import ZazaCore

/// Ficha de un punto: resultado de búsqueda, punto pulsado en el mapa o ubicación guardada.
struct PlaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let point: MapPoint

    @State private var details: PoiDetails?
    @State private var editing: SavedPlace?
    @State private var confirmingDelete = false

    private var saved: SavedPlace? { model.savedPlace(matching: point) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                actions
                if let details, !details.isEmpty { detailsView(details) }
                nearbyStops
                if let saved { savedInfo(saved) }
            }
            .padding(.horizontal)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .presentationDetents([.fraction(0.35), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.35)))
        .presentationContentInteraction(.resizes)
        .presentationDragIndicator(.visible)
        .task(id: point.osmRef) {
            details = nil
            if let ref = point.osmRef { details = await model.geocode.details(ref) }
        }
        .sheet(item: $editing) { place in
            PlaceEditor(place: place, isNew: model.savedPlace(id: place.id) == nil)
        }
        .confirmationDialog(Text("place.delete_title \(saved?.name ?? point.name)"), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("place.delete", role: .destructive) {
                if let saved {
                    model.editPlaces { $0.remove(id: saved.id) }
                    model.closeSheet()
                }
            }
        }
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: saved.map { PlaceIcons.symbol($0.icon) } ?? "mappin")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(saved == nil ? Color.red : PlaceIcons.color, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(saved?.name ?? point.name).font(.title3.weight(.semibold))
                    if point.resolving { ProgressView().controlSize(.small) }
                }
                let subtitle = [point.category, point.detail.isEmpty ? saved?.address : point.detail]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Color.textSecondary)
                }
                if let here = model.location.coordinate {
                    Text(verbatim: formatDistance(here.distance(to: point.position)))
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Button {
                model.closeSheet()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("common.close"))
        }
    }

    // MARK: Botones

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    model.directions(to: point)
                } label: {
                    Label("place.directions_short", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .buttonStyle(.borderedProminent)

                if let saved {
                    Button {
                        editing = saved
                    } label: {
                        Label("place.edit", systemImage: "pencil")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        editing = SavedPlace(
                            name: point.resolving ? "" : point.name, position: point.position,
                            zoom: 17, address: point.detail
                        )
                    } label: {
                        Label("place.save", systemImage: "bookmark")
                    }
                    .buttonStyle(.bordered)
                }

                ShareLink(item: shareURL, subject: Text(point.name), message: Text(point.name)) {
                    Label("place.share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)

                Menu {
                    Button {
                        openURL(appleMapsURL)
                    } label: {
                        Label("place.open_maps", systemImage: "map")
                    }
                    Button {
                        openURL(shareURL)
                    } label: {
                        Label("place.open_osm", systemImage: "globe")
                    }
                    if let search = webSearchURL {
                        Button {
                            openURL(search)
                        } label: {
                            Label("place.search_web", systemImage: "magnifyingglass")
                        }
                    }
                } label: {
                    Label("place.more", systemImage: "ellipsis.circle")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var shareURL: URL {
        let lat = String(format: "%.6f", point.position.latitude)
        let lon = String(format: "%.6f", point.position.longitude)
        if let ref = point.osmRef, let url = URL(string: "https://www.openstreetmap.org/\(ref)") { return url }
        return URL(string: "https://www.openstreetmap.org/?mlat=\(lat)&mlon=\(lon)#map=18/\(lat)/\(lon)")!
    }

    private var appleMapsURL: URL {
        var components = URLComponents(string: "https://maps.apple.com/")!
        components.queryItems = [
            URLQueryItem(name: "ll", value: "\(point.position.latitude),\(point.position.longitude)"),
            URLQueryItem(name: "q", value: point.name),
        ]
        return components.url!
    }

    private var webSearchURL: URL? {
        var components = URLComponents(string: "https://duckduckgo.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: "\(point.name) Zaragoza")]
        return point.resolving ? nil : components?.url
    }

    // MARK: Datos del sitio (OpenStreetMap)

    private func detailsView(_ details: PoiDetails) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let hours = details.openingHours {
                Label(Pois.readableHours(hours), systemImage: "clock")
            }
            if let phone = details.phone {
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    Link(destination: url) { Label("place.call \(phone)", systemImage: "phone") }
                }
            }
            if let website = details.website, let url = URL(string: website.hasPrefix("http") ? website : "https://\(website)") {
                Link(destination: url) { Label("place.website", systemImage: "safari") }
            }
            if let cuisine = details.cuisine {
                Label(cuisine.replacingOccurrences(of: ";", with: ", ").replacingOccurrences(of: "_", with: " "), systemImage: "fork.knife")
            }
            if details.wheelchair == true {
                Label("place.accessible", systemImage: "figure.roll")
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Paradas cercanas

    private var nearbyStops: some View {
        let near: [NearbyStop] = TransportMode.allCases.flatMap { mode in
            model.stops
                .filter { $0.mode == mode }
                .map { NearbyStop(stop: $0, meters: $0.position.distance(to: point.position)) }
                .filter { $0.meters < 500 }
                .sorted { $0.meters < $1.meters }
                .prefix(mode == .bus ? 3 : 2)
        }
        return Group {
            if !near.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("place.nearby_stops").font(.headline)
                    ForEach(near) { item in
                        Button {
                            model.select(item.stop)
                        } label: {
                            StopRowLabel(stop: item.stop, distance: item.meters)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func savedInfo(_ place: SavedPlace) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !place.folder.isEmpty {
                Label(place.folder, systemImage: "folder")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
            }
            Button("place.delete", role: .destructive) { confirmingDelete = true }
        }
    }
}

private struct NearbyStop: Identifiable {
    let stop: Stop
    let meters: Double
    var id: StopKey { stop.key }
}
