import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity "navegando": qué toca ahora y la hora de llegada, en la pantalla de bloqueo y la
/// Dynamic Island. Con la Bizi, el cronómetro corre solo.
struct NavLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavActivityAttributes.self) { context in
            NavLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(.systemBackground).opacity(0.88))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    NavModeIcon(state: context.state, size: 40)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("live.nav.arrival").font(.caption2).foregroundStyle(.secondary)
                        Text(context.state.arrival, style: .time).font(.headline).monospacedDigit()
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title).font(.headline).lineLimit(2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if let since = context.state.bikeSince {
                            BikeTimer(since: since)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                if let line = context.state.line {
                    LineTag(line: line, mode: NavModeIcon.widgetMode(context.state.mode))
                } else {
                    Image(systemName: context.state.symbol).foregroundStyle(NavModeIcon.color(context.state.mode))
                }
            } compactTrailing: {
                if let since = context.state.bikeSince {
                    Text(timerInterval: since...Date.distantFuture, countsDown: false, showsHours: false)
                        .monospacedDigit()
                        .frame(width: 46)
                } else if let chip = context.state.chip {
                    Text(chip).font(.caption.weight(.semibold)).lineLimit(1)
                } else {
                    Text(context.state.arrival, style: .time).font(.caption).monospacedDigit()
                }
            } minimal: {
                Image(systemName: context.state.symbol).foregroundStyle(NavModeIcon.color(context.state.mode))
            }
        }
    }
}

private struct NavLockScreenView: View {
    let attributes: NavActivityAttributes
    let state: NavActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            NavModeIcon(state: state, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title).font(.headline).lineLimit(2)
                Text(state.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if let since = state.bikeSince { BikeTimer(since: since) }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let chip = state.chip {
                    Text(chip).font(.subheadline.weight(.bold))
                }
                if !state.arrived {
                    Text("live.nav.arrival").font(.caption2).foregroundStyle(.secondary)
                    Text(state.arrival, style: .time).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
        }
        .padding(14)
    }
}

private struct BikeTimer: View {
    let since: Date

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "timer")
            Text(timerInterval: since...Date.distantFuture, countsDown: false)
                .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
    }
}

struct NavModeIcon: View {
    let state: NavActivityAttributes.ContentState
    let size: CGFloat

    static func color(_ mode: String) -> Color {
        switch mode {
        case "BIZI", "BUS", "TRAM": return WidgetPalette.color(mode)
        default: return .gray
        }
    }

    /// El modo de la parada (para `LineTag`) a partir del tramo.
    static func widgetMode(_ legMode: String) -> String { legMode == "TRAM" ? "TRAM" : "BUS" }

    var body: some View {
        Image(systemName: state.symbol)
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(state.arrived ? Color.green : Self.color(state.mode), in: RoundedRectangle(cornerRadius: size * 0.27))
    }
}
