import SwiftUI
import StrandDesign
import WhoopStore

/// fork: one workout of a calendar day (sport and duration), shared by the Calendar day sheet and the
/// Stress calendar's day card. Wraps at large Dynamic Type, never truncates; one VoiceOver element.
struct DayWorkoutRow: View {
    let workout: WorkoutRow
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var icon: CGFloat = 28

    var body: some View {
        let sport = SportDisplayName.localized(workout.sport)
        let minutes = DayWorkoutList.minutes(workout)
        let duration = minutes >= 60 ? String(localized: "\(minutes / 60)h \(minutes % 60)m") : String(localized: "\(minutes)m")
        return Button(action: onOpen) {
            HStack(spacing: NoopMetrics.space3) {
                Image(systemName: sportSymbol(workout.sport))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StrandPalette.effortColor)
                    .frame(width: icon, height: icon)
                    .background(StrandPalette.effortColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(verbatim: sport)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: NoopMetrics.space2)
                if minutes > 0 {
                    Text(verbatim: duration)
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, NoopMetrics.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: minutes > 0 ? "\(sport), \(String(localized: "\(minutes) min"))" : sport))
        .accessibilityAddTraits(.isButton)
    }
}
