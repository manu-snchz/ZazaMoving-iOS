import SwiftUI

@main
struct ZazaMovingApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(Appearance(rawValue: appearance)?.colorScheme)
        }
    }
}
