import SwiftUI
import ZazaCore

/// La tarjeta de abajo mientras se sigue una ruta: qué toca ahora, cuánto falta y los botones.
struct NavigationCard: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingEnd = false
    @State private var expanded = false

    private var navigation: NavigationController { model.navigation }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let journey = navigation.journey {
                LegBar(legs: journey.legs, currentLeg: navigation.progress?.legIndex, height: 22)
            }
            if let progress = navigation.progress, progress.offRouteCount >= NavigationTracker.offRouteWarnCount {
                offRouteBanner
            }
            HStack(alignment: .top, spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    Text(navigation.title)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if !navigation.detail.isEmpty {
                        Text(navigation.detail)
                            .font(.subheadline)
                            .foregroundStyle(Color.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            biziInfo
            stopsInfo

            if let notice = navigation.notice {
                Label(notice, systemImage: "info.circle.fill")
                    .font(.footnote)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }

            if expanded, let journey = navigation.journey {
                Divider()
                ScrollView {
                    LegList(journey: journey, currentLeg: navigation.progress?.legIndex)
                }
                .frame(maxHeight: 260)
            }

            boardingButton
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "list.bullet")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("nav.steps"))
                if navigation.progress?.phase == .arrived {
                    Button("nav.stop") { navigation.stop() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("nav.stop", role: .destructive) { confirmingEnd = true }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        .confirmationDialog("nav.end_title", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("nav.stop", role: .destructive) { navigation.stop() }
            Button("nav.end_keep", role: .cancel) {}
        } message: {
            Text(LocalizedStringKey(navigation.bikeSince != nil ? "nav.end_message_bike" : "nav.end_message"))
        }
    }

    private var icon: some View {
        let mode = navigation.currentLeg?.mode ?? .walk
        let color: Color
        switch mode {
        case .bizi: color = ModeStyle.color(.bizi)
        case .bus: color = ModeStyle.color(.bus)
        case .tram: color = ModeStyle.color(.tram)
        default: color = .gray
        }
        return Image(systemName: navigation.symbol)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(navigation.progress?.phase == .arrived ? Color.green : color, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var biziInfo: some View {
        if let since = navigation.bikeSince {
            HStack(spacing: 8) {
                Image(systemName: "timer")
                Text(timerInterval: since...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: "·")
                FreeTimeLeft(since: since)
            }
            .font(.subheadline)
            .foregroundStyle(Color.textSecondary)
        }
        if let stop = navigation.relevantBiziStop {
            HStack(spacing: 6) {
                Text(stop.name).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2)
                Spacer(minLength: 4)
                BiziCounts(stop: stop, compact: true)
            }
        }
    }

    @ViewBuilder
    private var stopsInfo: some View {
        if let progress = navigation.progress, progress.phase == .riding, let next = progress.upcomingStops.first {
            VStack(alignment: .leading, spacing: 2) {
                if progress.stopsLeft == 1 {
                    Label("nav.get_off_now \(next.name)", systemImage: "bell.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                } else {
                    Text("nav.stops_line \(next.name) \(progress.upcomingStops.last?.name ?? "")")
                        .font(.footnote)
                    Text("nav.stops_left \(progress.stopsLeft)")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private var boardingButton: some View {
        if let index = navigation.boardingTarget, let journey = navigation.journey {
            let mode = journey.legs[index].mode
            Button {
                navigation.confirmBoarding()
            } label: {
                Group {
                    switch mode {
                    case .bizi: Label("nav.board_bike", systemImage: "bicycle")
                    case .tram: Label("nav.board_tram", systemImage: "tram.fill")
                    default: Label("nav.board_bus", systemImage: "bus.fill")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var offRouteBanner: some View {
        HStack {
            Label("nav.off_route_hint", systemImage: "arrow.uturn.backward.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Spacer()
            Button("nav.recalculate") {
                let planner = model.planner
                planner.origin = .myLocation
                if let journey = navigation.journey, let last = journey.legs.last {
                    var point = MapPoint(dropped: last.to.position)
                    point.name = navigation.destinationName.isEmpty ? last.to.name : navigation.destinationName
                    point.detail = ""
                    point.resolving = false
                    planner.destination = .point(point)
                }
                // Se deja la ruta vieja y se buscan rutas nuevas desde aquí.
                navigation.stop()
                model.openJourney()
                planner.planIfReady()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

/// "Gratis 12 min más" (o lo que lleva gastado) con el abono elegido, al minuto.
private struct FreeTimeLeft: View {
    let since: Date
    @AppStorage(AppSettings.biziPass) private var passRaw = BiziPass.yearOrMonth.rawValue

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let elapsed = context.date.timeIntervalSince(since)
            let pass = BiziPass(rawValue: passRaw) ?? .yearOrMonth
            let band = BiziFare.band(elapsed: elapsed)
            let left = max(0, (band + 1) * BiziFare.bandMinutes - Int(elapsed / 60))
            if pass == .yearOrMonth && band == 0 {
                Text("nav.bike_free_left \(left)")
            } else {
                Text(verbatim: BiziFare.format(BiziFare.costCents(pass, elapsed: elapsed)))
            }
        }
    }
}
