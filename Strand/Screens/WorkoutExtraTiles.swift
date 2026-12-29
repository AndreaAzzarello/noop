import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Workout detail: extra stat tiles
//
// Same `StatTile` as DURATION / AVG HR / MAX HR / CALORIES, dropped into that grid by `WorkoutDetailView`.
// Each draws nothing when it has no figure, so the grid never shows a placeholder or a zero for them.

/// The session's Effort. Its body is empty when the row carries no strain.
struct WorkoutEffortTile: View {
    let strain: Double?
    let scale: EffortScale

    var body: some View {
        if let effort = WorkoutWindowMetrics.effort(strain: strain, scale: scale) {
            StatTile(label: "Effort",
                     value: ForkText.localizedDecimal(effort.value),
                     caption: effort.scale == .whoop ? String(localized: "of 21", table: "Fork") : String(localized: "of 100"),
                     accent: StrandPalette.effortColor)
        }
    }
}

/// G14: the share of the session spent moving. Empty when `share` is nil (no or too little strap motion data).
struct WorkoutMovementTile: View {
    let share: Double?

    var body: some View {
        if let share {
            StatTile(label: LocalizedStringKey(String(localized: "Movement", table: "Fork")),
                     value: "\(Int((share * 100).rounded()))%",
                     caption: String(localized: "of the time moving", table: "Fork"),
                     accent: StrandPalette.accent)
        }
    }
}

/// G14: the experimental switch for the Movement tile. A row of `ForkExperimentalSection`, which owns the card frame
/// and the "Experimental" heading.
struct WorkoutMovementSettingsCard: View {
    @AppStorage(WorkoutWindowMetrics.movementKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text(String(localized: "Movement in workout detail", table: "Fork"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text(String(localized: "Shows how much of a workout the strap measured you moving, beside Effort. It never feeds Effort or any score.", table: "Fork"))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Steps for a court or field sport. Its body is empty unless a source counted steps in the window.
struct WorkoutCourtStepsTile: View {
    let steps: WorkoutWindowMetrics.Steps?
    var estimate: WorkoutWindowMetrics.DistanceEstimate? = nil
    var system: UnitSystem = .metric

    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = AppLanguage.activeLocale
        return f
    }()

    var body: some View {
        if let steps {
            StatTile(label: "Steps",
                     value: Self.countFormatter.string(from: NSNumber(value: steps.count)) ?? "\(steps.count)",
                     caption: WorkoutWindowMetrics.stepsCaption(source: Self.caption(steps.source),
                                                                estimate: estimate, system: system,
                                                                locale: AppLanguage.activeLocale),
                     accent: StrandPalette.metricCyan)
        }
    }

    private static func caption(_ source: WorkoutWindowMetrics.StepSource) -> String {
        switch source {
        case .imported: return String(localized: "Imported")
        case .strap: return String(localized: "strap", table: "Fork")
        case .phone: return String(localized: "phone", table: "Fork")
        }
    }
}
