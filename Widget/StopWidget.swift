import AppIntents
import SwiftUI
import WidgetKit
import ZazaCore

// MARK: - Configuración: qué parada enseña el widget

struct SelectStopIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "widget.select_stop"
    static let description = IntentDescription("widget.select_stop.description")

    @Parameter(title: "widget.stop")
    var stop: StopEntity?
}

// MARK: - Datos

struct StopEntry: TimelineEntry {
    struct Row: Hashable {
        var line: String
        var destination: String
        /// Minutos desde la lectura; `nil` = sin estimación.
        var minutes: Int?
    }

    var date: Date
    var stop: Stop?
    var rows: [Row] = []
    /// Minutos transcurridos desde la lectura hasta `date` (cada entrada avanza un minuto).
    var elapsedMinutes = 0
    var isSchedule = false
    var failed = false

    struct VisibleRow {
        var row: Row
        var remaining: Int?
    }

    /// Minutos que faltan en `date`; las llegadas ya pasadas desaparecen.
    var visibleRows: [VisibleRow] {
        var result: [VisibleRow] = []
        for row in rows {
            guard let minutes = row.minutes else {
                result.append(VisibleRow(row: row, remaining: nil))
                continue
            }
            let remaining = minutes - elapsedMinutes
            if remaining >= 0 { result.append(VisibleRow(row: row, remaining: remaining)) }
        }
        return result
    }
}

struct StopProvider: AppIntentTimelineProvider {
    private static let steps = 6

    func placeholder(in context: Context) -> StopEntry {
        StopEntry(
            date: Date(),
            stop: Stop(
                key: StopKey(mode: .bus, apiId: "tuzsa-0"), name: "Plaza del Pilar",
                position: .zaragozaCentre, lines: ["35"], number: "0"
            ),
            rows: [
                .init(line: "35", destination: "Valdespartera", minutes: 3),
                .init(line: "N4", destination: "Centro", minutes: 8),
            ]
        )
    }

    func snapshot(for configuration: SelectStopIntent, in context: Context) async -> StopEntry {
        if context.isPreview { return placeholder(in: context) }
        let entries = await load(configuration)
        return entries.first ?? placeholder(in: context)
    }

    func timeline(for configuration: SelectStopIntent, in context: Context) async -> Timeline<StopEntry> {
        let entries = await load(configuration)
        let refresh = Date().addingTimeInterval(TimeInterval(Self.steps * 60))
        return Timeline(entries: entries, policy: .after(refresh))
    }

    /// Lee la parada elegida (o la primera favorita) y genera una entrada por minuto.
    private func load(_ configuration: SelectStopIntent) async -> [StopEntry] {
        let storage = SharedStorage()
        let now = Date()
        let key = configuration.stop.flatMap { StopKey.decode($0.id) } ?? storage.favourites.first
        guard let key, let cached = storage.allCachedStops().first(where: { $0.key == key }) else {
            return [StopEntry(date: now, stop: nil)]
        }

        let remote = ZaragozaRemoteSource()
        if key.mode == .bizi {
            var stop = cached
            if case .success(let stations) = await remote.biziStations(),
               let fresh = stations.first(where: { $0.key == key }) {
                stop = fresh
            }
            return [StopEntry(date: now, stop: stop)]
        }

        let repository = ArrivalsRepository(remote: remote, tramStopIds: { storage.loadStops(.tram).map { $0.key.apiId } })
        switch await repository.arrivals(for: cached, force: true) {
        case .success(let result):
            let rows = result.sorted().prefix(4).map {
                StopEntry.Row(line: $0.line, destination: $0.destination, minutes: $0.estimate.minutes)
            }
            return (0..<Self.steps).map { step in
                StopEntry(
                    date: now.addingTimeInterval(TimeInterval(step * 60)), stop: cached, rows: Array(rows),
                    elapsedMinutes: step, isSchedule: result.source.isSchedule
                )
            }
        case .failure:
            return [StopEntry(date: now, stop: cached, failed: true)]
        }
    }
}

// MARK: - Vistas

struct StopWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StopEntry

    var body: some View {
        Group {
            if let stop = entry.stop {
                content(stop)
            } else {
                Label("widget.empty", systemImage: "star")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(entry.stop.flatMap { URL(string: "zazamoving://stop/\($0.key.encode())") })
    }

    @ViewBuilder
    private func content(_ stop: Stop) -> some View {
        switch family {
        case .accessoryInline:
            inline(stop)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.name).font(.headline).lineLimit(1)
                rowsView(stop, limit: 2, compact: true)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: WidgetPalette.symbol(stop.mode.rawValue))
                        .foregroundStyle(WidgetPalette.color(stop.mode.rawValue))
                    Text(stop.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                rowsView(stop, limit: family == .systemSmall ? 3 : 4, compact: family == .systemSmall)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func inline(_ stop: Stop) -> some View {
        if let bizi = stop.bizi {
            Label("\(bizi.bikesAvailable) / \(bizi.docksAvailable)", systemImage: "bicycle")
        } else if let first = entry.visibleRows.first {
            Label {
                Text("\(first.row.line) · \(minutesText(first.remaining))")
            } icon: {
                Image(systemName: WidgetPalette.symbol(stop.mode.rawValue))
            }
        } else {
            Text(stop.name)
        }
    }

    @ViewBuilder
    private func rowsView(_ stop: Stop, limit: Int, compact: Bool) -> some View {
        if let bizi = stop.bizi {
            HStack(spacing: 18) {
                counter(bizi.bikesAvailable, "bizi.bikes")
                counter(bizi.docksAvailable, "bizi.docks")
            }
        } else if entry.failed {
            Text("widget.no_data").font(.footnote).foregroundStyle(.secondary)
        } else if entry.visibleRows.isEmpty {
            Text("widget.no_arrivals").font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                ForEach(Array(entry.visibleRows.prefix(limit).enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 6) {
                        LineTag(line: item.row.line, mode: stop.mode.rawValue)
                        if !compact {
                            Text(item.row.destination).font(.caption).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(minutesText(item.remaining))
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private func counter(_ value: Int, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func minutesText(_ minutes: Int?) -> String {
        guard let minutes else { return "–" }
        return minutes == 0 ? String(localized: "arrival.now_short") : "\(minutes) min"
    }
}

struct StopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "StopWidget", intent: SelectStopIntent.self, provider: StopProvider()) { entry in
            StopWidgetView(entry: entry)
        }
        .configurationDisplayName("widget.name")
        .description("widget.description")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
