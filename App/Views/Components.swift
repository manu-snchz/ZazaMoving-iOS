import SwiftUI
import ZazaCore

/// Distancia legible: "350 m", "1,2 km".
func formatDistance(_ meters: Double) -> String {
    if meters < 1_000 { return "\(Int((meters / 10).rounded()) * 10) m" }
    return String(format: "%.1f km", locale: Locale.current, meters / 1_000)
}

/// Icono del modo en un círculo de su color.
struct ModeBadge: View {
    let mode: TransportMode
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: ModeStyle.symbol(mode))
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(ModeStyle.color(mode), in: mode == .bus ? AnyShape(RoundedRectangle(cornerRadius: size * 0.28)) : AnyShape(Circle()))
            .accessibilityHidden(true)
    }
}

/// Etiqueta de línea ("58", "N4", "L1") con el color del modo.
struct LineChip: View {
    let line: String
    let mode: TransportMode

    var body: some View {
        Text(line)
            .font(.system(.subheadline, design: .rounded, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minWidth: 38)
            .background(ModeStyle.color(mode), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityLabel(Text("line.accessibility \(line)"))
    }
}

/// Un próximo paso: línea, destino y cuánto falta.
struct ArrivalRow: View {
    let arrival: Arrival
    let mode: TransportMode
    var isSchedule = false

    var body: some View {
        HStack(spacing: 12) {
            LineChip(line: arrival.line, mode: mode)
            VStack(alignment: .leading, spacing: 2) {
                Text(arrival.destination)
                    .font(.body)
                    .lineLimit(2)
                if arrival.accessible == true {
                    Label("arrival.accessible", systemImage: "figure.roll")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            estimate
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var estimate: some View {
        switch arrival.estimate {
        case .atStop:
            Text("arrival.at_stop").font(.headline).foregroundStyle(ModeStyle.color(mode))
        case .inMinutes(let minutes):
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if isSchedule { Image(systemName: "clock").font(.caption).foregroundStyle(.secondary) }
                Text("\(minutes)").font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                Text("arrival.min_unit").font(.caption).foregroundStyle(.secondary)
            }
        case .noEstimate:
            Text("arrival.no_estimate").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// Bicis y anclajes de una estación Bizi.
struct BiziCounts: View {
    let stop: Stop
    var compact = false

    var body: some View {
        if let bizi = stop.bizi {
            if !bizi.inService {
                Label("bizi.out_of_service", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: compact ? 14 : 28) {
                    counter(value: bizi.bikesAvailable, label: "bizi.bikes", level: BiziAvailability.forBikes(stop))
                    counter(value: bizi.docksAvailable, label: "bizi.docks", level: BiziAvailability.forDocks(stop))
                }
            }
        }
    }

    private func counter(value: Int, label: LocalizedStringKey, level: AvailabilityLevel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)")
                .font(.system(compact ? .title3 : .largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color(ModeStyle.availability(level)))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Interruptores de modo (Bizi / Bus / Tranvía).
struct ModeFilterBar: View {
    @Binding var modes: Set<TransportMode>

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TransportMode.allCases, id: \.self) { mode in
                let isOn = modes.contains(mode)
                Button {
                    if isOn { modes.remove(mode) } else { modes.insert(mode) }
                } label: {
                    Label {
                        Text(ModeStyle.titleKey(mode))
                    } icon: {
                        Image(systemName: ModeStyle.symbol(mode))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(isOn ? ModeStyle.color(mode) : Color.clear, in: Capsule())
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Resumen de una parada en una lista: nombre, número/líneas y distancia.
struct StopRowLabel: View {
    let stop: Stop
    var distance: Double?

    var body: some View {
        HStack(spacing: 12) {
            ModeBadge(mode: stop.mode)
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name).font(.body).lineLimit(2)
                HStack(spacing: 6) {
                    if let number = stop.number {
                        if stop.mode == .bizi {
                            Text("bizi.station_number \(number)")
                        } else {
                            Text("stop.post \(number)")
                        }
                    }
                    if !stop.lines.isEmpty {
                        Text(stop.lines.joined(separator: " · "))
                    }
                    if let distance { Text(verbatim: "· " + formatDistance(distance)) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if stop.mode == .bizi { BiziCounts(stop: stop, compact: true) }
        }
        .accessibilityElement(children: .combine)
    }
}
