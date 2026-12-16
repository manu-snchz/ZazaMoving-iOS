import SwiftUI
import ZazaCore

/// Avisos del servicio: incidencias de los paneles del tranvía y alteraciones de Avanza.
/// Los que tocan a las líneas de tus paradas favoritas van primero.
struct AlertsScreen: View {
    @Environment(AppModel.self) private var model

    private var tram: [ServiceAlert] { model.activeAlerts.filter { $0.source == .tram } }
    private var bus: [ServiceAlert] { model.activeAlerts.filter { $0.source == .bus } }

    private var yours: [ServiceAlert] {
        let lines = Array(model.favouriteLines)
        guard !lines.isEmpty else { return [] }
        return bus.filter { Alerts.affects($0, lines: lines) }
    }

    var body: some View {
        NavigationStack {
            List {
                let mine = yours
                if !mine.isEmpty {
                    Section("alerts.your_lines") {
                        ForEach(mine) { AlertRow(alert: $0) }
                    }
                }
                Section {
                    if tram.isEmpty {
                        emptyRow(.tram)
                    } else {
                        ForEach(tram) { AlertRow(alert: $0) }
                    }
                } header: {
                    Label("alerts.section_tram", systemImage: "tram.fill")
                } footer: {
                    footer(.tram)
                }
                Section {
                    let others = bus.filter { alert in !mine.contains(alert) }
                    if others.isEmpty && mine.isEmpty {
                        emptyRow(.bus)
                    } else {
                        ForEach(others) { AlertRow(alert: $0) }
                    }
                } header: {
                    Label("alerts.section_bus", systemImage: "bus.fill")
                } footer: {
                    footer(.bus)
                }
            }
            .navigationTitle(Text("nav.alerts"))
            .refreshable { await model.refreshAlerts(force: true) }
            .overlay {
                if model.alertsLoading && model.alerts.alerts.isEmpty && model.alerts.fetchedAt.isEmpty {
                    ProgressView("alerts.loading")
                }
            }
        }
        .onAppear { if model.selectedTab == .alerts { model.markAlertsSeen() } }
        .onChange(of: model.selectedTab) { _, tab in if tab == .alerts { model.markAlertsSeen() } }
        .onChange(of: model.alerts) { _, _ in if model.selectedTab == .alerts { model.markAlertsSeen() } }
    }

    @ViewBuilder
    private func emptyRow(_ source: AlertSource) -> some View {
        if model.alerts.fetched(source) == nil {
            Text(LocalizedStringKey(model.alertFailures[source] != nil ? "alerts.never_loaded" : "alerts.loading"))
                .foregroundStyle(Color.textSecondary)
        } else {
            Text(LocalizedStringKey(source == .tram ? "alerts.tram_none" : "alerts.bus_none")).foregroundStyle(Color.textSecondary)
        }
    }

    @ViewBuilder
    private func footer(_ source: AlertSource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(source == .tram ? "alerts.source_tram" : "alerts.source_bus"))
            if let fetched = model.alerts.fetched(source) {
                HStack(spacing: 4) {
                    Text("alerts.updated")
                    Text(fetched, style: .time)
                    if let error = model.alertFailures[source] {
                        Text(verbatim: "·")
                        Text(error.shortKey)
                    }
                }
            }
        }
    }
}

/// Un aviso: título, líneas, cuándo y el texto (plegado si es largo).
struct AlertRow: View {
    let alert: ServiceAlert
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: alert.source == .tram ? "exclamationmark.triangle.fill" : "arrow.triangle.branch")
                    .foregroundStyle(alert.source == .tram ? Color.orange : ModeStyle.color(.bus))
                Text(alert.title).font(.subheadline.weight(.semibold))
            }
            if !alert.lines.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(alert.lines, id: \.self) { line in
                            LineChip(line: line, mode: alert.source == .tram ? .tram : .bus)
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                if alert.source == .tram {
                    Text("alerts.kind_tram")
                } else if let date = alert.publishedAt {
                    Text("alerts.kind_bus")
                    Text(date, format: .dateTime.day().month().hour().minute())
                } else {
                    Text("alerts.kind_bus")
                }
            }
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            if !alert.stops.isEmpty {
                Text("alerts.at_stops \(alert.stops.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            if !alert.body.isEmpty {
                Text(alert.body)
                    .font(.footnote)
                    .lineLimit(expanded ? nil : 3)
                    .onTapGesture { withAnimation { expanded.toggle() } }
            }
            if let link = alert.url, let url = URL(string: link) {
                Link(destination: url) {
                    Label("alerts.more_info", systemImage: "arrow.up.right.square")
                        .font(.footnote)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// Avisos de una parada, para su ficha.
struct StopAlerts: View {
    @Environment(AppModel.self) private var model
    let stop: Stop

    var body: some View {
        let alerts = model.alerts(for: stop)
        if !alerts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("alerts.stop_title").font(.headline)
                ForEach(alerts.prefix(3)) { alert in
                    AlertRow(alert: alert)
                        .padding(10)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                if alerts.count > 3 {
                    Button("alerts.stop_more") {
                        model.closeSheet()
                        model.selectedTab = .alerts
                    }
                    .font(.footnote)
                }
            }
        }
    }
}
