import SwiftUI
import ZazaCore

/// Ficha de una parada: tiempos en directo (bus y tranvía) o disponibilidad (Bizi).
///
/// Deslizar hacia abajo encoge o cierra la hoja; para recargar hay un botón (antes "tirar para
/// recargar" se quedaba con el gesto y no dejaba cerrarla). Los tiempos se recargan solos cada 15 s.
struct StopSheet: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    @State private var loader = ArrivalsLoader()
    @State private var detent: PresentationDetent = .fraction(0.42)
    @State private var reloading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                actions
                if stop.mode == .bizi { biziContent } else { arrivalsContent }
                StopAlerts(stop: stop)
                if stop.mode == .bus && !stop.lines.isEmpty { linesSection }
            }
            .padding(.horizontal)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.fraction(0.42), .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        .presentationContentInteraction(.resizes)
        .presentationDragIndicator(.visible)
        .task(id: stop.key) {
            await loader.run(stop, repository: model.arrivalsRepository)
        }
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            ModeBadge(mode: stop.mode, size: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(stop.name).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                subtitle
            }
            Spacer(minLength: 0)
            Button {
                model.toggleFavourite(stop.key)
            } label: {
                Image(systemName: model.isFavourite(stop.key) ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(model.isFavourite(stop.key) ? Color.yellow : Color.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(LocalizedStringKey(model.isFavourite(stop.key) ? "favourite.remove" : "favourite.add")))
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

    @ViewBuilder
    private var subtitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let number = stop.number {
                if stop.mode == .bizi {
                    Text("bizi.station_number \(number)")
                } else {
                    Text("stop.post \(number)")
                }
            }
            if let direction = stop.tramDirection {
                Text(LocalizedStringKey(direction == .magoDeOz ? "tram.towards.mago" : "tram.towards.academia"))
            }
            if let distance = model.distance(to: stop) {
                Text(verbatim: formatDistance(distance))
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.textSecondary)
    }

    // MARK: Botones

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    model.directions(to: stop)
                } label: {
                    Label("place.directions_short", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task {
                        reloading = true
                        if stop.mode == .bizi {
                            await model.refreshBizi()
                        } else {
                            await loader.load(stop, repository: model.arrivalsRepository, force: true)
                        }
                        reloading = false
                    }
                } label: {
                    if reloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("map.refresh", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(reloading)

                trackButton

                ShareLink(item: shareText) {
                    Label("place.share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var shareText: String {
        let lat = String(format: "%.6f", stop.position.latitude)
        let lon = String(format: "%.6f", stop.position.longitude)
        return "\(stop.name) — https://www.openstreetmap.org/?mlat=\(lat)&mlon=\(lon)#map=18/\(lat)/\(lon)"
    }

    // MARK: Bizi

    @ViewBuilder
    private var biziContent: some View {
        BiziCounts(stop: stop)
        if let bizi = stop.bizi {
            if bizi.inService {
                Text("bizi.total_docks \(bizi.totalDocks)").font(.footnote).foregroundStyle(Color.textSecondary)
            }
            if let updated = bizi.lastUpdated, let time = updated.split(separator: "T").last?.prefix(5) {
                Text("bizi.last_update \(String(time))").font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    // MARK: Bus y tranvía

    @ViewBuilder
    private var arrivalsContent: some View {
        switch loader.phase {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("arrivals.loading").foregroundStyle(Color.textSecondary)
            }
        case .loaded(let arrivals):
            arrivalsList(arrivals)
        case .failed(let error, let last):
            if let last { arrivalsList(last) }
            errorView(error, hasData: last != nil)
        }
    }

    private func arrivalsList(_ arrivals: StopArrivals) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("arrivals.title").font(.headline)
            if arrivals.arrivals.isEmpty {
                Text("arrivals.empty").foregroundStyle(Color.textSecondary)
            } else {
                VStack(spacing: 14) {
                    ForEach(Array(arrivals.sorted().enumerated()), id: \.offset) { _, arrival in
                        ArrivalRow(arrival: arrival, mode: stop.mode, isSchedule: arrivals.source.isSchedule)
                    }
                }
            }
            if arrivals.source.isSchedule {
                Label("arrivals.schedule_note", systemImage: "clock")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
            }
            ForEach(arrivals.messages, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            }
            if let updatedAt = loader.updatedAt {
                HStack(spacing: 4) {
                    Text("arrivals.updated")
                    Text(updatedAt, style: .time)
                }
                .font(.caption)
                .foregroundStyle(Color.textTertiary)
            }
        }
    }

    private func errorView(_ error: DataError, hasData: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(error.messageKey)
            } icon: {
                Image(systemName: "wifi.exclamationmark")
            }
            .font(.subheadline)
            .foregroundStyle(Color.textSecondary)
            if error != .noLiveTimes(.ruralBus) && error != .noLiveTimes(.notPublished) {
                Button("common.retry") {
                    Task { await loader.load(stop, repository: model.arrivalsRepository, force: true) }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: Líneas

    private var linesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("stop.lines_title").font(.headline)
            Text("stop.lines_hint").font(.caption).foregroundStyle(Color.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(stop.lines, id: \.self) { line in
                    Button {
                        model.showLine(line)
                        detent = .fraction(0.42)
                    } label: {
                        LineChip(line: line, mode: .bus)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("line.show_route \(line)"))
                }
            }
        }
    }

    // MARK: Live Activity

    @ViewBuilder
    private var trackButton: some View {
        if LiveActivityController.isAvailable && stop.mode != .bizi {
            let tracking = model.liveActivities.isTracking(stop.key)
            Button {
                Task {
                    if tracking {
                        await model.liveActivities.end()
                    } else {
                        await model.liveActivities.start(stop: stop, arrivals: model.arrivalsRepository)
                    }
                }
            } label: {
                Label(LocalizedStringKey(tracking ? "live.stop" : "live.start_short"), systemImage: tracking ? "pin.slash" : "pin")
            }
            .buttonStyle(.bordered)
        }
    }
}
