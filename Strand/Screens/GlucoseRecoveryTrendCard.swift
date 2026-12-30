#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// fork: the Trends card relating a night's glucose variability to the next morning's Charge (informational only).
///
/// Shown only once `GlucoseContextModel.trendMinimumNights` nights have both a complete glucose record and a Charge.
/// It states a tendency over those nights, never a cause, and shows no p-value, score or advice.
struct GlucoseRecoveryTrendCard: View {

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = DexcomGlucoseStore.shared

    @ScopedAppStorage(DexcomPrefs.enabledKey) private var enabled = false
    @ScopedAppStorage(DexcomPrefs.targetLowKey) private var targetLow = DexcomPrefs.defaultTargetLow
    @ScopedAppStorage(DexcomPrefs.targetHighKey) private var targetHigh = DexcomPrefs.defaultTargetHigh

    @State private var trend: GlucoseContextModel.RecoveryTrend?

    private struct LoadKey: Hashable {
        let newestDay: String?
        let days: Int
        let sessions: Int
        let fetch: Date?
        let low: Int
        let high: Int
    }

    var body: some View {
        if DexcomPrefs.showsCard(enabled: enabled, linked: store.isLinked) {
            // Not a Group: empty, it has no child to carry the `.task`, so nothing would load.
            VStack(spacing: 0) {
                if let trend { card(trend) }
            }
            .task(id: LoadKey(newestDay: repo.days.last?.day, days: repo.days.count, sessions: repo.sleeps.count,
                              fetch: store.lastFetch, low: targetLow, high: targetHigh)) { await load() }
        }
    }

    private func load() async {
        let now = Date()
        let sessions = await repo.allSleepSessions(days: 90)
        let habitual = await repo.habitualMidsleepSec()
        let readings = await store.archivedReadings(from: now.addingTimeInterval(-91 * 86_400), to: now)
        guard !Task.isCancelled else { return }
        let targets = DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh)
        let nights = GlucoseContextModel.nightRecords(sessions: sessions, habitualMidsleepSec: habitual, readings: readings,
                                                      targets: targets) { Repository.dayString(Date(timeIntervalSince1970: Double($0))) }
        let recovery = repo.days.compactMap { d in d.recovery.map { (day: d.day, value: $0) } }
        trend = GlucoseContextModel.recoveryTrend(nights: nights, recovery: recovery)
    }

    private func card(_ t: GlucoseContextModel.RecoveryTrend) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("Glucose variability and Charge", tableName: "Fork")
                    .textCase(.uppercase)
                    .font(StrandFont.overline).tracking(1.6)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: Self.sentence(t.direction))
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("On \(t.nights) nights · r = \(Self.rText(t.r))", tableName: "Fork")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("It is a trend, not a cause.", tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Informational only: confirm in the Dexcom app before any treatment decision.", tableName: "Fork")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spoken(t)))
    }

    static func rText(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(2))) }

    static func sentence(_ d: GlucoseContextModel.TrendDirection) -> String {
        switch d {
        case .none:
            return String(localized: "No clear trend between a night's glucose variability and the next day's Charge.", table: "Fork",
                          comment: "Trends: the correlation is too weak to state a direction.")
        case .lowerRecovery:
            return String(localized: "On nights with higher glucose variability, the next day's Charge tends to be lower.", table: "Fork",
                          comment: "Trends: negative correlation between nightly glucose variability and next-day Charge.")
        case .higherRecovery:
            return String(localized: "On nights with higher glucose variability, the next day's Charge tends to be higher.", table: "Fork",
                          comment: "Trends: positive correlation between nightly glucose variability and next-day Charge.")
        }
    }

    static func spoken(_ t: GlucoseContextModel.RecoveryTrend) -> String {
        String(localized: "\(sentence(t.direction)) On \(t.nights) nights, correlation \(rText(t.r)). It is a trend, not a cause.", table: "Fork",
               comment: "VoiceOver: the glucose variability and Charge card. The sentence, number of nights, correlation.")
    }
}
#endif
