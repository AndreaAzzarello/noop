import SwiftUI
import Charts
import StrandAnalytics
import StrandDesign

/// fork: the "Accumulated stress" section of the Stress calendar (iOS) and of Stress (macOS). Experimental,
/// off by default. Pure maths in `CumulativeStress`; this only words and draws it.
///
/// Colours are deliberately neutral: the result is relative to the person's own month, so no band colour (which
/// reads as an absolute level) is used for the level or the bars.
struct ForkCumulativeStressSection: View {
    static let enabledKey = "fork.cumulativeStress.enabled"

    @AppStorage(ForkCumulativeStressSection.enabledKey) private var enabled = false
    private let makeByDay: () -> [String: Double]

    /// `byDay` is only evaluated while the switch is on.
    init(byDay: @autoclosure @escaping () -> [String: Double]) { makeByDay = byDay }

    var body: some View {
        if enabled {
            let r = CumulativeStress.compute(byDay: makeByDay(), todayKey: Repository.logicalDayKey(Date()))
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    Text("Accumulated stress", tableName: "Fork")
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    summary(r)
                    chart(r)
                    Text("Compared with your own last month, so a month that was stressful throughout can still read Balanced. Our estimate, not a medical measure.",
                         tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func summary(_ r: CumulativeStress.Result) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            if let level = r.level {
                Text(Self.levelName(level))
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let trend = r.trend {
                    Label(Self.trendName(trend), systemImage: Self.trendSymbol(trend))
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Text("Not enough days to compare weeks: \(Self.scoredDays(r.points, weeksAgo: 0)) scored in the last 7 days, \(Self.scoredDays(r.points, weeksAgo: 1)) in the 7 before, \(CumulativeStress.minWeekDays) needed in each.", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                Text("\(r.daysUsed) of \(CumulativeStress.windowDays) days used", tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            } else {
                if r.daysUsed < CumulativeStress.minDays {
                    Text("Not enough data: \(r.daysUsed) days scored, at least \(CumulativeStress.minDays) needed.", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Text("The latest score is more than \(CumulativeStress.maxStaleDays) days old.", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func chart(_ r: CumulativeStress.Result) -> some View {
        if r.daysUsed > 0 {
            Chart {
                ForEach(Array(r.points.enumerated()), id: \.offset) { i, v in
                    if let v {
                        BarMark(x: .value("Day", i), y: .value("Stress", v))
                            .foregroundStyle(StrandPalette.accent.opacity(0.75))
                    }
                }
                RuleMark(y: .value("Neutral", CumulativeStress.neutral))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .chartYScale(domain: 0...3)
            .chartYAxis { AxisMarks(values: [0, 1.5, 3]) }
            .chartXAxis(.hidden)
            .frame(height: 96)
            .accessibilityLabel(Text("Daily stress scores for the last \(CumulativeStress.windowDays) days", tableName: "Fork"))
        }
    }

    // MARK: Words

    /// Scored days in one of the two weeks the trend compares. `points` is oldest first, the last one today.
    static func scoredDays(_ points: [Double?], weeksAgo: Int) -> Int {
        points.dropLast(7 * weeksAgo).suffix(7).compactMap { $0 }.count
    }

    static func levelName(_ level: CumulativeStress.Level) -> String {
        switch level {
        case .buildingUp: return String(localized: "Building up", table: "Fork")
        case .balanced: return String(localized: "Balanced", table: "Fork")
        case .easingOff: return String(localized: "Easing off", table: "Fork")
        }
    }

    static func trendName(_ trend: CumulativeStress.Trend) -> String {
        switch trend {
        case .rising: return String(localized: "Rising versus last week", table: "Fork")
        case .steady: return String(localized: "Steady versus last week", table: "Fork")
        case .falling: return String(localized: "Falling versus last week", table: "Fork")
        }
    }

    static func trendSymbol(_ trend: CumulativeStress.Trend) -> String {
        switch trend {
        case .rising: return "arrow.up.right"
        case .steady: return "arrow.right"
        case .falling: return "arrow.down.right"
        }
    }
}
