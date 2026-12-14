import SwiftUI
import StrandDesign

/// fork: the Experimental section of Settings > Advanced. One card that gathers the fork's experimental switches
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
                        Text("Experimental", tableName: "Fork")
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
            }
        }
    }
}
