import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// fork: the personal goals card (G04) on Today. Up to three progress bars; a goal set to 0 has no row and
// with no goal at all the card is not drawn. Anchored to today (the host draws it only then).
//
// Reads: steps arrive already resolved by the hosting Today screen. Zones 4-5 reads 14 days of the daily
// figures the scoring pass persisted, and strength sessions the last 8 days of workouts; each only while
// its goal is on, and only when the repository refreshes or a goal is switched on.

struct ForkGoalsCard: View {
    let steps: Double?

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    @AppStorage(ForkGoals.Keys.steps) private var stepsGoal = 0
    @AppStorage(ForkGoals.Keys.zoneHighMinutes) private var zoneGoal = 0
    @AppStorage(ForkGoals.Keys.strengthSessions) private var strengthGoal = 0

    @State private var week: HRZoneMinutes.WeekSummary?
    @State private var strengthCount: Int?

    /// Monday-first, like the zone card, so both count the same week.
    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    private var loadID: String { "\(repo.refreshSeq)-\(zoneGoal > 0)-\(strengthGoal > 0)" }

    var body: some View {
        if stepsGoal > 0 || zoneGoal > 0 || strengthGoal > 0 {
            NoopCard(tint: StrandPalette.accent) {
                VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                    Text(String(localized: "Goals", table: "Fork"))
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    if let goal = ForkGoals.progress(steps ?? 0, goal: stepsGoal) {
                        row(String(localized: "Steps today", table: "Fork"), color: StrandPalette.metricCyan,
                            progress: goal, value: steps.map { Self.grouped(Int($0)) } ?? "—",
                            goalText: Self.grouped(stepsGoal))
                    }
                    if let zone = ForkGoals.zoneHigh(week: week, goal: zoneGoal) {
                        row(String(localized: "Zones 4-5 this week", table: "Fork"), color: StrandPalette.hrZoneColor(5),
                            progress: zone.progress, value: ZoneMinutesWeek.minutesLabel(zone.progress.value),
                            goalText: ZoneMinutesWeek.minutesLabel(Double(zoneGoal)),
                            note: zone.isMinimum ? String(localized: "\(week?.missingDays ?? 0) days without data yet",
                                                          table: "Fork") : nil)
                    }
                    if let count = strengthCount, let goal = ForkGoals.progress(Double(count), goal: strengthGoal) {
                        row(String(localized: "Strength sessions this week", table: "Fork"), color: StrandPalette.accent,
                            progress: goal, value: "\(count)", goalText: "\(strengthGoal)")
                    }
                }
            }
            .task(id: loadID) { await load() }
            #if os(iOS)
            // The widget gets exactly the figures this card shows; no query of its own.
            .task(id: widgetKey) {
                ForkGoalsWidgetPublisher.publish(steps: steps, week: week, strengthCount: strengthCount)
            }
            #endif
        }
    }

    private var widgetKey: String {
        "\(steps.map { Int($0) } ?? -1)|\(week?.totalHigh ?? -1)|\(week?.missingDays ?? -1)|\(strengthCount ?? -1)"
            + "|\(stepsGoal)|\(zoneGoal)|\(strengthGoal)"
    }

    private func load() async {
        let today = Repository.localDayKey(Date())
        if zoneGoal > 0 {
            let records = await repo.zoneMinutesByDay(days: 14)
            if Task.isCancelled { return }
            week = HRZoneMinutes.week(containing: today, records: records,
                                      currentFingerprint: HRZoneMinutes.fingerprint(profile.hrZoneSet), today: today)
        }
        if strengthGoal > 0 {
            let rows = await repo.workoutRows(days: 8)
            if Task.isCancelled { return }
            strengthCount = ForkGoals.strengthSessions(rows: rows, weekContaining: today, now: Date(), calendar: calendar)
        }
    }

    private func row(_ title: String, color: Color, progress: ForkGoals.Progress, value: String,
                     goalText: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).strandOverline()
                Spacer(minLength: 0)
                if progress.isMet {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(color)
                }
                Text("\(value) / \(goalText)")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(StrandPalette.hairline.opacity(0.35))
                    Capsule().fill(color).frame(width: geo.size.width * progress.fraction)
                }
            }
            .frame(height: 6)
            if let note {
                Text(note)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([String(localized: "\(value) of \(goalText)", table: "Fork"), note]
            .compactMap { $0 }.joined(separator: ", "))
    }

    /// Same digit grouping as the Steps cards.
    private static func grouped(_ n: Int) -> String {
        ForkFormatters.decimalFormatter(maxFractionDigits: 0).string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
