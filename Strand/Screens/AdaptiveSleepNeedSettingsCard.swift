import SwiftUI
import StrandDesign

/// fork: G02/G03. The experimental switch for the adaptive sleep need (default off).
///
/// Built on `StrandCard` with the Settings sections' layout, like `WorkoutMovementSettingsCard` (G14), because
/// `SettingsSection` is `private` to `SettingsView.swift`. The switch re-arms the wind-down reminder at once through
/// `TonightSleepNeed.setEnabled`, so turning it off returns the reminder to the stored need without waiting for a refresh.
struct AdaptiveSleepNeedSettingsCard: View {
    let repo: Repository
    @State private var enabled = TonightSleepNeed.isEnabled

    var body: some View {
        StrandCard(padding: NoopMetrics.space5) {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings").strandOverline()
                    HStack(spacing: NoopMetrics.space2 + 2) {
                        Image(systemName: "moon.zzz")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text(String(localized: "Experimental · Adaptive sleep need", table: "Fork"))
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                Text(String(localized: "Plans tonight's sleep from your personal need, today's Effort and your sleep debt, and moves the bedtime and the wind-down reminder to match. A planning estimate, not a measurement: it never feeds Effort or any score.", table: "Fork"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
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
            }
        }
    }
}
