import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity "seguir parada": pantalla de bloqueo y Dynamic Island.
///
/// Los tiempos se enseñan sólo en minutos ("4 min", "En la parada"), sin segundos: se calculan con lo
/// último que mandó la app (cada 20 s), restando lo que ha pasado desde entonces.
struct StopLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StopActivityAttributes.self) { context in
            StopLockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.78))
                .activitySystemActionForegroundColor(.white)
                .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            let mode = context.attributes.mode
            let first = context.state.rows.first
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ModeBadgeView(mode: mode, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let first {
                        BigMinutes(row: first, updatedAt: context.state.updatedAt, mode: mode)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.stopName)
                            .font(.headline)
                            .lineLimit(1)
                        if let first {
                            HStack(spacing: 6) {
                                LineTag(line: first.line, mode: mode)
                                Text(first.destination)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    let rest = Array(context.state.rows.dropFirst().prefix(2))
                    if !rest.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(Array(rest.enumerated()), id: \.offset) { _, row in
                                ArrivalLine(row: row, updatedAt: context.state.updatedAt, mode: mode, compact: true)
                            }
                        }
                        .padding(.top, 6)
                        .padding(.horizontal, 4)
                    }
                }
            } compactLeading: {
                if let first {
                    LineTag(line: first.line, mode: mode)
                } else {
                    Image(systemName: WidgetPalette.symbol(mode)).foregroundStyle(WidgetPalette.color(mode))
                }
            } compactTrailing: {
                if let first {
                    MinutesText(row: first, updatedAt: context.state.updatedAt)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(WidgetPalette.color(mode))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: 70)
                }
            } minimal: {
                if let first, let minutes = ArrivalMinutes.remaining(first, updatedAt: context.state.updatedAt), minutes > 0 {
                    Text(verbatim: "\(minutes)")
                        .font(.system(.subheadline, design: .rounded, weight: .heavy))
                        .foregroundStyle(WidgetPalette.color(mode))
                } else {
                    Image(systemName: WidgetPalette.symbol(mode)).foregroundStyle(WidgetPalette.color(mode))
                }
            }
            .keylineTint(WidgetPalette.color(mode))
        }
    }
}

/// Minutos que quedan desde la última lectura (0 = en la parada; `nil` = sin estimación).
enum ArrivalMinutes {
    static func remaining(_ row: StopActivityAttributes.Row, updatedAt: Date, now: Date = Date()) -> Int? {
        guard let minutes = row.minutes else { return nil }
        let elapsed = Int(max(0, now.timeIntervalSince(updatedAt)) / 60)
        return max(0, minutes - elapsed)
    }
}

/// "4 min", "En la parada" o "–".
struct MinutesText: View {
    let row: StopActivityAttributes.Row
    let updatedAt: Date

    var body: some View {
        if let minutes = ArrivalMinutes.remaining(row, updatedAt: updatedAt) {
            if minutes == 0 {
                Text("arrival.at_stop")
            } else {
                Text("arrival.minutes \(minutes)")
            }
        } else {
            Text(verbatim: "–")
        }
    }
}

/// El primer paso, en grande: el número y "min", o "En la parada" en una píldora.
struct BigMinutes: View {
    let row: StopActivityAttributes.Row
    let updatedAt: Date
    let mode: String

    var body: some View {
        if let minutes = ArrivalMinutes.remaining(row, updatedAt: updatedAt) {
            if minutes == 0 {
                Text("arrival.at_stop")
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange, in: Capsule())
                    .lineLimit(1)
                    .fixedSize()
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(verbatim: "\(minutes)")
                        .font(.system(size: 36, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text("arrival.min_unit")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                }
                .foregroundStyle(minutes <= 2 ? Color.orange : WidgetPalette.color(mode))
                .fixedSize()
            }
        } else {
            Text(verbatim: "–").font(.title.weight(.bold)).foregroundStyle(.white.opacity(0.6))
        }
    }
}

/// Una fila: línea, destino y minutos.
struct ArrivalLine: View {
    let row: StopActivityAttributes.Row
    let updatedAt: Date
    let mode: String
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            LineTag(line: row.line, mode: mode)
            Text(row.destination)
                .font(compact ? .caption : .subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 6)
            MinutesText(row: row, updatedAt: updatedAt)
                .font(.system(compact ? .caption : .subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// El icono del modo en un cuadrado redondeado de su color.
struct ModeBadgeView: View {
    let mode: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: WidgetPalette.symbol(mode))
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(
                    colors: [WidgetPalette.color(mode), WidgetPalette.color(mode).opacity(0.75)],
                    startPoint: .top, endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            )
    }
}

struct StopLockScreenView: View {
    let attributes: StopActivityAttributes
    let state: StopActivityAttributes.ContentState
    let isStale: Bool

    private static let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ModeBadgeView(mode: attributes.mode, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.stopName)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    status
                }
                Spacer(minLength: 8)
                if let first = state.rows.first {
                    BigMinutes(row: first, updatedAt: state.updatedAt, mode: attributes.mode)
                }
            }
            if let first = state.rows.first {
                HStack(spacing: 8) {
                    LineTag(line: first.line, mode: attributes.mode)
                    Text(first.destination)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            let rest = Array(state.rows.dropFirst().prefix(2))
            if !rest.isEmpty {
                VStack(spacing: 7) {
                    ForEach(Array(rest.enumerated()), id: \.offset) { _, row in
                        ArrivalLine(row: row, updatedAt: state.updatedAt, mode: attributes.mode)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if state.rows.isEmpty {
                Text("widget.no_arrivals")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var status: some View {
        if isStale {
            Label("live.stale", systemImage: "exclamationmark.arrow.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        } else {
            HStack(spacing: 4) {
                if state.isSchedule {
                    Image(systemName: "clock")
                    Text("arrivals.schedule_short")
                    Text(verbatim: "·")
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right")
                }
                Text("arrivals.updated")
                Text(verbatim: state.updatedAt.formatted(Self.time))
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
        }
    }
}
