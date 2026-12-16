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
            .fixedSize()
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
                        .foregroundStyle(Color.textSecondary)
                }
            }
            Spacer(minLength: 8)
            estimate
                .fixedSize()
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var estimate: some View {
        // En una píldora: naranja si llega ya, del color del modo si falta poco, gris si falta mucho.
        switch arrival.estimate {
        case .atStop:
            pill(color: .orange, filled: true) {
                Text("arrival.at_stop").font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .lineLimit(1)
            }
        case .inMinutes(let minutes):
            let color: Color = minutes <= 1 ? .orange : (minutes <= 10 ? ModeStyle.color(mode) : Color.textSecondary)
            pill(color: color, filled: minutes <= 1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    if isSchedule { Image(systemName: "clock").font(.caption2) }
                    Text(verbatim: "\(minutes)").font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                    Text("arrival.min_unit").font(.caption.weight(.semibold))
                }
            }
        case .noEstimate:
            Text("arrival.no_estimate").font(.subheadline).foregroundStyle(Color.textSecondary)
        }
    }
}

extension ArrivalRow {
    private func pill<Content: View>(color: Color, filled: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .foregroundStyle(filled ? Color.white : color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minWidth: 58)
            .background(filled ? color : color.opacity(0.14), in: Capsule())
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
                    .foregroundStyle(Color.textSecondary)
            } else {
                HStack(spacing: compact ? 12 : 28) {
                    counter(value: bizi.bikesAvailable, label: compact ? "bizi.bikes_short" : "bizi.bikes", level: BiziAvailability.forBikes(stop))
                    counter(value: bizi.docksAvailable, label: compact ? "bizi.docks_short" : "bizi.docks", level: BiziAvailability.forDocks(stop))
                }
                .fixedSize()
            }
        }
    }

    private func counter(value: Int, label: LocalizedStringKey, level: AvailabilityLevel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)")
                .font(.system(compact ? .title3 : .largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color(ModeStyle.availability(level)))
            Text(label).font(.caption).foregroundStyle(Color.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Interruptores de modo (Bizi / Bus / Tranvía).
struct ModeFilterBar: View {
    @Binding var modes: Set<TransportMode>

    var body: some View {
        // Si con letra grande no caben los nombres, se quedan sólo los iconos (con su etiqueta para VoiceOver).
        ViewThatFits(in: .horizontal) {
            bar(showsTitles: true)
            bar(showsTitles: false)
        }
    }

    private func bar(showsTitles: Bool) -> some View {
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
                    .labelStyle(TitleOrIcon(showsTitle: showsTitles))
                    .lineLimit(1)
                    .fixedSize()
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(isOn ? ModeStyle.color(mode) : Color.clear, in: Capsule())
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ModeStyle.titleKey(mode)))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Resumen de una parada en una lista: nombre, número/líneas y distancia.
struct StopRowLabel: View {
    let stop: Stop
    var distance: Double?

    /// "Poste 688 · 21 · 22 · 350 m" en un solo texto, para que parta línea en vez de cortarse.
    private var subtitle: String {
        var parts: [String] = []
        if let number = stop.number {
            parts.append(stop.mode == .bizi
                ? String(localized: "bizi.station_number \(number)")
                : String(localized: "stop.post \(number)"))
        }
        if !stop.lines.isEmpty { parts.append(stop.lines.joined(separator: ", ")) }
        if let distance { parts.append(formatDistance(distance)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            ModeBadge(mode: stop.mode)
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name).font(.body).lineLimit(2)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if stop.mode == .bizi { BiziCounts(stop: stop, compact: true) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Icono y texto, o sólo el icono si no cabe.
private struct TitleOrIcon: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        if showsTitle {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
        } else {
            configuration.icon
        }
    }
}
