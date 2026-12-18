import SwiftUI
import StrandDesign

/// fork: More > Experimental features. Hosts the experimental switches that used to sit in Settings > Advanced
/// (and Automations > Health insights). The cards, keys, defaults and copy are the originals; this only frames them.
struct ExperimentalFeaturesView: View {
    var body: some View {
        ScreenScaffold(
            title: LocalizedStringKey(String(localized: "Experimental features", table: "Fork")),
            subtitle: LocalizedStringKey(String(localized: "Features in trial: they can change or be inaccurate.", table: "Fork"))
        ) {
            SettingsView(experimentalOnly: true)
        }
    }
}
