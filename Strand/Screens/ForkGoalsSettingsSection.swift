import SwiftUI
import StrandDesign

// fork: the three personal goals (G04) in Settings. Nothing is read-modify-written on load: a value is
// stored only when the user taps a stepper, and 0 means the goal is off.

struct ForkGoalsSettingsSection: View {
    @AppStorage(ForkGoals.Keys.steps) private var steps = 0
    @AppStorage(ForkGoals.Keys.zoneHighMinutes) private var zoneHighMinutes = 0
    @AppStorage(ForkGoals.Keys.strengthSessions) private var strengthSessions = 0

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            divider
            Text(String(localized: "Goals", table: "Fork")).strandOverline()
            goalRow(String(localized: "Steps per day", table: "Fork"), value: $steps,
                    limit: ForkGoals.Limits.steps, step: 1_000, suggested: 8_000)
            goalRow(String(localized: "Minutes in zones 4-5 per week", table: "Fork"), value: $zoneHighMinutes,
                    limit: ForkGoals.Limits.zoneHighMinutes, step: 5, suggested: 75)
            goalRow(String(localized: "Strength sessions per week", table: "Fork"), value: $strengthSessions,
                    limit: ForkGoals.Limits.strengthSessions, step: 1, suggested: 2)
            Text(String(localized: "Set a goal to 0 to turn it off. Goals stay on this device.", table: "Fork"))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        #if os(iOS)
        // Goals reach the widget at once, without waiting for Today to be shown.
        .onChange(of: "\(steps)|\(zoneHighMinutes)|\(strengthSessions)") { _ in
            ForkGoalsWidgetPublisher.publish()
        }
        #endif
    }

    private var divider: some View {
        Rectangle().fill(StrandPalette.hairline).frame(height: 1).padding(.vertical, 4)
    }

    private func goalRow(_ title: String, value: Binding<Int>, limit: Int, step: Int,
                         suggested: Int) -> some View {
        HStack(alignment: .center, spacing: NoopMetrics.space4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(String(localized: "Suggested: \(Self.grouped(suggested))", table: "Fork"))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: NoopMetrics.space2) {
                Text(Self.display(value.wrappedValue))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(value.wrappedValue > 0 ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    .frame(width: NoopMetrics.formValueColumnWidth, alignment: .center)
                Stepper(title, value: value, in: 0...limit, step: step)
                    .labelsHidden()
                    .accessibilityLabel(title)
                    .accessibilityValue(Self.display(value.wrappedValue))
            }
            .fixedSize()
        }
        .frame(minHeight: 32)
    }

    /// Same digit grouping as the Steps cards.
    private static func grouped(_ n: Int) -> String {
        ForkFormatters.decimalFormatter(maxFractionDigits: 0).string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private static func display(_ n: Int) -> String {
        n > 0 ? grouped(n) : String(localized: "Off", table: "Fork")
    }
}
