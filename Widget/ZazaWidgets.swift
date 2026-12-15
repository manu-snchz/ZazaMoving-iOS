import SwiftUI
import WidgetKit

@main
struct ZazaWidgets: WidgetBundle {
    var body: some Widget {
        StopWidget()
        StopLiveActivity()
        NavLiveActivity()
    }
}

/// Colores de los modos para el widget (los mismos que la app).
enum WidgetPalette {
    static func color(_ mode: String) -> Color {
        switch mode {
        case "BIZI": return Color(red: 0x46 / 255, green: 0x86 / 255, blue: 0x7E / 255)
        case "BUS": return Color(red: 0xDB / 255, green: 0x29 / 255, blue: 0x1C / 255)
        default: return Color(red: 0, green: 0x99 / 255, blue: 0)
        }
    }

    static func symbol(_ mode: String) -> String {
        switch mode {
        case "BIZI": return "bicycle"
        case "BUS": return "bus.fill"
        default: return "tram.fill"
        }
    }
}

struct LineTag: View {
    let line: String
    let mode: String

    var body: some View {
        Text(line)
            .font(.system(.caption, design: .rounded, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minWidth: 30)
            .background(WidgetPalette.color(mode), in: RoundedRectangle(cornerRadius: 6))
    }
}
