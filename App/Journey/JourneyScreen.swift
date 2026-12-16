import SwiftUI
import ZazaCore

// "Cómo llegar" es un modo del mapa, no una hoja: arriba, origen y destino; abajo, un panel propio con
// las rutas. Así el mapa con la ruta siempre se ve, y no hay hojas encima de hojas.

// MARK: - Cabecera: origen, destino, hora

struct JourneyHeader: View {
    @Environment(AppModel.self) private var model
    @Binding var picking: EndpointTarget?
    @Binding var choosingTime: Bool

    private var planner: JourneyPlanner { model.planner }
    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.closeJourney()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(Color.secondary.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("common.close"))
                Text("journey.title").font(.headline)
                Spacer()
                timeMenu
            }
            HStack(spacing: 10) {
                VStack(spacing: 0) {
                    endpointRow(planner.origin, placeholder: "search.origin_hint", target: .origin)
                    Divider().padding(.leading, 38)
                    endpointRow(planner.destination, placeholder: "search.destination_hint", target: .destination)
                }
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14))
                Button {
                    withAnimation(.snappy) { planner.swap() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.body.weight(.bold))
                        .frame(width: 40, height: 40)
                        .background(Color(.systemBackground), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("journey.swap"))
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }

    private func endpointRow(_ endpoint: Endpoint?, placeholder: LocalizedStringKey, target: EndpointTarget) -> some View {
        Button {
            picking = target
        } label: {
            HStack(spacing: 12) {
                Group {
                    if target == .origin {
                        Image(systemName: endpoint == .myLocation ? "location.fill" : "circle.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                    }
                }
                .font(.title3)
                .frame(width: 26)
                if let endpoint {
                    Text(endpoint.name)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(placeholder).foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .font(.body)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var timeMenu: some View {
        Menu {
            Button {
                planner.setDeparture(nil)
            } label: {
                Label("journey.leave_now", systemImage: "clock")
            }
            ForEach([15, 30, 60], id: \.self) { minutes in
                Button {
                    planner.setDeparture(Date().addingTimeInterval(TimeInterval(minutes * 60)))
                } label: {
                    Text("journey.leave_in \(minutes)")
                }
            }
            Button {
                choosingTime = true
            } label: {
                Label("journey.leave_pick", systemImage: "calendar")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "clock")
                if let departure = planner.departure {
                    Text("journey.leave_at \(departure.formatted(Self.time))")
                } else {
                    Text("journey.leave_now")
                }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
        }
    }
}

enum EndpointTarget: String, Identifiable {
    case origin, destination
    var id: String { rawValue }
}

/// Elegir origen o destino (buscador con "Mi ubicación").
struct EndpointPicker: View {
    @Environment(AppModel.self) private var model
    let target: EndpointTarget
    let done: () -> Void

    var body: some View {
        NavigationStack {
            PlaceSearchView(allowsMyLocation: true) { pick in
                let endpoint: Endpoint
                switch pick {
                case .myLocation: endpoint = .myLocation
                case .point(let point): endpoint = .point(point)
                case .stop(let stop): endpoint = .point(MapPoint(stop: stop))
                }
                if target == .origin { model.planner.origin = endpoint } else { model.planner.destination = endpoint }
                done()
                model.planner.planIfReady()
            }
            .navigationTitle(Text(LocalizedStringKey(target == .origin ? "search.origin_hint" : "search.destination_hint")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { done() }
                }
            }
        }
    }
}

/// Elegir la hora de salida.
struct DeparturePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var time = Date()

    var body: some View {
        NavigationStack {
            DatePicker("journey.leave_at_label", selection: $time, in: Date().addingTimeInterval(-3600)...)
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle(Text("journey.leave_pick"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("common.cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("common.ok") {
                            model.planner.setDeparture(time)
                            dismiss()
                        }
                    }
                }
        }
        .onAppear { time = model.planner.departure ?? Date() }
        .presentationDetents([.large])
    }
}

// MARK: - Panel de abajo: rutas o detalle

struct JourneyPanel: View {
    @Environment(AppModel.self) private var model
    /// Alto disponible entre la cabecera y la barra de pestañas; el panel ocupa la mitad o todo.
    let available: CGFloat
    @Binding var expanded: Bool
    @Binding var picking: EndpointTarget?
    @GestureState private var drag: CGFloat = 0

    private var planner: JourneyPlanner { model.planner }

    var height: CGFloat { max(200, available * (expanded ? 1 : 0.45)) }

    var body: some View {
        VStack(spacing: 0) {
            handle
            if let detail = planner.detail {
                JourneyDetailPanel(journey: detail)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                results
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(height: max(160, height - drag), alignment: .top)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
        .shadow(color: .black.opacity(0.15), radius: 10, y: -2)
        .animation(.snappy, value: expanded)
        .animation(.snappy, value: planner.detail)
        .onChange(of: model.location.coordinate != nil) { _, located in
            if located && planner.problem == .needLocation { planner.planIfReady() }
        }
    }

    /// Asa para subir y bajar el panel (también se toca).
    private var handle: some View {
        Capsule()
            .fill(Color.secondary.opacity(0.5))
            .frame(width: 40, height: 5)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .updating($drag) { value, state, _ in state = value.translation.height }
                    .onEnded { value in
                        if value.translation.height < -40 { expanded = true }
                        if value.translation.height > 40 { expanded = false }
                    }
            )
            .accessibilityLabel(Text(LocalizedStringKey(expanded ? "journey.collapse" : "journey.expand")))
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let problem = planner.problem {
                    problemView(problem)
                } else {
                    filterChips
                    if planner.usesEstimatedBus { busNotice }
                    ForEach(planner.visibleJourneys) { journey in
                        JourneyCard(journey: journey, selected: planner.selected == journey) {
                            if planner.selected == journey {
                                planner.openDetail(journey)
                            } else {
                                planner.preview(journey)
                            }
                        } onStart: {
                            model.navigation.start(journey, destination: planner.destinationName)
                        }
                    }
                    if planner.loading {
                        ForEach(0..<(planner.journeys.isEmpty ? 3 : 1), id: \.self) { _ in SkeletonCard() }
                    } else if planner.finished && planner.visibleJourneys.isEmpty {
                        emptyView
                    }
                    Text("journey.attribution")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(JourneyFilter.allCases, id: \.self) { filter in
                    let selected = planner.filter == filter
                    let count = planner.count(for: filter)
                    Button {
                        withAnimation(.snappy) { planner.setFilter(filter) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: Self.filterSymbol(filter))
                            Text(LocalizedStringKey("journey.filter." + filter.rawValue))
                            if filter != .all && !planner.journeys.isEmpty {
                                Text(verbatim: "\(count)").foregroundStyle(selected ? Color.white.opacity(0.8) : Color.textSecondary)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Self.filterColor(filter) : Color.secondary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .opacity(filter != .all && count == 0 && planner.finished ? 0.45 : 1)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    static func filterSymbol(_ filter: JourneyFilter) -> String {
        switch filter {
        case .all: return "square.grid.2x2.fill"
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        case .bizi: return "bicycle"
        }
    }

    static func filterColor(_ filter: JourneyFilter) -> Color {
        switch filter {
        case .all: return .accentColor
        case .bus: return ModeStyle.color(.bus)
        case .tram: return ModeStyle.color(.tram)
        case .bizi: return ModeStyle.color(.bizi)
        }
    }

    @AppStorage(AppSettings.busNoticeDismissed) private var busNoticeDismissed = false

    @ViewBuilder
    private var busNotice: some View {
        if !busNoticeDismissed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("journey.bus_notice").font(.footnote)
                    Button("journey.bus_notice_close") { busNoticeDismissed = true }
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func problemView(_ problem: JourneyPlanner.Problem) -> some View {
        VStack(spacing: 12) {
            switch problem {
            case .needDestination:
                StateMessage(symbol: "mappin.and.ellipse", text: "journey.pick_destination")
                Button("search.destination_hint") { picking = .destination }
                    .buttonStyle(.borderedProminent)
            case .needLocation:
                StateMessage(symbol: "location.slash", text: "journey.no_location")
                HStack {
                    if model.location.isDenied {
                        Button("settings.location.open_settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("settings.location.allow") { model.location.request() }
                            .buttonStyle(.bordered)
                    }
                    Button("search.origin_hint") { picking = .origin }
                        .buttonStyle(.borderedProminent)
                }
            case .samePlace:
                StateMessage(symbol: "arrow.triangle.2.circlepath", text: "journey.same_place")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var emptyView: some View {
        VStack(spacing: 12) {
            if let error = planner.error {
                StateMessage(symbol: "wifi.exclamationmark", text: error.messageKey)
                Button("common.retry") { planner.planIfReady() }
                    .buttonStyle(.borderedProminent)
            } else if planner.journeys.isEmpty {
                StateMessage(symbol: "moon.zzz", text: "journey.none")
            } else {
                StateMessage(symbol: "line.3.horizontal.decrease.circle", text: "journey.none_filter")
                Button("journey.filter.all") { planner.setFilter(.all) }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// Un icono grande y un texto, para estados vacíos o de error.
struct StateMessage: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
            Text(text)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tarjeta gris mientras llegan las rutas.
private struct SkeletonCard: View {
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 6).frame(width: 110, height: 22)
            RoundedRectangle(cornerRadius: 8).frame(height: 28)
            RoundedRectangle(cornerRadius: 6).frame(width: 180, height: 14)
        }
        .foregroundStyle(Color.secondary.opacity(pulse ? 0.22 : 0.12))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityLabel(Text("journey.loading"))
    }
}

// MARK: - Una opción

struct JourneyCard: View {
    @Environment(AppModel.self) private var model
    let journey: Journey
    let selected: Bool
    let onTap: () -> Void
    let onStart: () -> Void

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: formatDuration(journey.duration))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .fixedSize()
                Text(verbatim: "\(journey.start.formatted(Self.time)) → \(journey.end.formatted(Self.time))")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if selected {
                    Button(action: onStart) {
                        Label("nav.start", systemImage: "location.north.fill")
                            .font(.subheadline.weight(.bold))
                            .labelStyle(.titleAndIcon)
                            .fixedSize()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            LegBar(legs: journey.legs)
            FlowLayout(spacing: 6) {
                ForEach(badges, id: \.text) { badge in
                    Label {
                        Text(verbatim: badge.text)
                    } icon: {
                        Image(systemName: badge.symbol)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badge.color.opacity(0.12), in: Capsule())
                }
            }
            if selected {
                HStack(spacing: 4) {
                    Text("journey.see_steps")
                    Image(systemName: "chevron.right")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private struct Badge {
        let text: String
        let symbol: String
        let color: Color
    }

    private var badges: [Badge] {
        var list: [Badge] = []
        // Cuándo hay que salir.
        let leaveIn = Int((journey.start.timeIntervalSinceNow / 60).rounded(.down))
        if leaveIn <= 0 {
            list.append(Badge(text: String(localized: "journey.leave_now_badge"), symbol: "figure.walk.departure", color: .orange))
        } else if leaveIn < 60 {
            list.append(Badge(text: String(localized: "journey.leave_in_badge \(leaveIn)"), symbol: "figure.walk.departure", color: .primary))
        }
        if journey.walkingMeters >= 50 {
            list.append(Badge(text: formatDistance(journey.walkingMeters), symbol: "figure.walk", color: Color.textSecondary))
        }
        if journey.legs.contains(where: \.realTime) {
            list.append(Badge(text: String(localized: "leg.realtime"), symbol: "dot.radiowaves.left.and.right", color: .green))
        } else if journey.legs.contains(where: \.estimated) {
            list.append(Badge(text: String(localized: "journey.bus_estimated"), symbol: "clock", color: Color.textSecondary))
        }
        if let bike = journey.legs.first(where: { $0.mode == .bizi }),
           let station = JourneyStops.biziStation(bike.from, stops: model.stops), let bizi = station.bizi {
            let color: Color = bizi.bikesAvailable >= 3 ? ModeStyle.color(.bizi) : .orange
            list.append(Badge(text: String(localized: "journey.bikes_badge \(bizi.bikesAvailable)"), symbol: "bicycle", color: color))
        }
        return list
    }
}

/// Los tramos como una barra de colores, cada uno de largo proporcional a su duración.
struct LegBar: View {
    let legs: [Leg]
    var currentLeg: Int?
    var height: CGFloat = 28

    var body: some View {
        GeometryReader { proxy in
            let widths = Self.widths(legs, total: proxy.size.width)
            HStack(spacing: 3) {
                ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                    segment(leg, width: widths[index])
                        .opacity(currentLeg.map { index < $0 ? 0.35 : 1 } ?? 1)
                        .overlay {
                            if currentLeg == index {
                                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary, lineWidth: 2)
                            }
                        }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// Anchos: proporcionales a la duración, con un mínimo para que se vea el icono.
    static func widths(_ legs: [Leg], total: CGFloat) -> [CGFloat] {
        guard !legs.isEmpty else { return [] }
        let available = max(total - CGFloat(legs.count - 1) * 3, 0)
        let minimum: CGFloat = min(34, available / CGFloat(legs.count))
        let durations = legs.map { max($0.duration, 60) }
        let sum = durations.reduce(0, +)
        var widths = durations.map { max(minimum, available * CGFloat($0 / sum)) }
        let excess = widths.reduce(0, +) - available
        if excess > 0 {
            let flexible = widths.filter { $0 > minimum }.reduce(0) { $0 + ($1 - minimum) }
            if flexible > 0 {
                widths = widths.map { $0 > minimum ? $0 - excess * ($0 - minimum) / flexible : $0 }
            }
        }
        return widths
    }

    @ViewBuilder
    private func segment(_ leg: Leg, width: CGFloat) -> some View {
        let color = LegStyle.color(leg.mode)
        let minutes = max(1, Int((leg.duration / 60).rounded()))
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(leg.mode == .walk || leg.mode == .other ? color.opacity(0.18) : color)
            HStack(spacing: 3) {
                Image(systemName: LegStyle.symbol(leg.mode))
                    .font(.system(size: 12, weight: .bold))
                if width > 56 {
                    if let line = leg.line, leg.mode.isTransit {
                        Text(verbatim: line).font(.system(size: 13, weight: .heavy, design: .rounded))
                    } else {
                        Text(verbatim: "\(minutes)′").font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                }
            }
            .lineLimit(1)
            .foregroundStyle(leg.mode == .walk || leg.mode == .other ? Color.textSecondary : Color.white)
            .padding(.horizontal, 4)
        }
        .frame(width: width)
    }
}

/// Colores y símbolos por tipo de tramo.
enum LegStyle {
    static func color(_ mode: LegMode) -> Color {
        switch mode {
        case .bizi: return ModeStyle.color(.bizi)
        case .bus: return ModeStyle.color(.bus)
        case .tram: return ModeStyle.color(.tram)
        case .walk, .other: return .gray
        }
    }

    static func symbol(_ mode: LegMode) -> String {
        switch mode {
        case .walk, .other: return "figure.walk"
        case .bizi: return "bicycle"
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        }
    }
}

/// Coloca sus vistas en filas, pasando a la siguiente cuando no caben (en vez de cortarlas).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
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

struct JourneyDetailPanel: View {
    @Environment(AppModel.self) private var model
    let journey: Journey

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    model.planner.closeDetail()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(Color.secondary.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("common.back"))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: formatDuration(journey.duration)).font(.title3.weight(.bold))
                    Text(verbatim: "\(journey.start.formatted(Self.time)) → \(journey.end.formatted(Self.time))")
                        .font(.subheadline)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            LegBar(legs: journey.legs)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

            ScrollView {
                LegList(journey: journey, currentLeg: nil)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)

            Button {
                model.navigation.start(journey, destination: model.planner.destinationName)
            } label: {
                Label("nav.start", systemImage: "location.north.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

/// Los tramos uno debajo de otro, como una línea de tiempo de colores.
struct LegList: View {
    @Environment(AppModel.self) private var model
    let journey: Journey
    var currentLeg: Int?

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                LegRow(leg: leg, isCurrent: currentLeg == index)
                    .opacity(currentLeg.map { index < $0 ? 0.45 : 1 } ?? 1)
            }
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: journey.end.formatted(Self.time))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize()
                    .frame(minWidth: 46, alignment: .trailing)
                Image(systemName: "flag.checkered.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                    .frame(width: 30)
                Text(verbatim: destination)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private var destination: String {
        if !model.planner.destinationName.isEmpty && model.navigation.journey == nil { return model.planner.destinationName }
        if model.navigation.journey != nil && !model.navigation.destinationName.isEmpty { return model.navigation.destinationName }
        return journey.legs.last?.to.name ?? ""
    }
}

private struct LegRow: View {
    @Environment(AppModel.self) private var model
    let leg: Leg
    let isCurrent: Bool
    @State private var showStops = false

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: leg.start.formatted(Self.time))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.textSecondary)
                .fixedSize()
                .frame(minWidth: 46, alignment: .trailing)
                .padding(.top, 6)
            VStack(spacing: 0) {
                Image(systemName: LegStyle.symbol(leg.mode))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(LegStyle.color(leg.mode), in: Circle())
                    .overlay { if isCurrent { Circle().strokeBorder(Color.primary, lineWidth: 2.5) } }
                if leg.mode == .walk || leg.mode == .other {
                    DottedLine().stroke(LegStyle.color(leg.mode), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 7]))
                        .frame(width: 3)
                        .frame(maxHeight: .infinity)
                } else {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LegStyle.color(leg.mode))
                        .frame(width: 6)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 5) {
                title
                    .font(.subheadline.weight(isCurrent ? .bold : .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                detail
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if leg.mode.isTransit && !leg.stops.isEmpty {
                    Button {
                        withAnimation(.snappy) { showStops.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("leg.stops \(leg.intermediateStops + 1)")
                            Image(systemName: showStops ? "chevron.up" : "chevron.down")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LegStyle.color(leg.mode))
                    if showStops {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(leg.stops.enumerated()), id: \.offset) { _, stop in
                                HStack(spacing: 8) {
                                    Circle()
                                        .strokeBorder(LegStyle.color(leg.mode), lineWidth: 2)
                                        .frame(width: 9, height: 9)
                                    Text(verbatim: stop.name)
                                        .font(.footnote)
                                        .foregroundStyle(Color.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            HStack(spacing: 8) {
                                Circle().fill(LegStyle.color(leg.mode)).frame(width: 9, height: 9)
                                Text(verbatim: leg.to.name).font(.footnote.weight(.semibold))
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.bottom, 18)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var title: some View {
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
    private var detail: some View {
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
                (Text(verbatim: "\(minutes) min")
                    + (leg.realTime ? Text(verbatim: " · ") + Text("leg.realtime").foregroundColor(.green)
                        : leg.estimated ? Text(verbatim: " · ") + Text("leg.estimated") : Text(verbatim: "")))
            }
        }
    }
}

/// Una línea vertical (para los tramos a pie, de puntos).
private struct DottedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + 4))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}
