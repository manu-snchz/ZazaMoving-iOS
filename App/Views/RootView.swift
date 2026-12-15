import SwiftUI
import ZazaCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var bindable = model
        TabView(selection: $bindable.selectedTab) {
            MapScreen()
                .tabItem { Label("nav.map", systemImage: "map") }
                .tag(AppTab.map)
            NearbyScreen()
                .tabItem { Label("nav.nearby", systemImage: "location.magnifyingglass") }
                .tag(AppTab.nearby)
            FavouritesScreen()
                .tabItem { Label("nav.favourites", systemImage: "star") }
                .tag(AppTab.favourites)
            AlertsScreen()
                .tabItem { Label("nav.alerts", systemImage: "exclamationmark.bubble") }
                .badge(model.unseenAlertCount)
                .tag(AppTab.alerts)
            SettingsScreen()
                .tabItem { Label("nav.settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .sheet(item: $bindable.sheet) { sheet in
            sheetContent(sheet)
                .environment(model)
        }
        // Mientras la app está activa se refrescan los datos cada minuto.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await model.runLiveUpdates()
        }
        .onOpenURL { url in handle(url) }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .stop(let key):
            if let stop = model.stop(for: key) {
                StopSheet(stop: stop)
            } else {
                ContentUnavailableView("stop.not_found", systemImage: "questionmark.circle")
                    .presentationDetents([.medium])
            }
        case .point(let point):
            PlaceSheet(point: point)
        case .search:
            SearchSheet()
        case .journey:
            JourneyScreen()
        }
    }

    /// `zazamoving://stop/BUS:tuzsa-688` (desde el widget o un atajo) abre esa parada.
    private func handle(_ url: URL) {
        guard url.scheme == "zazamoving" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "stop":
            if let raw = parts.first, let key = StopKey.decode(raw), let stop = model.stop(for: key) {
                model.selectedTab = .map
                model.select(stop)
            }
        case "alerts":
            model.selectedTab = .alerts
        default:
            break
        }
    }
}
