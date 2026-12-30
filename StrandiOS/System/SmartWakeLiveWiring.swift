#if os(iOS)
import Foundation
import UIKit

/// Connects the live heart-rate stream to the Smart Wake detectors, the AlarmKit hand-off and the strap vibration.
///
/// Lives outside `StrandiOSApp` so the app entry keeps a one-line hook. The detector's schedule is built
/// once and rebuilt only when `AppModel.applySmartWakeSchedule()` runs (a change to the wake time,
/// weekdays, per-day overrides or the early window, and every foreground), so the ~1 Hz sample callback
/// no longer decodes the per-day overrides from UserDefaults on every sample. It is the same value the
/// AlarmKit fallbacks are armed from, so the detector and the alarms cannot disagree about the schedule.
@MainActor
enum SmartWakeLiveWiring {
    private static var cachedSchedule: SmartWakeSchedule?
    /// `LiveState.rrSeq` of the last RR packet handed to the controller, so each packet is passed on once.
    private static var lastRRSequence = -1
    /// The wake confirmation running after a double tap, if any (in memory only: when the app dies the
    /// confirmation alarm simply rings).
    private static var activeWakeCheck: SmartWakeWakeCheck?
    /// The maximum time of the morning's wake decision, and the one that already asked for a confirmation cycle (in
    /// memory; the cycle itself is persisted, so a repeat after a relaunch changes nothing).
    private static var recheckMaximum: Date?
    private static var recheckLatch: Date?
    /// How long after the maximum the cycle's first link is requested: past the strap's own maximum vibration (its arm
    /// must not overwrite it) and before maximum + N.
    private static let recheckStartDelay: TimeInterval = 120

    /// Wake confirmation after the maximum: once the stream passes the maximum by 2 min, a morning without a cycle
    /// (plain maximum ring, or an early wake that left none) gets its first link at maximum + N.
    private static func startRecheckAfterMaximum(at timestamp: Date) {
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *), let maximum = recheckMaximum, recheckLatch != maximum,
              timestamp >= maximum.addingTimeInterval(recheckStartDelay) else { return }
        recheckLatch = maximum
        Task { await SmartWakeAlarmScheduler.shared.startRecheckAtMaximum(maximumWakeTime: maximum, now: timestamp) }
        #endif
    }

    /// Drops the running wake check (its confirmation was withdrawn): a late "awake" must not act on a morning that no longer waits.
    static func endWakeCheck() { activeWakeCheck = nil }

    /// Feeds one heart-rate sample to the running wake check and acts on its outcome.
    private static func feedWakeCheck(bpm: Int, timestamp: Date) {
        guard var check = activeWakeCheck else { return }
        let outcome = check.ingest(bpm: bpm, at: timestamp, now: Date())
        activeWakeCheck = outcome == .waiting ? check : nil
        handleWakeCheck(outcome, maximumWakeTime: check.maximumWakeTime, runKind: check.runKind)
    }

    private static func handleWakeCheck(_ outcome: SmartWakeWakeCheck.Outcome, maximumWakeTime: Date,
                                        runKind: SmartWakeWakeCheck.RunKind) {
        switch outcome {
        case .waiting:
            return
        case .confirmedAwake:
            SmartWakeDiagnostics.record("wake check: awake confirmed (sustained rise of at least +\(Int(SmartWakeWakeCheck.Configuration.standard.riseThresholdBPM)) bpm over the sleep baseline)")
            SmartWakeStrapAlarm.current?.cancelConfirmation()   // the strap's confirmation vibration goes too
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *) {
                Task {
                    // At the maximum time nothing was moved: proof of wakefulness only withdraws the one-shot.
                    if runKind == .maximumTime { await SmartWakeAlarmScheduler.shared.cancelWakeCheckAlarm() }
                    else { await SmartWakeAlarmScheduler.shared.confirmEarlyWakeFromStrap(maximumWakeTime: maximumWakeTime) }
                }
            }
            #endif
        case .deadlinePassed:
            SmartWakeDiagnostics.record("wake check: no proof of wakefulness before the deadline; the confirmation alarm is due (AlarmKit alone decides whether it rings)")
        }
    }

    /// True while Smart Wake is on and the alarm list has no active alarm (nothing to arm). Read by the next commit to
    /// tell "first alarm switched on again" (needs the enable path) from an ordinary sync.
    private(set) static var hasNoActiveAlarm = false
    private static var scheduleResolved = false

    /// The single place a `SmartWakeSchedule` is built from the user's settings. On iOS 26 or later the alarm list is the
    /// source (nil when it has no active alarm: nothing is armed and the detector stays idle), and Smart Wake only
    /// decides whether it has early windows; before that, the single schedule the Alarms screen holds.
    static func makeSchedule(from behavior: BehaviorStore) -> SmartWakeSchedule? {
        guard SmartWakeScheduleOwner.listActive else { return legacySchedule(from: behavior) }
        return schedule(from: SmartWakeAlarmStore.currentBook(for: behavior), earlyWake: behavior.smartWakeEnabled)
    }

    /// The alarm list compiled into a schedule; nil without an active alarm.
    static func schedule(from book: SmartWakeAlarmBook, earlyWake: Bool) -> SmartWakeSchedule? {
        SmartWakeSchedule.compiled(days: book.effectiveDays().mapValues {
            SmartWakeDaySpec(minutes: $0.minutes, windowMinutes: $0.windowMinutes, label: $0.label, insistent: $0.insistent)
        }, earlyWake: earlyWake)
    }

    private static func legacySchedule(from behavior: BehaviorStore) -> SmartWakeSchedule {
        SmartWakeSchedule(
            wakeMinutes: behavior.smartAlarmMinutes,
            weekdays: behavior.smartAlarmWeekdays,
            overrides: WindDownNudge.perDayWakeOverrides,
            windowDuration: TimeInterval(behavior.smartWakeWindowMinutes * 60)
        )
    }

    /// Rebuilds the cached schedule and returns it.
    @discardableResult
    static func refreshSchedule(from behavior: BehaviorStore) -> SmartWakeSchedule? {
        let schedule = makeSchedule(from: behavior)
        cachedSchedule = schedule
        scheduleResolved = true
        hasNoActiveAlarm = SmartWakeScheduleOwner.listActive && schedule == nil
        // fork: G02b. The evening reminder reads each active day's maximum from here (nil without the alarm list).
        WindDownNudge.setSmartWakeMaxima(SmartWakeScheduleOwner.listActive ? schedule.map { s in
            Dictionary(uniqueKeysWithValues: (1...7).filter { s.isEnabled(onWeekday: $0) }.map { ($0, s.wakeMinutes(onWeekday: $0)) })
        } : nil)
        return schedule
    }

    /// The RR intervals of the newest packet, or none when it was already passed on (a heart-rate notification
    /// without RR leaves `rrSeq` unchanged). BLEManager publishes the RR just before the heart-rate callback.
    private static func newRR(from live: LiveState) -> [Int] {
        guard live.rrSeq != lastRRSequence else { return [] }
        lastRRSequence = live.rrSeq
        return live.rr
    }

    /// Builds the live controller and feeds it from the model's heart-rate callback.
    static func install(model: AppModel) -> SmartWakeLiveController {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            Task { @MainActor in SmartWakeAlarmScheduler.shared.startObserving() }
            Task { @MainActor in await SmartWakeTestAlarm.shared.sweep() }
        }
        #endif
        let controller = SmartWakeLiveController(schedule: refreshSchedule(from: model.behavior) ?? .standard)
        let strapAlarm = SmartWakeStrapAlarm(model: model)
        // fork: with an alarm list, insistence is per alarm (the global switch is ignored); without one, it is the global switch.
        strapAlarm.insistentResolver = { maximumWakeTime in
            var bookExists = false
            if case .book = SmartWakeAlarmBookStorage.peek(defaults: .standard) { bookExists = true }
            let weekday = Calendar.current.component(.weekday, from: maximumWakeTime)
            return SmartWakeInsistence.resolve(
                bookExists: bookExists, scheduleSaysInsistent: cachedSchedule?.isInsistent(onWeekday: weekday))
        }
        controller.onWindowSummary = { SmartWakeDiagnostics.record($0) }
        SmartWakeDiagnostics.onRecord = { [weak model] line in model?.live.append(log: AppModel.stamped(line)) }

        // When an early wake-up ends (double tap, or its vibration ran out) the WHOOP firmware alarm must not vibrate
        // again at the maximum time. Record the skip, then re-arm through the existing path, which searches for the
        // next occurrence after it. The re-arm also runs with the firmware alarm off, so nothing stays armed.
        strapAlarm.onEarlyWakeConfirmed = { [weak model] maximumWakeTime in
            guard let model else { return }
            if SmartWakeScheduleOwner.listActive, model.behavior.smartAlarmEnabled {
                SmartWakeFirmwareSkip.record(skipUntil: maximumWakeTime)
                SmartWakeDiagnostics.record("firmware alarm: this morning's occurrence skipped, next one armed")
            }
            model.applySmartAlarm()
        }

        // After a double tap with "Wake confirmation" on, the pure check watches the heart rate until the confirmation
        // alarm is due. The baseline is the engine's own pre-window median; without one nothing can be confirmed.
        // Called for every link of the confirmation cycle; `delay` is the time to that link's alarm.
        strapAlarm.sleepBaselineResolver = { [weak controller] in controller?.sleepBaselineMedian(for: $0) }
        strapAlarm.onWakeCheckStarted = { tapAt, maximumWakeTime, runKind, delay, baseline in
            var configuration = SmartWakeWakeCheck.Configuration.standard
            configuration.delay = delay
            let check = SmartWakeWakeCheck(doubleTapAt: tapAt, maximumWakeTime: maximumWakeTime, sleepBaselineBPM: baseline,
                                           configuration: configuration, runKind: runKind)
            activeWakeCheck = check
            SmartWakeDiagnostics.record("wake check: started, confirmation alarm in \(Int(check.configuration.delay / 60)) min, baseline \(baseline == nil ? "unavailable" : "known")")
            // A silent strap sends no samples: report the deadline once even then (no action, the alarm rings by itself).
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((check.configuration.delay + 1) * 1_000_000_000))
                guard var pending = activeWakeCheck, pending.doubleTapAt == tapAt else { return }
                let outcome = pending.evaluate(at: Date())
                if outcome != .waiting { activeWakeCheck = nil; handleWakeCheck(outcome, maximumWakeTime: maximumWakeTime, runKind: runKind) }
            }
        }

        // Event 57 during a wake-up run belongs to the run: no "smart alarm" notification sound and no re-arm of
        // tomorrow's alarm until the run ends. Outside a run the handler AppModel installed runs as before.
        let existingFirmwareFired = model.live.onSmartAlarmFired
        model.live.onSmartAlarmFired = { [weak strapAlarm] in
            if strapAlarm?.handleFirmwareFired() == true { return }
            existingFirmwareFired?()
        }

        // A strap double tap that ends a wake-up vibration is consumed here; any other tap goes on to the handler
        // AppModel installed (the user's double-tap action, or a Lift Log session's claim).
        let existingDoubleTap = model.live.onDoubleTap
        model.live.onDoubleTap = { [weak strapAlarm] in
            if strapAlarm?.handleDoubleTap() == true { return }
            existingDoubleTap?()
        }

        model.live.onSmartWakeHeartRateSample = { [weak controller, weak model] bpm, timestamp in
            // Also with Smart Wake off: the insistent repeat and the wake confirmation start from the maximum time.
            guard let model, SmartWakeScheduleOwner.listActive else { return }
            if !scheduleResolved { refreshSchedule(from: model.behavior) }
            guard let schedule = cachedSchedule else { return }   // fork: no active alarm, nothing to detect
            controller?.updateSchedule(schedule)
            let decision = controller?.ingest(
                bpm: bpm,
                at: timestamp,
                rr: newRR(from: model.live),
                isForeground: UIApplication.shared.applicationState == .active
            ) ?? .waiting
            strapAlarm.tick(now: timestamp)
            feedWakeCheck(bpm: bpm, timestamp: timestamp)
            startRecheckAfterMaximum(at: timestamp)

            guard case let .wake(reason) = decision, let maximumWakeTime = controller?.maximumWakeTime else { return }
            // Any wake decision (early or at the maximum) fixes the morning's maximum; the engine never reports the
            // maximum after an early wake, so the confirmation cycle is started from the sample stream instead.
            recheckMaximum = maximumWakeTime
            switch reason {
            case .lightSleep, .sustainedHeartRateRise:
                let label = reason == .lightSleep ? "light sleep" : "heart-rate rise"
                SmartWakeDiagnostics.record("early wake: \(label)")
                // The strap vibrates through its FIRMWARE alarm (armed a moment ahead, silent); the iPhone alarm is only
                // a backup that rings a few minutes later and is cancelled by a double tap. With no usable strap link
                // the iPhone alarm rings straight away, and the weekday's maximum-time alarm stays until a stop.
                let start = strapAlarm.beginEarly(reason: label, maximumWakeTime: maximumWakeTime, at: timestamp)
                if start != .alreadyRan { SmartWakeEarlyWakeRecord.record(at: timestamp, maximumWakeTime: maximumWakeTime) } // Today Night card; write-only
                #if canImport(AlarmKit)
                if #available(iOS 26.0, *), start != .alreadyRan {
                    let viaStrap = start == .started
                    Task {
                        await SmartWakeAlarmScheduler.shared.triggerEarlyWake(
                            at: timestamp, schedule: schedule,
                            alertDelay: viaStrap ? SmartWakeBackupPlan.defaultDelay : 8,
                            keepFallback: viaStrap)
                    }
                }
                #endif
            case .maximumWakeTime:
                SmartWakeEarlyWakeRecord.recordMaximumTime(at: timestamp)   // fork: Today Night card; write-only
                strapAlarm.beginAtMaximumTime(maximumWakeTime: maximumWakeTime, at: timestamp)
            }
        }
        // The controller writes its baseline rarely; save the tail when the app is suspended.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak controller] _ in
            controller?.flushPersistence()
            // A change still waiting for its quiet period would otherwise wait until the app next runs.
            SmartWakeCommitDebouncer.shared.flush()
        }
        return controller
    }
}
#endif
