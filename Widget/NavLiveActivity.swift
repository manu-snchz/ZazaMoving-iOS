import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity "navegando": qué toca ahora, lo siguiente, la hora de llegada y una barra de progreso,
/// en la pantalla de bloqueo y la Dynamic Island. Todo en minutos, sin segundos.
struct NavLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavActivityAttributes.self) { context in
            NavLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.78))
                .activitySystemActionForegroundColor(.white)
                .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            let state = context.state
            let color = NavModeIcon.color(state.mode)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    NavModeIcon(state: state, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ArrivalTime(state: state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        Text(state.detail)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        TripProgress(progress: state.progress, color: color)
                        HStack(spacing: 8) {
                            if let minutes = state.bikeMinutes {
                                Pill(text: Text("live.nav.bike_minutes \(minutes)"), symbol: "bicycle", color: color)
                            }
                            if let chip = state.chip {
                                Pill(text: Text(verbatim: chip), symbol: "clock", color: color)
                            }
                            if let next = state.next {
                                Text(next)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                if let line = state.line {
                    LineTag(line: line, mode: NavModeIcon.widgetMode(state.mode))
                } else {
                    Image(systemName: state.symbol)
                        .font(.body.weight(.bold))
                        .foregroundStyle(color)
                }
            } compactTrailing: {
                Group {
                    if state.arrived {
                        Image(systemName: "flag.checkered").foregroundStyle(.green)
                    } else if let minutes = state.bikeMinutes {
                        Text("arrival.minutes \(minutes)")
                    } else if let chip = state.chip {
                        Text(verbatim: chip)
                    } else {
                        Text(verbatim: state.arrival.formatted(date: .omitted, time: .shortened))
                    }
                }
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 70)
            } minimal: {
                Image(systemName: state.arrived ? "flag.checkered" : state.symbol)
                    .foregroundStyle(state.arrived ? Color.green : color)
            }
            .keylineTint(color)
        }
    }
}

private struct NavLockScreenView: View {
    let attributes: NavActivityAttributes
    let state: NavActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                NavModeIcon(state: state, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(state.detail)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                ArrivalTime(state: state)
            }
            TripProgress(progress: state.progress, color: NavModeIcon.color(state.mode))
            HStack(spacing: 8) {
                if let minutes = state.bikeMinutes {
                    Pill(text: Text("live.nav.bike_minutes \(minutes)"), symbol: "bicycle", color: NavModeIcon.color(state.mode))
                }
                if let chip = state.chip {
                    Pill(text: Text(verbatim: chip), symbol: state.line != nil ? "signpost.right" : "clock", color: NavModeIcon.color(state.mode))
                }
                if let next = state.next {
                    Text(next)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Label {
                Text(attributes.destination).lineLimit(1)
            } icon: {
                Image(systemName: "flag.checkered")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.6))
        }
        .padding(16)
    }
}

/// Hora de llegada en grande (o la bandera al llegar).
private struct ArrivalTime: View {
    let state: NavActivityAttributes.ContentState

    var body: some View {
        if state.arrived {
            Image(systemName: "flag.checkered.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.green)
        } else {
            VStack(alignment: .trailing, spacing: 0) {
                Text("live.nav.arrival")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(verbatim: state.arrival.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .fixedSize()
        }
    }
}

/// Barra con lo hecho del viaje.
private struct TripProgress: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, proxy.size.width * progress))
            }
        }
        .frame(height: 6)
    }
}

/// Un dato corto en una píldora de color.
private struct Pill: View {
    let text: Text
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            text
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.85), in: Capsule())
        .lineLimit(1)
        .fixedSize()
    }
}

struct NavModeIcon: View {
    let state: NavActivityAttributes.ContentState
    let size: CGFloat

    static func color(_ mode: String) -> Color {
        switch mode {
        case "BIZI", "BUS", "TRAM": return WidgetPalette.color(mode)
        default: return Color(red: 0.35, green: 0.6, blue: 1)
        }
    }

    /// El modo de la parada (para `LineTag`) a partir del tramo.
    static func widgetMode(_ legMode: String) -> String { legMode == "TRAM" ? "TRAM" : "BUS" }

    var body: some View {
        let color = state.arrived ? Color.green : Self.color(state.mode)
        Image(systemName: state.arrived ? "flag.checkered" : state.symbol)
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [color, color.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            )
    }
}
