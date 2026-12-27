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
                Divider().overlay(StrandPalette.hairline)
                EnergyBankSwitchRow()
                Divider().overlay(StrandPalette.hairline)
                CumulativeStressSwitchRow()
                Divider().overlay(StrandPalette.hairline)
                MonthlyReportSwitchRow()
                Divider().overlay(StrandPalette.hairline)
                AlertnessSwitchRow()
                Divider().overlay(StrandPalette.hairline)
                OrthostaticSwitchRow()
                #if os(iOS)
                Divider().overlay(StrandPalette.hairline)
                RhythmExperimentalRow()
                Divider().overlay(StrandPalette.hairline)
                GpsRouteRecordingRow()
                Divider().overlay(StrandPalette.hairline)
                GhostRunSwitchRow()
                #endif
            }
        }
    }
}

/// fork: the switch for the energy battery card (off by default). Add the card itself from Customise on Today.
private struct EnergyBankSwitchRow: View {
    @AppStorage(ForkEnergyBankDay.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Energy battery", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("A 0 to 100 level that starts at today's Charge, recharges with naps and calm hours, and drains with effort and stress. Our own estimate, not a medical measure. After turning it on, add the card with Customize Today.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// fork: the switch for the accumulated stress section (off by default).
private struct CumulativeStressSwitchRow: View {
    @AppStorage(ForkCumulativeStressSection.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Accumulated stress", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("Shows whether the last month's stress is building up or easing off, compared with your own month. It appears in the Stress calendar on iPhone and in Stress on Mac. Our own estimate, not a medical measure.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// fork: the switch for the alertness forecast under the body clock in Sleep (off by default).
private struct AlertnessSwitchRow: View {
    @AppStorage(ForkAlertnessDay.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Alertness forecast", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("A curve from waking to bedtime showing when you are likely to be sharpest or slowest, from your body clock and recent sleep. It appears under the body clock in Sleep. Our own estimate, not a medical or safety measure. Unlike the energy battery, which tracks what the day has used so far, it looks ahead.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// fork: the switch for the orthostatic test, offered in Live (off by default).
private struct OrthostaticSwitchRow: View {
    @AppStorage(ForkOrthostatic.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Orthostatic test", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("A guided test in Live: 2 minutes lying, then 3 minutes standing, to see how your heart responds to standing up and to follow it against your own earlier tests. It needs the strap's live beat-to-beat signal, and gives no result when that signal is poor. Our own estimate, not a medical measure.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if os(iOS)
/// fork: the switch for recording a GPS route during a workout started in NOOP (on by default). Key and rule live in
/// `ForkGpsRoute`.
private struct GpsRouteRecordingRow: View {
    @AppStorage(ForkGpsRoute.recordingKey) private var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text(String(localized: "Record GPS route", table: "Fork"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text(String(localized: "Records your route during outdoor workouts you start in NOOP. Turn it off and NOOP never asks for your location. A route from your Apple Watch is still shown when Apple Health has one. It all stays on your device.", table: "Fork"))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// fork: the switch for the ghost run (off by default).
private struct GhostRunSwitchRow: View {
    @AppStorage(ForkGhost.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Ghost run", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("During a run with GPS on this iPhone, shows how many seconds you are ahead of or behind an earlier run of yours at the same distance. Choose the run before you start. Distance and time only, the route is not compared.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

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
