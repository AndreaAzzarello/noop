import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// fork: reads what `EnergyBank.compute` needs and answers with a state the card can draw.
///
/// Nothing is stored and no timer runs: the card asks when Today refreshes (`repo.refreshSeq`, bumped after
/// each history offload), and the heavy part (a day of heart rate + the personal stress lens) is skipped
/// while the same night, Charge, naps and heart-rate fingerprint come back, the same gate `StressDayCurve`
/// uses.
@MainActor
enum ForkEnergyBankDay {

    /// UserDefaults key of the Experimental switch (Settings > Experimental). Off by default.
    nonisolated static let enabledKey = "fork.energyBank.enabled"

    enum State {
        case ready(EnergyBank.Result)
        /// No main night found, or one still in progress.
        case noNight
        /// The last night began 40 h ago or more; the curve stops rather than guess.
        case paused
        /// A night exists but it has no Charge (history not synced yet, strap not worn overnight, or the
        /// Charge baseline still calibrating): the cause cannot be told from here, so the card says so.
        case noCharge
    }

    private struct Memo { let key: String; let state: State }
    private static var memo: Memo?

    static func today(repo: Repository, profile: ProfileStore, now: Date = Date()) async -> State {
        let nowTs = Int(now.timeIntervalSince1970)
        // 3 days covers the 40 h pause window; navDays + mainNightGroup are the Sleep tab's own selectors.
        let sessions = await repo.allSleepSessions(days: 3)
        guard let latest = SleepModel.navDays(navSessions: sessions).first else { return .noNight }
        guard let night = nightAndNaps(latest, habitualMidsleepSec: await repo.habitualMidsleepSec()),
              night.wake < nowTs else { return .noNight }
        let (wake, onset, naps) = night
        if EnergyBank.isPaused(now: nowTs, nightOnset: onset) { return .paused }
        let day = repo.days.last { $0.day == Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(wake))) }
        guard let charge = day?.recovery else { return .noCharge }

        let restingHR = day?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        let hrMax = profile.effortHRmax ?? Double(profile.hrMax)

        let tz = TimeZone.current.secondsFromGMT(for: now)
        // The hour holding the wake time, so its stress hour sees the same samples live and recomputed.
        let from = ((wake + tz) / 3_600) * 3_600 - tz
        let fingerprint = await repo.hrFingerprintUnion(from: from, to: nowTs)
        guard !fingerprint.isEmpty else { return memo?.state ?? .noNight }
        let key = ["\(wake)", "\(onset)", "\(charge)", "\(restingHR)", "\(hrMax)", fingerprint,
                   napKey(naps)].joined(separator: "|")
        if let memo, memo.key == key { return memo.state }

        let hr = await repo.hrSamples(from: from, to: nowTs, limit: 200_000)
        var stress: [DaytimeStress.HourPoint] = []
        if !hr.isEmpty {
            let cal = Calendar.current
            let mode = await DaytimeStressMode.selected(
                repo: repo, startOfToday: cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(wake))),
                calendar: cal, personalBaseline: true)
            // No personal baseline yet: the day-relative lens moves with every new hour, so stress and
            // rest are left out rather than shown unstable.
            if case .baselineRelative = mode {
                let gravity = await repo.gravitySamplesUnion(from: from, to: nowTs, limit: 200_000)
                stress = await runUnescalated {
                    DaytimeStress.analyze(hr: hr, rr: [], gravity: gravity, tzOffsetSeconds: tz, mode: mode).hours
                }
            }
        }
        let state: State = EnergyBank.compute(
            charge: charge, wake: wake, now: nowTs, nightOnset: onset, hr: hr, naps: naps, stress: stress,
            tzOffsetSeconds: tz, restingHR: restingHR, hrMax: hrMax).map(State.ready) ?? .noNight
        memo = Memo(key: key, state: state)
        return state
    }

    /// The key a memo would use is exposed for tests: changing a nap's bounds must change it.
    static func napKey(_ naps: [(start: Int, end: Int)]) -> String {
        naps.map { "\($0.start)-\($0.end)" }.joined(separator: ",")
    }

    /// Splits `latest` into the main night's wake and onset and the naps after it, with the Sleep tab's own
    /// selectors. Blocks outside the main night group that start after the wake are naps; the fragments of
    /// a split night are inside the group, so they neither recharge nor count twice. Pure, so the
    /// split-night case is testable without a repository.
    static func nightAndNaps(_ latest: [CachedSleepSession], habitualMidsleepSec: Int?)
        -> (wake: Int, onset: Int, naps: [(start: Int, end: Int)])? {
        let main = SleepView.mainNightGroup(latest, habitualMidsleepSec: habitualMidsleepSec)
        guard let wake = main.map(\.endTs).max() else { return nil }
        let mainStarts = Set(main.map(\.startTs))
        // The real start of the night, not the displayed bedtime: the 40 h pause rule counts from it.
        return (wake, main.map(\.effectiveStartTs).min() ?? wake,
                latest.filter { !mainStarts.contains($0.startTs) && $0.effectiveStartTs >= wake }
                    .map { (start: $0.effectiveStartTs, end: $0.endTs) })
    }

    static func resetForTest() { memo = nil }
}
