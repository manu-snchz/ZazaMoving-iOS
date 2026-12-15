import SwiftUI
import ZazaCore

/// "Cómo llegar": origen, destino, hora, rutas encontradas y su detalle. Va en una hoja a media
/// altura para que la ruta elegida se vea en el mapa.
struct JourneyScreen: View {
    @Environment(AppModel.self) private var model
    @State private var picking: PickTarget?
    @State private var detent: PresentationDetent = .medium
    @State private var path: [String] = []
    @State private var leaveAt = false
    @State private var leaveTime = Date()
    @AppStorage(AppSettings.busNoticeDismissed) private var busNoticeDismissed = false

    private enum PickTarget: String, Identifiable {
        case origin, destination
        var id: String { rawValue }
    }

    private var planner: JourneyPlanner { model.planner }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section { endpoints }
                Section { timeRow }
                if !planner.journeys.isEmpty || planner.loading { filterRow }
                results
                Section {
                    Text("journey.attribution")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Text("journey.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.closeSheet()
                    } label: {
                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(Text("common.close"))
                }
            }
            .navigationDestination(for: String.self) { signature in
                if let journey = planner.journeys.first(where: { $0.signature == signature }) {
                    JourneyDetail(journey: journey)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationContentInteraction(.resizes)
        .presentationDragIndicator(.visible)
        .sheet(item: $picking) { target in
            NavigationStack {
                PlaceSearchView(allowsMyLocation: true) { pick in
                    let endpoint: Endpoint
                    switch pick {
                    case .myLocation: endpoint = .myLocation
                    case .point(let point): endpoint = .point(point)
                    case .stop(let stop):
                        var point = MapPoint(dropped: stop.position)
                        point.id = "stop:" + stop.key.encode()
                        point.name = stop.name
                        point.detail = ""
                        point.resolving = false
                        endpoint = .point(point)
                    }
                    if target == .origin { planner.origin = endpoint } else { planner.destination = endpoint }
                    picking = nil
                    planner.planIfReady()
                }
                .navigationTitle(Text(LocalizedStringKey(target == .origin ? "search.origin_hint" : "search.destination_hint")))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("common.cancel") { picking = nil }
                    }
                }
            }
        }
        .onAppear {
            planner.warmUp()
            if let departure = planner.departure {
                leaveAt = true
                leaveTime = departure
            }
            if planner.journeys.isEmpty && !planner.loading { planner.planIfReady() }
        }
        .onChange(of: path) { _, newPath in
            if let signature = newPath.last, let journey = planner.journeys.first(where: { $0.signature == signature }) {
                planner.preview(journey)
            }
        }
    }

    // MARK: Origen y destino

    private var endpoints: some View {
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                endpointButton(planner.origin, placeholder: "search.origin_hint", icon: "circle.circle", target: .origin)
                Divider().padding(.leading, 30)
                endpointButton(planner.destination, placeholder: "search.destination_hint", icon: "mappin.circle.fill", target: .destination)
            }
            Button {
                planner.swap()
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Text("journey.swap"))
        }
    }

    private func endpointButton(_ endpoint: Endpoint?, placeholder: LocalizedStringKey, icon: String, target: PickTarget) -> some View {
        Button {
            picking = target
        } label: {
            HStack(spacing: 10) {
                Image(systemName: endpoint == .myLocation ? "location.fill" : icon)
                    .foregroundStyle(target == .destination ? Color.red : Color.accentColor)
                    .frame(width: 20)
                if let endpoint {
                    Text(endpoint.name).foregroundStyle(.primary).lineLimit(1)
                } else {
                    Text(placeholder).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Hora

    private var timeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $leaveAt) {
                Label("journey.leave_later", systemImage: "clock")
            }
            .onChange(of: leaveAt) { _, on in
                planner.departure = on ? leaveTime : nil
                planner.planIfReady()
            }
            if leaveAt {
                DatePicker("journey.leave_at_label", selection: $leaveTime, in: Date().addingTimeInterval(-3600)...)
                    .onChange(of: leaveTime) { _, time in
                        planner.departure = time
                        planner.planIfReady()
                    }
            }
        }
    }

    // MARK: Filtros y resultados

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(JourneyFilter.allCases, id: \.self) { filter in
                    let selected = planner.filter == filter
                    Button {
                        planner.setFilter(filter)
                    } label: {
                        HStack(spacing: 4) {
                            Text(LocalizedStringKey("journey.filter." + filter.rawValue))
                            if filter != .all { Text("\(planner.count(for: filter))").foregroundStyle(.secondary) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    @ViewBuilder
    private var results: some View {
        if let problem = planner.problem {
            Section {
                switch problem {
                case .needDestination: Text("journey.pick_destination").foregroundStyle(.secondary)
                case .needLocation: Text("journey.no_location").foregroundStyle(.secondary)
                case .samePlace: Text("journey.same_place").foregroundStyle(.secondary)
                }
            }
        } else {
            Section {
                if planner.usesEstimatedBus && !busNoticeDismissed {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("journey.bus_notice", systemImage: "info.circle")
                            .font(.footnote)
                        Button("journey.bus_notice_close") { busNoticeDismissed = true }
                            .font(.footnote)
                    }
                }
                ForEach(planner.visibleJourneys) { journey in
                    NavigationLink(value: journey.signature) {
                        JourneyRow(journey: journey, selected: planner.selected == journey)
                    }
                    .simultaneousGesture(TapGesture().onEnded { planner.preview(journey) })
                }
                if planner.loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("journey.loading").foregroundStyle(.secondary)
                    }
                } else if planner.finished && planner.visibleJourneys.isEmpty {
                    if let error = planner.error {
                        Button {
                            planner.planIfReady()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(error.messageKey)
                                Text("journey.tap_retry").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(LocalizedStringKey(planner.journeys.isEmpty ? "journey.none" : "journey.none_filter"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Una opción en la lista

struct JourneyRow: View {
    let journey: Journey
    var selected = false

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(journey.start.formatted(Self.time)) – \(journey.end.formatted(Self.time))")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
                Text(verbatim: formatDuration(journey.duration))
                    .font(.headline)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
            }
            LegStrip(legs: journey.legs)
            HStack(spacing: 6) {
                Image(systemName: "figure.walk")
                Text("journey.walk_total \(formatDistance(journey.walkingMeters))")
                if journey.legs.contains(where: { $0.realTime }) {
                    Text(verbatim: "·")
                    Image(systemName: "dot.radiowaves.left.and.right")
                    Text("leg.realtime")
                } else if journey.legs.contains(where: { $0.estimated }) {
                    Text(verbatim: "·")
                    Text("journey.bus_estimated")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Los tramos en fila: icono y minutos, o la línea.
struct LegStrip: View {
    let legs: [Leg]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(compact: false)
            strip(compact: true)
        }
    }

    private func strip(compact: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                if index > 0 {
                    Image(systemName: "chevron.compact.right").font(.caption2).foregroundStyle(.tertiary)
                }
                chip(leg, compact: compact)
            }
        }
    }

    @ViewBuilder
    private func chip(_ leg: Leg, compact: Bool) -> some View {
        let minutes = max(1, Int((leg.duration / 60).rounded()))
        switch leg.mode {
        case .walk, .other:
            HStack(spacing: 1) {
                Image(systemName: "figure.walk")
                if !compact { Text(verbatim: "\(minutes)").font(.caption2) }
            }
            .foregroundStyle(.secondary)
        case .bizi:
            HStack(spacing: 2) {
                Image(systemName: "bicycle")
                Text(verbatim: "\(minutes)′").font(.caption2.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(ModeStyle.color(.bizi), in: RoundedRectangle(cornerRadius: 6))
        case .bus, .tram:
            HStack(spacing: 2) {
                Image(systemName: leg.mode == .bus ? "bus.fill" : "tram.fill")
                Text(verbatim: leg.line ?? "").font(.caption.weight(.heavy))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(ModeStyle.color(leg.mode == .bus ? .bus : .tram), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// "27 min", "1 h 5 min".
func formatDuration(_ seconds: TimeInterval) -> String {
    let minutes = max(1, Int((seconds / 60).rounded()))
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

// MARK: - Detalle de una ruta

struct JourneyDetail: View {
    @Environment(AppModel.self) private var model
    let journey: Journey

    var body: some View {
        List {
            Section {
                JourneyRow(journey: journey)
            }
            Section {
                LegList(journey: journey, currentLeg: nil)
            }
            Section {
                Button {
                    model.navigation.start(journey, destination: model.planner.destinationName)
                    model.closeSheet()
                } label: {
                    Label("nav.start", systemImage: "location.north.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle(Text(verbatim: formatDuration(journey.duration)))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Los tramos uno debajo de otro, como una línea de tiempo.
struct LegList: View {
    @Environment(AppModel.self) private var model
    let journey: Journey
    var currentLeg: Int?

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        Text(verbatim: leg.start.formatted(Self.time))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                    VStack(spacing: 0) {
                        Circle().fill(color(leg)).frame(width: 10, height: 10)
                        Rectangle()
                            .fill(color(leg))
                            .frame(width: leg.mode == .walk ? 2 : 4)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: 12)
                    VStack(alignment: .leading, spacing: 4) {
                        legTitle(leg)
                            .font(.subheadline.weight(currentLeg == index ? .bold : .semibold))
                        legDetail(leg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 14)
                    Spacer(minLength: 0)
                }
                .opacity(currentLeg.map { index < $0 ? 0.45 : 1 } ?? 1)
            }
            HStack(spacing: 12) {
                Text(verbatim: journey.end.formatted(Self.time))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
                Image(systemName: "flag.checkered").frame(width: 12)
                Text(verbatim: model.planner.destinationName.isEmpty ? (journey.legs.last?.to.name ?? "") : model.planner.destinationName)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.vertical, 4)
    }

    private func color(_ leg: Leg) -> Color {
        switch leg.mode {
        case .bizi: return ModeStyle.color(.bizi)
        case .bus: return ModeStyle.color(.bus)
        case .tram: return ModeStyle.color(.tram)
        default: return .gray
        }
    }

    @ViewBuilder
    private func legTitle(_ leg: Leg) -> some View {
        switch leg.mode {
        case .walk, .other:
            Text("leg.walk \(leg.to.name.isEmpty ? String(localized: "leg.destination") : leg.to.name)")
        case .bizi:
            Text("leg.bizi \(leg.from.name) \(leg.to.name)")
        case .bus, .tram:
            HStack(spacing: 6) {
                LineChip(line: leg.line ?? "", mode: leg.mode == .bus ? .bus : .tram)
                Text(verbatim: "→ \(leg.headsign ?? leg.to.name)")
            }
        }
    }

    @ViewBuilder
    private func legDetail(_ leg: Leg) -> some View {
        let minutes = max(1, Int((leg.duration / 60).rounded()))
        switch leg.mode {
        case .walk, .other:
            Text(verbatim: "\(minutes) min · \(formatDistance(leg.meters))")
        case .bizi:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(minutes) min · \(formatDistance(leg.meters))")
                if let from = JourneyStops.biziStation(leg.from, stops: model.stops), let bizi = from.bizi {
                    Text("leg.bizi_bikes \(bizi.bikesAvailable)")
                }
                if let to = JourneyStops.biziStation(leg.to, stops: model.stops), let bizi = to.bizi {
                    Text("leg.bizi_docks \(bizi.docksAvailable)")
                }
            }
        case .bus, .tram:
            VStack(alignment: .leading, spacing: 2) {
                Text("leg.transit_detail \(leg.from.name) \(leg.to.name)")
                HStack(spacing: 4) {
                    Text("leg.stops \(leg.intermediateStops + 1)")
                    Text(verbatim: "· \(minutes) min")
                    if leg.realTime {
                        Text(verbatim: "·")
                        Text("leg.realtime").foregroundStyle(.green)
                    } else if leg.estimated {
                        Text(verbatim: "·")
                        Text("leg.estimated")
                    }
                }
            }
        }
    }
}
