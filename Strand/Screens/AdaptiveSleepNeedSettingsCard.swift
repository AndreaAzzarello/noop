import SwiftUI
import StrandDesign

/// fork: G02/G03. The experimental switch for the adaptive sleep need (default off).
///
/// A row of `ForkExperimentalSection`, which owns the card frame and the "Experimental" heading, like
/// `WorkoutMovementSettingsCard` (G14). The switch re-arms the wind-down reminder at once through
/// `TonightSleepNeed.setEnabled`, so turning it off returns the reminder to the stored need without waiting for a refresh.
struct AdaptiveSleepNeedSettingsCard: View {
    let repo: Repository
    @State private var enabled = TonightSleepNeed.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text(String(localized: "Adaptive sleep need", table: "Fork"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            .onChangeCompat(of: enabled) { on in
                Task { await TonightSleepNeed.setEnabled(on, repo: repo) }
            }
            Text(String(localized: "Plans tonight's sleep from your personal need, today's Effort and your sleep debt, and moves the bedtime and the wind-down reminder to match. A planning estimate, not a measurement: it never feeds Effort or any score.", table: "Fork"))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
