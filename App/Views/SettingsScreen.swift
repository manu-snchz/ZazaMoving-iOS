import CoreLocation
import SwiftUI
import ZazaCore

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @AppStorage(AppSettings.walkingPace) private var pace = WalkingPace.normal.rawValue
    @AppStorage(AppSettings.accessible) private var accessible = false
    @AppStorage(AppSettings.preferBikeLanes) private var bikeLanes = true
    @AppStorage(AppSettings.biziPass) private var biziPass = BiziPass.yearOrMonth.rawValue
    @AppStorage(AppSettings.smartBizi) private var smartBizi = true
    @AppStorage(AppSettings.keepScreenOn) private var keepScreenOn = true
    @AppStorage(AppSettings.navigation3D) private var navigation3D = false
    @AppStorage(AppSettings.showPlacesOnMap) private var showPlaces = true

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("settings.appearance") {
                    Picker("settings.theme", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in
                            Text(option.titleKey).tag(option.rawValue)
                        }
                    }
                }

                Section {
                    Picker("settings.walking_pace", selection: $pace) {
                        ForEach(WalkingPace.allCases, id: \.rawValue) { option in
                            Text(LocalizedStringKey("pace." + option.rawValue)).tag(option.rawValue)
                        }
                    }
                    let current = WalkingPace(rawValue: pace) ?? .normal
                    Text("pace.detail \(current.minutesPerKm) \(String(format: "%.1f", current.kmPerHour))")
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                    Toggle(isOn: $accessible) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings.accessible")
                            Text("settings.accessible_detail").font(.footnote).foregroundStyle(Color.textSecondary)
                        }
                    }
                    Toggle(isOn: $bikeLanes) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings.bike_lanes")
                            Text("settings.bike_lanes_detail").font(.footnote).foregroundStyle(Color.textSecondary)
                        }
                    }
                } header: {
                    Text("settings.routes")
                }

                Section {
                    Picker("settings.bizi_pass", selection: $biziPass) {
                        Text("bizi_pass.year").tag(BiziPass.yearOrMonth.rawValue)
                        Text("bizi_pass.day").tag(BiziPass.day.rawValue)
                        Text("bizi_pass.single").tag(BiziPass.single.rawValue)
                    }
                    Text(LocalizedStringKey(biziPass == BiziPass.yearOrMonth.rawValue ? "bizi_pass.detail_year" : "bizi_pass.detail_paid"))
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                    Toggle(isOn: $smartBizi) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings.smart_bizi")
                            Text("settings.smart_bizi_detail").font(.footnote).foregroundStyle(Color.textSecondary)
                        }
                    }
                    Toggle(isOn: $keepScreenOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings.keep_screen")
                            Text("settings.keep_screen_detail").font(.footnote).foregroundStyle(Color.textSecondary)
                        }
                    }
                    Toggle(isOn: $navigation3D) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings.nav_3d")
                            Text("settings.nav_3d_detail").font(.footnote).foregroundStyle(Color.textSecondary)
                        }
                    }
                } header: {
                    Text("settings.navigation")
                } footer: {
                    Text("settings.navigation_footer")
                }

                Section("settings.map") {
                    Toggle("settings.show_places", isOn: $showPlaces)
                }

                Section("settings.favourites") {
                    Toggle(
                        "settings.favourites_nearby",
                        isOn: Binding(
                            get: { model.favouritesNearbyFirst },
                            set: { model.setFavouritesNearbyFirst($0) }
                        )
                    )
                }

                Section("settings.location") {
                    if model.location.isAuthorized {
                        Label("settings.location.on", systemImage: "location.fill")
                    } else if model.location.status == .notDetermined {
                        Button("settings.location.allow") { model.location.request() }
                    } else {
                        Button("settings.location.open_settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }

                Section("settings.data") {
                    ForEach(TransportMode.allCases, id: \.self) { mode in
                        HStack {
                            Label {
                                Text(ModeStyle.titleKey(mode))
                            } icon: {
                                Image(systemName: ModeStyle.symbol(mode)).foregroundStyle(ModeStyle.color(mode))
                            }
                            Spacer()
                            statusView(mode)
                        }
                    }
                    Button("settings.refresh_now") {
                        Task { await model.refresh(force: true) }
                    }
                    .disabled(model.isRefreshing)
                }

                Section("settings.about") {
                    Text("settings.sources").font(.footnote)
                    Text("settings.osm").font(.footnote).foregroundStyle(Color.textSecondary)
                    Link("settings.source_code", destination: URL(string: "https://github.com/abeloris/ZazaMoving")!)
                    Link("settings.licence", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                    Text("settings.credits").font(.footnote).foregroundStyle(Color.textSecondary)
                    Text("settings.credits_routing").font(.footnote).foregroundStyle(Color.textSecondary)
                    LabeledContent("settings.version", value: version)
                }
            }
            .navigationTitle(Text("nav.settings"))
        }
    }

    @ViewBuilder
    private func statusView(_ mode: TransportMode) -> some View {
        let count = model.stops.filter { $0.mode == mode }.count
        if model.failedModes.contains(mode) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .accessibilityLabel(Text("settings.status.failed"))
        } else {
            Text("\(count)").foregroundStyle(Color.textSecondary).monospacedDigit()
        }
    }
}
