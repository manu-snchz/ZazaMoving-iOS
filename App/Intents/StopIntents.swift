import AppIntents
import Foundation
import ZazaCore

/// "Oye Siri, próximos en Plaza España con ZazaMoving": dice los próximos pasos (o las bicis libres)
/// sin abrir la app. También sale en Atajos y en Spotlight.
struct NextArrivalsIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.next.title"
    static let description = IntentDescription("intent.next.description")

    @Parameter(title: "widget.stop")
    var stop: StopEntity

    init() {}

    init(stop: StopEntity) {
        self.stop = stop
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let storage = SharedStorage()
        guard let key = StopKey.decode(stop.id), let found = storage.allCachedStops().first(where: { $0.key == key }) else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "intent.next.unknown")))
        }
        if let bizi = found.bizi {
            let text = bizi.inService
                ? String(localized: "intent.next.bizi \(found.name) \(bizi.bikesAvailable) \(bizi.docksAvailable)")
                : String(localized: "intent.next.bizi_closed \(found.name)")
            return .result(dialog: IntentDialog(stringLiteral: text))
        }
        let repository = ArrivalsRepository(
            remote: ZaragozaRemoteSource(),
            tramStopIds: { storage.loadStops(.tram).map { $0.key.apiId } }
        )
        guard case .success(let result) = await repository.arrivals(for: found) else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "intent.next.failed \(found.name)")))
        }
        let next = result.sorted().prefix(3).map { arrival -> String in
            switch arrival.estimate {
            case .atStop: return String(localized: "intent.next.row_now \(arrival.line) \(arrival.destination)")
            case .inMinutes(let minutes): return String(localized: "intent.next.row \(arrival.line) \(arrival.destination) \(minutes)")
            case .noEstimate: return String(localized: "intent.next.row_unknown \(arrival.line) \(arrival.destination)")
            }
        }
        guard !next.isEmpty else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "intent.next.none \(found.name)")))
        }
        return .result(dialog: IntentDialog(stringLiteral: "\(found.name): " + next.joined(separator: ". ") + "."))
    }
}

struct ZazaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextArrivalsIntent(),
            phrases: [
                "Próximos en \(\.$stop) con \(.applicationName)",
                "Cuánto le queda en \(\.$stop) con \(.applicationName)",
                "Next arrivals at \(\.$stop) with \(.applicationName)",
            ],
            shortTitle: "intent.next.short",
            systemImageName: "bus.fill"
        )
    }
}
