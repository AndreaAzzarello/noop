import SwiftUI
import StrandDesign

/// fork: the Experimental section (Settings > Advanced on macOS, More > Experimental features on iOS). One card that gathers the fork's experimental switches
/// (G14 Movement, G02/G03 adaptive sleep need) under one heading and one sentence of what "experimental" means here.
///
/// Built on `StrandCard` with the Settings sections' layout, because `SettingsSection` is `private` to
/// `SettingsView.swift`. The upstream experimental cards stay where they are, right below this one. Each row keeps its
/// own switch, `UserDefaults` key and default; only the per-card frame and its "Experimental · " title are gone.
struct ForkExperimentalSection: View {
    let repo: Repository

    var body: some View {
        StrandCard(padding: NoopMetrics.space5) {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings").strandOverline()
                    HStack(spacing: NoopMetrics.space2 + 2) {
                        Image(systemName: "flask")
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text("Experimental")
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                Text("Estimates and trials: they can change, and they never feed Effort or any score.", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().overlay(StrandPalette.hairline)
                WorkoutMovementSettingsCard()
                Divider().overlay(StrandPalette.hairline)
                AdaptiveSleepNeedSettingsCard(repo: repo)
                #if os(iOS)
                Divider().overlay(StrandPalette.hairline)
                RhythmExperimentalRow()
                #endif
            }
        }
    }
}

#if os(iOS)
/// The Rhythm switch, moved here from Automations > Health insights on iOS. Same key, default and copy.
private struct RhythmExperimentalRow: View {
    @AppStorage(RhythmConsent.enabledKey) private var enabled = false
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Rhythm visualization (experimental)")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("An experimental picture of your beat-to-beat heart timing. Not an ECG and not a diagnosis. You'll read and accept an experimental note before it shows anything.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if enabled {
                Button { router.openRhythm() } label: { Label("Open Rhythm", systemImage: "waveform.path") }
                    .buttonStyle(.bordered).tint(StrandPalette.accent)
            }
        }
    }
}
#endif
