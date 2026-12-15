import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity "seguir parada": pantalla de bloqueo y Dynamic Island.
struct StopLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StopActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(.systemBackground).opacity(0.85))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: WidgetPalette.symbol(context.attributes.mode))
                        .foregroundStyle(WidgetPalette.color(context.attributes.mode))
                        .font(.title2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.stopName).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RowsView(attributes: context.attributes, state: context.state, limit: 3)
                }
            } compactLeading: {
                if let first = context.state.rows.first {
                    LineTag(line: first.line, mode: context.attributes.mode)
                } else {
                    Image(systemName: WidgetPalette.symbol(context.attributes.mode))
                }
            } compactTrailing: {
                if let first = context.state.rows.first {
                    ArrivalCountdown(row: first, updatedAt: context.state.updatedAt)
                        .frame(width: 46)
                }
            } minimal: {
                Image(systemName: WidgetPalette.symbol(context.attributes.mode))
                    .foregroundStyle(WidgetPalette.color(context.attributes.mode))
            }
        }
    }
}

/// Cuenta atrás hasta la llegada: se mueve sola sin necesitar actualizaciones de la app.
struct ArrivalCountdown: View {
    let row: StopActivityAttributes.Row
    let updatedAt: Date

    var body: some View {
        if let minutes = row.minutes {
            let arrival = updatedAt.addingTimeInterval(TimeInterval(minutes * 60))
            if minutes == 0 || arrival <= Date() {
                Text("arrival.now_short").font(.system(.subheadline, design: .rounded, weight: .bold))
            } else {
                Text(timerInterval: Date()...arrival, countsDown: true, showsHours: false)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }
        } else {
            Text("–")
        }
    }
}

struct RowsView: View {
    let attributes: StopActivityAttributes
    let state: StopActivityAttributes.ContentState
    let limit: Int

    var body: some View {
        if state.rows.isEmpty {
            Text("widget.no_arrivals").font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 4) {
                ForEach(Array(state.rows.prefix(limit).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        LineTag(line: row.line, mode: attributes.mode)
                        Text(row.destination).font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        ArrivalCountdown(row: row, updatedAt: state.updatedAt)
                    }
                }
            }
        }
    }
}

struct LockScreenView: View {
    let attributes: StopActivityAttributes
    let state: StopActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: WidgetPalette.symbol(attributes.mode))
                    .foregroundStyle(WidgetPalette.color(attributes.mode))
                Text(attributes.stopName).font(.headline).lineLimit(1)
                Spacer()
                if isStale {
                    Label("live.stale", systemImage: "exclamationmark.arrow.circlepath")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else if state.isSchedule {
                    Label("arrivals.schedule_short", systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            RowsView(attributes: attributes, state: state, limit: 3)
        }
        .padding()
    }
}
