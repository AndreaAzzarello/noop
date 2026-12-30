#if os(iOS) && canImport(AlarmKit)
import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

@available(iOS 26.0, *)
private struct SmartWakeAlarmMetadata: AlarmMetadata {}

/// The system-owned maximum-time alarm and the early-wake handoff.
///
/// A separate recurring AlarmKit alarm is kept for each weekday. When Smart Wake detects
/// a valid early trigger, it schedules a one-shot alarm first, then replaces only that
/// weekday's fallback. Dismissing the early alarm re-arms that weekday through its stop intent.
@available(iOS 26.0, *)
@MainActor
final class SmartWakeAlarmScheduler {
    static let shared = SmartWakeAlarmScheduler()

    private let manager = AlarmManager.shared
    private let defaults = UserDefaults.standard

    private let enabledKey = "smartWake.alarmKit.enabled"
    private let scheduleKey = "smartWake.alarmKit.schedule"
    private let earlyAlarmIDKey = "smartWake.alarmKit.earlyAlarmID"
    private let earlyAlarmWeekdayKey = "smartWake.alarmKit.earlyAlarmWeekday"
    private let earlyAlarmScheduledKey = "smartWake.alarmKit.earlyAlarmScheduled"
    /// True while the early one-shot is only a delayed BACKUP to the strap vibration: the weekday's maximum-time
    /// fallback stays armed beside it until an explicit stop.
    private let earlyKeepsFallbackKey = "smartWake.alarmKit.earlyKeepsFallback"
    private let lastErrorKey = "smartWake.alarmKit.lastError"
    private let fallbackSlotsKey = "smartWake.alarmKit.fallbackSlots"
    private let lastOSVersionKey = "smartWake.alarmKit.lastOSVersion"
    private static var currentOSVersion: String { ProcessInfo.processInfo.operatingSystemVersionString }
    private var updatesTask: Task<Void, Never>?
    private var authorizationTask: Task<Void, Never>?
    private var handoffInProgress = false
    /// Tail of the serial operation queue. enable / sync / disable / early-wake / reconcile all run
    /// one after another, so the foreground re-sync triggered by the AlarmKit permission prompt can
    /// never interleave with the `enable` that is still waiting on that prompt.
    private var queueTail: Task<Void, Never>?
    /// Debounce for re-arms and once-a-day gate for reconcile log lines; both in memory only.
    private var fallbackReconciler = SmartWakeFallbackReconciler()
    private var reconcileLogThrottle = SmartWakeLogThrottle()

    static let revokedAuthorizationMessage = "Alarm permission was revoked in Settings."

    enum SyncOutcome: Equatable {
        /// Nothing needed doing (disabled, already in sync, or authorization not yet decided).
        case unchanged
        /// The schedule was applied.
        case synced
        /// The user revoked the Alarms permission; Smart Wake has been switched off.
        case denied
        /// AlarmKit refused the schedule update. Existing alarms were kept and enabled stays on.
        case failed
    }

    enum EnableOutcome: Equatable {
        /// Authorized and every fallback scheduled.
        case enabled
        /// Authorized, but AlarmKit refused part of the schedule. Existing alarms were kept and the
        /// next sync retries.
        case enabledWithError
        /// Not authorized (or the request itself failed): nothing is armed and Smart Wake is off.
        case notAuthorized
    }

    /// Two alarm IDs per weekday. A reschedule installs the new alarm in the idle slot and only
    /// then removes the live one, so there is no moment with zero fallbacks. Slot 0 keeps the IDs
    /// shipped before slots existed, so alarms already on a device are adopted as they are.
    private static let fallbackIDsBySlot: [[Int: UUID]] = [
        [
            1: UUID(uuidString: "A1000000-0000-4000-8000-000000000001")!,
            2: UUID(uuidString: "A1000000-0000-4000-8000-000000000002")!,
            3: UUID(uuidString: "A1000000-0000-4000-8000-000000000003")!,
            4: UUID(uuidString: "A1000000-0000-4000-8000-000000000004")!,
            5: UUID(uuidString: "A1000000-0000-4000-8000-000000000005")!,
            6: UUID(uuidString: "A1000000-0000-4000-8000-000000000006")!,
            7: UUID(uuidString: "A1000000-0000-4000-8000-000000000007")!
        ],
        [
            1: UUID(uuidString: "B1000000-0000-4000-8000-000000000001")!,
            2: UUID(uuidString: "B1000000-0000-4000-8000-000000000002")!,
            3: UUID(uuidString: "B1000000-0000-4000-8000-000000000003")!,
            4: UUID(uuidString: "B1000000-0000-4000-8000-000000000004")!,
            5: UUID(uuidString: "B1000000-0000-4000-8000-000000000005")!,
            6: UUID(uuidString: "B1000000-0000-4000-8000-000000000006")!,
            7: UUID(uuidString: "B1000000-0000-4000-8000-000000000007")!
        ]
    ]

    private static func fallbackID(weekday: Int, slot: Int) -> UUID? {
        guard fallbackIDsBySlot.indices.contains(slot) else { return nil }
        return fallbackIDsBySlot[slot][weekday]
    }

    private var allFallbackIDs: [UUID] {
        Self.fallbackIDsBySlot.flatMap { $0.values }
    }

    /// Weekday → live slot (0 or 1). A missing entry means slot 0.
    private func loadSlots() -> [Int: Int] {
        guard let data = defaults.data(forKey: fallbackSlotsKey),
              let raw = try? JSONDecoder().decode([String: Int].self, from: data)
        else { return [:] }
        var slots: [Int: Int] = [:]
        for (key, value) in raw {
            if let weekday = Int(key), (1...7).contains(weekday), (0...1).contains(value) {
                slots[weekday] = value
            }
        }
        return slots
    }

    private func activeSlot(for weekday: Int) -> Int {
        loadSlots()[weekday] ?? 0
    }

    private func setActiveSlot(_ slot: Int, for weekday: Int) {
        var slots = loadSlots()
        // Idempotent: an unchanged value must not write (every write notifies UserDefaults observers).
        if slots[weekday] == slot { return }
        slots[weekday] = slot
        let raw = Dictionary(uniqueKeysWithValues: slots.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: fallbackSlotsKey)
        }
    }

    private func activeFallbackID(for weekday: Int) -> UUID? {
        Self.fallbackID(weekday: weekday, slot: activeSlot(for: weekday))
    }

    /// Both slots of a weekday: the live one and the idle one.
    private func fallbackIDs(for weekday: Int) -> [UUID] {
        (0...1).compactMap { Self.fallbackID(weekday: weekday, slot: $0) }
    }

    private func presentAlarmIDs() -> Set<UUID> {
        Set((try? manager.alarms)?.map(\.id) ?? [])
    }

    private init() {}

    fileprivate func serialized<T>(_ operation: @escaping () async -> T) async -> T {
        let previous = queueTail
        let task = Task { () -> T in
            await previous?.value
            return await operation()
        }
        queueTail = Task { _ = await task.value }
        return await task.value
    }

    var isAuthorized: Bool {
        manager.authorizationState == .authorized
    }

    /// True only when the user has explicitly refused (or later revoked) the Alarms permission.
    var isDenied: Bool {
        manager.authorizationState == .denied
    }

    var isConfigured: Bool {
        defaults.bool(forKey: enabledKey) && isAuthorized
    }

    /// The last concrete AlarmKit failure, retained locally for the Smart Wake settings UI.
    var lastErrorDescription: String? {
        defaults.string(forKey: lastErrorKey)
    }

    private func log(_ message: String) {
        SmartWakeDiagnostics.record(message, defaults: defaults)
    }

    /// Current state for the Diagnostics section: authorization, what is saved and which of each
    /// weekday's two slots actually exist in the system alarm list. No heart-rate data.
    func diagnosticsSnapshot() -> String {
        let present = presentAlarmIDs()
        func flag(_ id: UUID?) -> String { id.map { present.contains($0) ? "armed" : "-" } ?? "n/a" }
        func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        var rows = [
            "iOS build: \(Self.currentOSVersion)",
            "Authorization: \(String(describing: manager.authorizationState))",
            "Enabled: \(defaults.bool(forKey: enabledKey))",
            "Last error: \(lastErrorDescription ?? "none")",
            "Fallbacks reinstalled for build: \(defaults.string(forKey: lastOSVersionKey) ?? "never")"
        ]
        if let schedule = loadSchedule() {
            let days = schedule.weekdays.isEmpty ? "every day" : schedule.weekdays.sorted().map(String.init).joined(separator: ",")
            rows.append("Saved schedule: maximum \(clock(schedule.wakeMinutes)), window \(Int(schedule.windowDuration / 60)) min, days \(days), \(schedule.overrides.count) day override(s)")
        } else {
            rows.append("Saved schedule: none")
        }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        for weekday in 1...7 {
            var alarmText = ""
            if let slot = loadSchedule()?.alarmProjection[weekday] {   // fork: which alarm this weekday belongs to
                alarmText = ", alarm \(clock(slot.minutes))" + (slot.label.map { " \"\($0)\"" } ?? "")
            }
            rows.append("\(names[weekday - 1]): live slot \(activeSlot(for: weekday) == 0 ? "A" : "B"), A \(flag(Self.fallbackID(weekday: weekday, slot: 0))), B \(flag(Self.fallbackID(weekday: weekday, slot: 1)))\(alarmText)")
        }
        if let raw = defaults.string(forKey: earlyAlarmIDKey), let id = UUID(uuidString: raw) {
            rows.append("Early alarm: \(present.contains(id) ? "armed" : "not armed"), weekday \(defaults.integer(forKey: earlyAlarmWeekdayKey)), scheduled flag \(defaults.bool(forKey: earlyAlarmScheduledKey))")
        } else {
            rows.append("Early alarm: none")
        }
        return rows.joined(separator: "\n")
    }

    /// Observe the system's alarm list so a dismissed one-shot early alarm restores its
    /// recurring fallback even if the stop intent could not run while the app was suspended.
    func startObserving() {
        if let currentAlarms = try? manager.alarms {
            Task { [weak self] in
                await self?.reconcile(with: currentAlarms)
            }
        }

        if updatesTask == nil {
            updatesTask = Task { [weak self] in
                for await alarms in AlarmManager.shared.alarmUpdates {
                    await self?.reconcile(with: alarms)
                }
            }
        }

        if authorizationTask == nil {
            authorizationTask = Task { [weak self] in
                for await state in AlarmManager.shared.authorizationUpdates {
                    if state == .denied {
                        await self?.handleRevokedAuthorization()
                    }
                }
            }
        }
    }

    private func reconcile(with alarms: [Alarm]) async {
        await serialized { await self.reconcileEarlyAlarm(with: alarms) }
    }

    private func handleRevokedAuthorization() async {
        await serialized { await self.disableForRevokedAuthorization() }
    }

    private func disableForRevokedAuthorization() async {
        // fork: the list keeps asking for a sync while the permission is refused; there is nothing left to remove.
        guard defaults.bool(forKey: enabledKey) else { return }
        log("authorization revoked; Smart Wake switched off and its alarms removed")
        defaults.set(Self.revokedAuthorizationMessage, forKey: lastErrorKey)
        defaults.set(false, forKey: enabledKey)
        await cancelAllManagedAlarms()
    }

    /// One reconcile log line per weekday per event per day. A repeating condition must not flood the log.
    private func logReconcile(_ event: String, weekday: Int, _ message: @autoclosure () -> String) {
        guard reconcileLogThrottle.shouldLog(event, weekday: weekday, now: Date()) else { return }
        log(message())
    }

    /// Why the list looked the way it did when a re-arm was decided: counts, which slots were seen, their
    /// states, the recorded live slot and whether reading the list failed. Slot labels only, no identifiers.
    private func rearmEvidence(weekday: Int, fresh: [Alarm]?, stream: [Alarm]) -> String {
        func label(_ id: UUID) -> String {
            for day in 1...7 {
                if id == Self.fallbackID(weekday: day, slot: 0) { return "A\(day)" }
                if id == Self.fallbackID(weekday: day, slot: 1) { return "B\(day)" }
            }
            return "other"
        }
        func describe(_ alarms: [Alarm]) -> String {
            let managed = alarms.filter { label($0.id) != "other" }
            let others = alarms.count - managed.count
            let rows = managed.map { "\(label($0.id))=\(String(describing: $0.state))" }.joined(separator: ",")
            return "\(alarms.count) alarms [\(rows)\(others > 0 ? ",other×\(others)" : "")]"
        }
        let live = loadSlots()[weekday].map { $0 == 0 ? "A" : "B" } ?? "unset"
        let freshText = fresh.map(describe) ?? "read failed"
        return "fresh \(freshText); stream \(describe(stream)); recorded live slot \(live)"
    }

    private func reconcileEarlyAlarm(with streamAlarms: [Alarm]) async {
        guard !handoffInProgress, defaults.bool(forKey: enabledKey) else { return }
        // The stream element is only a signal: by the time this serialized step runs it can predate an
        // alarm swap that finished meanwhile, and acting on it cancels or re-arms the wrong alarm.
        // Read the list as it is now; fall back to the stream's copy only if the read fails.
        let fresh = try? manager.alarms
        let alarms = fresh ?? streamAlarms

        if let raw = defaults.string(forKey: earlyAlarmIDKey),
           let earlyID = UUID(uuidString: raw),
           let weekday = defaults.object(forKey: earlyAlarmWeekdayKey) as? Int,
           (1...7).contains(weekday) {
            let earlyIsPresent = alarms.contains(where: { $0.id == earlyID })
            let weekdayFallbackIDs = fallbackIDs(for: weekday)
            let fallbackIsPresent = alarms.contains(where: { weekdayFallbackIDs.contains($0.id) })
            if earlyIsPresent {
                // Evidence only: AlarmKit reports the one-shot as alerting. Whether audio played cannot be observed, and a
                // suspended app may see this late. Keyed by the one-shot so a backup and a confirmation stay distinct.
                if let alarm = alarms.first(where: { $0.id == earlyID }), case .alerting = alarm.state {
                    let prefix = String(raw.prefix(8))
                    logReconcile("early-alerting-\(prefix)", weekday: weekday,
                                 "reconcile: one-shot alarm \(prefix) reported alerting by AlarmKit (audio cannot be observed)")
                }
                // Recover a crash between scheduling the early alert and cancelling its fallback.
                if !defaults.bool(forKey: earlyAlarmScheduledKey) { defaults.set(true, forKey: earlyAlarmScheduledKey) }
                // A backup to the strap vibration leaves the maximum-time fallback in place: a stale alarm list
                // (iOS can deliver updates late with the app suspended) must never remove it.
                if !defaults.bool(forKey: earlyKeepsFallbackKey) {
                    for id in weekdayFallbackIDs where alarms.contains(where: { $0.id == id }) {
                        try? manager.cancel(id: id)
                    }
                }
            } else if defaults.bool(forKey: earlyAlarmScheduledKey) {
                // The early alert was scheduled and has now been dismissed. Skip today's maximum
                // time, then resume the normal weekly recurrence from the following week.
                logReconcile("early-dismissed", weekday: weekday, "reconcile: early alarm for weekday \(weekday) was dismissed; restoring its fallback")
                await Self.performRearmFallback(for: weekday, skipCurrentOccurrence: true)
            } else if fallbackIsPresent {
                // The process died before the early alert was actually scheduled; preserve today's fallback.
                defaults.removeObject(forKey: earlyAlarmIDKey)
                defaults.removeObject(forKey: earlyAlarmWeekdayKey)
                defaults.removeObject(forKey: earlyAlarmScheduledKey)
                defaults.removeObject(forKey: earlyKeepsFallbackKey)
            } else {
                await Self.performRearmFallback(for: weekday, skipCurrentOccurrence: false)
            }
            return
        }

        // Recover any weekday alarm removed by the system or a previous interrupted scheduling pass.
        guard let schedule = loadSchedule() else { return }
        let selectedDays = schedule.weekdays.isEmpty ? Set(1...7) : schedule.weekdays
        let present = Set(alarms.map(\.id))
        var occupied: [Int: Set<Int>] = [:]
        for weekday in 1...7 {
            occupied[weekday] = Set((0...1).filter { slot in
                Self.fallbackID(weekday: weekday, slot: slot).map(present.contains) ?? false
            })
        }
        let actions = fallbackReconciler.decide(
            occupied: occupied,
            selectedDays: selectedDays,
            activeSlots: loadSlots(),
            now: Date()
        )
        for action in actions {
            switch action {
            case let .cancelDeselected(weekday, slots):
                // A day that is no longer selected must not keep ringing; this retries a removal that failed.
                for slot in slots {
                    if let id = Self.fallbackID(weekday: weekday, slot: slot) { try? manager.cancel(id: id) }
                }
            case let .rearm(weekday):
                logReconcile("rearm", weekday: weekday, "reconcile: weekday \(weekday) has no fallback; re-arming ("
                    + rearmEvidence(weekday: weekday, fresh: fresh, stream: streamAlarms) + ")")
                await rearm(weekday: weekday, skipCurrentOccurrence: false)
            case let .adoptSlot(weekday, slot):
                // Adopt whichever slot is live, e.g. after a pass that died between scheduling the
                // new alarm and recording it.
                setActiveSlot(slot, for: weekday)
            case let .cancelIdle(weekday, slot):
                // Both slots hold an alarm: a previous swap could not remove the old one. The live
                // slot is the one recorded last; remove the other (a double alarm is better than none,
                // but it must not last).
                guard let idleID = Self.fallbackID(weekday: weekday, slot: slot) else { continue }
                logReconcile("both-slots", weekday: weekday, "reconcile: weekday \(weekday) has both slots armed; removing the superseded one")
                do {
                    try manager.cancel(id: idleID)
                } catch {
                    defaults.set("Could not remove a superseded Smart Wake alarm (will retry): \(error.localizedDescription)", forKey: lastErrorKey)
                }
            }
        }
    }

    /// Called only after the user explicitly enables Smart Wake.
    func enable(schedule: SmartWakeSchedule) async -> EnableOutcome {
        guard #available(iOS 26.0, *) else { return .notAuthorized }
        return await serialized { await self.performEnable(schedule: schedule) }
    }

    private func performEnable(schedule: SmartWakeSchedule) async -> EnableOutcome {
        log("enable requested; authorization \(String(describing: manager.authorizationState))")
        let authorization: AlarmManager.AuthorizationState
        if manager.authorizationState == .notDetermined {
            do {
                authorization = try await manager.requestAuthorization()
            } catch {
                defaults.set("AlarmKit authorization request failed: \(error.localizedDescription)", forKey: lastErrorKey)
                defaults.set(false, forKey: enabledKey)
                return .notAuthorized
            }
        } else {
            authorization = manager.authorizationState
        }
        guard authorization == .authorized else {
            defaults.set("AlarmKit authorization state: \(String(describing: authorization)). NOOP is not authorized to schedule system alarms.", forKey: lastErrorKey)
            defaults.set(false, forKey: enabledKey)
            await cancelAllManagedAlarms()
            return .notAuthorized
        }

        defaults.set(true, forKey: enabledKey)
        do {
            try await replaceFallbacks(with: schedule)
            defaults.removeObject(forKey: lastErrorKey)
            log("enable finished: all fallbacks scheduled")
            return .enabled
        } catch {
            log("enable finished with an error, existing alarms kept: \(error.localizedDescription)")
            // Authorized but AlarmKit refused (some of) the schedule. Keep whatever is already armed
            // and stay enabled: the next foreground sync retries, and the error stays visible.
            defaults.set("AlarmKit scheduling failed: \(error.localizedDescription)", forKey: lastErrorKey)
            return .enabledWithError
        }
    }

    func disable() async {
        await serialized { await self.performDisable() }
    }

    private func performDisable() async {
        log("disable requested; removing all Smart Wake alarms")
        await withdrawConfirmationIfOff(schedule: nil)   // before the keys are cleared below
        defaults.set(false, forKey: enabledKey)
        await cancelAllManagedAlarms()
    }

    /// Reconcile an already-authorized schedule after a settings change or foreground launch.
    /// This method never opens the system authorization prompt. `isEnabled` is read when the
    /// operation actually runs (after any in-flight `enable`), not when it was requested.
    @discardableResult
    func sync(isEnabled: @escaping () -> Bool, schedule: SmartWakeSchedule) async -> SyncOutcome {
        guard #available(iOS 26.0, *) else { return .unchanged }
        return await serialized { await self.performSync(enabled: isEnabled(), schedule: schedule) }
    }

    private func performSync(enabled: Bool, schedule: SmartWakeSchedule) async -> SyncOutcome {
        guard enabled else {
            await performDisable()
            return .unchanged
        }
        switch manager.authorizationState {
        case .authorized:
            break
        case .denied:
            // Only an explicit refusal switches Smart Wake off.
            await disableForRevokedAuthorization()
            return .denied
        default:
            // Not decided yet: leave the toggle and any existing alarms alone.
            log("sync skipped: authorization not decided, nothing changed")
            return .unchanged
        }
        // Wake confirmation or the day turned off: withdraw the pending confirmation first (the new `schedule` is the
        // truth here; the saved one is still the old one, and `.nothing` below returns early).
        await withdrawConfirmationIfOff(schedule: schedule)
        // Every foreground (and launch) reconciles against the system's actual alarm list. This is
        // deliberately independent of `alarmUpdates`: on recent iOS versions that stream may only be
        // delivered once the app runs again, so a dismissed early alarm whose stop intent did not run
        // overnight is repaired here, at the first foreground, and never depends on a live observer.
        if defaults.bool(forKey: enabledKey), let current = try? manager.alarms {
            await reconcileEarlyAlarm(with: current)
        }

        // An iOS update can silently drop or silence AlarmKit alarms, so a changed OS build forces
        // one reinstall of the fallbacks. It goes through the idle-slot swap, never through zero.
        let osChanged = defaults.string(forKey: lastOSVersionKey) != Self.currentOSVersion
        // fork: decide from what differs on the device, not from whether the schedule struct differs. After a disable the
        // saved schedule outlives the alarms it described, so it only counts as "what is installed" while enabled.
        let wasEnabled = defaults.bool(forKey: enabledKey)
        let plan = SmartWakeSyncPlan.make(previous: wasEnabled ? loadSchedule() : nil, next: schedule, osChanged: osChanged)
        switch plan {
        case .nothing:
            return .unchanged
        case .metadataOnly:
            // A window, insistence or the spelling of "every day" changed; every system alarm is already right.
            saveSchedule(schedule)
            log("sync: schedule metadata updated, no alarm change")
            return .unchanged
        case let .alarms(install, remove):
            log("sync: reinstalling weekdays \(install.sorted()), removing \(remove.sorted()) "
                + "(\(osChanged ? "iOS build changed" : "schedule changed"))")
        }
        defaults.set(true, forKey: enabledKey)
        do {
            try await replaceFallbacks(with: schedule, plan: plan)
            log("sync finished: scheduled weekdays up to date")
            return .synced
        } catch {
            log("sync failed, existing alarms kept, will retry: \(error.localizedDescription)")
            // Keep the alarms that are already armed and stay enabled; the next sync retries
            // (the saved schedule was not advanced, so it still differs). The WHOOP firmware alarm
            // is untouched.
            defaults.set("AlarmKit schedule update failed: \(error.localizedDescription)", forKey: lastErrorKey)
            return .failed
        }
    }

    /// Called only for a sustained-HR decision, never for the maximum-time detector result.
    /// Returns true when the early alarm is armed and the weekday's fallback has been replaced.
    @discardableResult
    ///
    /// `alertDelay` is how long after `receivedAt` the one-shot alarm rings. With `keepFallback` the one-shot is only
    /// a BACKUP to the strap vibration: the weekday's maximum-time fallback is not removed, and no backup is
    /// scheduled at all when it would not ring before the maximum time. A strap double tap then calls
    /// `confirmEarlyWakeFromStrap`; without one, both alarms stay armed.
    func triggerEarlyWake(at receivedAt: Date, schedule: SmartWakeSchedule,
                          alertDelay: TimeInterval = 8, keepFallback: Bool = false) async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        return await serialized {
            await self.performEarlyWake(at: receivedAt, schedule: schedule, alertDelay: alertDelay, keepFallback: keepFallback)
        }
    }

    private func performEarlyWake(at receivedAt: Date, schedule: SmartWakeSchedule,
                                  alertDelay: TimeInterval, keepFallback: Bool) async -> Bool {
        guard defaults.bool(forKey: enabledKey),
              manager.authorizationState == .authorized,
              loadSchedule() == schedule
        else { return false }

        let calendar = Calendar.current
        guard let maximumWakeTime = schedule.nextMaximumWakeTime(after: receivedAt, calendar: calendar) else { return false }
        let weekday = calendar.component(.weekday, from: maximumWakeTime)
        guard schedule.isEnabled(onWeekday: weekday),
              receivedAt < maximumWakeTime,
              receivedAt >= maximumWakeTime.addingTimeInterval(-schedule.windowDuration(for: maximumWakeTime, calendar: calendar)),   // fork: the day's own window
              let fallbackID = activeFallbackID(for: weekday)
        else { return false }

        handoffInProgress = true
        defer { handoffInProgress = false }
        log("early wake accepted for weekday \(weekday); scheduling one-shot alarm")
        let earlyID = UUID()
        let alertDate: Date
        if keepFallback {
            guard let backup = SmartWakeBackupPlan.backupDate(earlyAt: receivedAt, maximumWakeTime: maximumWakeTime,
                                                              delay: alertDelay) else {
                log("early wake accepted for weekday \(weekday); strap vibrates, no backup needed before the maximum time")
                return true
            }
            alertDate = max(backup, Date().addingTimeInterval(8))
        } else {
            alertDate = Date().addingTimeInterval(alertDelay)
        }
        let earlySchedule = Alarm.Schedule.fixed(alertDate)
        let configuration = Self.alarmConfiguration(
            schedule: earlySchedule,
            title: SmartWakeAlarmTitle.early(at: alertDate),
            stopIntent: SmartWakeRearmIntent(weekday: weekday, skipCurrentOccurrence: true, alarmID: earlyID.uuidString)
        )

        // Persist the handoff before the first async system call. If iOS kills the process between
        // scheduling and cancellation, the alarmUpdates observer can finish the reconciliation.
        defaults.set(earlyID.uuidString, forKey: earlyAlarmIDKey)
        defaults.set(weekday, forKey: earlyAlarmWeekdayKey)
        defaults.set(false, forKey: earlyAlarmScheduledKey)
        defaults.removeObject(forKey: earlyKeepsFallbackKey)
        do {
            // Schedule first. If this fails, the maximum-time fallback is still armed.
            try await manager.schedule(id: earlyID, configuration: configuration)
            defaults.set(true, forKey: earlyAlarmScheduledKey)
            if keepFallback {
                defaults.set(true, forKey: earlyKeepsFallbackKey)
                saveStub(maximumWakeTime: maximumWakeTime, id: earlyID, maximumMoved: false)
                log("backup alarm scheduled for \(Int(alertDate.timeIntervalSinceNow / 60)) min from now; weekday \(weekday) fallback kept")
                return true
            }
            log("early alarm scheduled; removing weekday \(weekday) fallback")
            saveStub(maximumWakeTime: maximumWakeTime, id: earlyID, maximumMoved: true)   // the maximum alarm is replaced by this one
            do {
                try manager.cancel(id: fallbackID)
                // The idle slot normally holds nothing; clear a leftover so it cannot ring as well.
                for id in fallbackIDs(for: weekday) where id != fallbackID { try? manager.cancel(id: id) }
            } catch {
                log("fallback removal failed (\(error.localizedDescription)); early alarm withdrawn, fallback kept")
                // Never leave two alarms armed for the same morning.
                try? manager.cancel(id: earlyID)
                defaults.removeObject(forKey: earlyAlarmIDKey)
                defaults.removeObject(forKey: earlyAlarmWeekdayKey)
                defaults.removeObject(forKey: earlyAlarmScheduledKey)
                defaults.removeObject(forKey: earlyKeepsFallbackKey)
                return false
            }
            return true
        } catch {
            log("early alarm could not be scheduled (\(error.localizedDescription)); fallback kept")
            defaults.removeObject(forKey: earlyAlarmIDKey)
            defaults.removeObject(forKey: earlyAlarmWeekdayKey)
            defaults.removeObject(forKey: earlyAlarmScheduledKey)
            defaults.removeObject(forKey: earlyKeepsFallbackKey)
            // Keep the maximum-time fallback; early wake is best-effort.
            return false
        }
    }

    /// Starts the wake confirmation after a strap double tap (`smartWake.confirmWake.enabled`): arms a one-shot
    /// phone alarm `delay` after the tap in the early slot, then replaces the backup with it. Unlike
    /// `confirmEarlyWakeFromStrap` it does NOT move the weekday's maximum-time alarm: everything stays armed
    /// until `confirmEarlyWakeFromStrap` is called with proof of wakefulness. Returns true when the confirmation
    /// alarm is armed; false leaves backup and maximum alarm exactly as they were (at worst they ring).
    @discardableResult
    func beginWakeCheck(doubleTapAt: Date, maximumWakeTime: Date,
                        runKind: SmartWakeWakeCheck.RunKind = .early,
                        delay: TimeInterval = SmartWakeWakeCheck.Configuration.standard.delay) async -> Bool {
        await serialized {
            await self.performBeginWakeCheck(doubleTapAt: doubleTapAt, maximumWakeTime: maximumWakeTime, runKind: runKind, delay: delay)
        }
    }

    private func performBeginWakeCheck(doubleTapAt: Date, maximumWakeTime: Date,
                                       runKind: SmartWakeWakeCheck.RunKind, delay: TimeInterval) async -> Bool {
        guard defaults.bool(forKey: enabledKey), manager.authorizationState == .authorized else {
            log("wake check: skipped, Smart Wake is off or AlarmKit is not authorized")
            return false
        }
        var configuration = SmartWakeWakeCheck.Configuration.standard
        configuration.delay = delay
        let weekday = Calendar.current.component(.weekday, from: maximumWakeTime)
        let kindLabel = runKind == .early ? "early wake" : "maximum time"
        let plan = SmartWakeWakeCheck.plan(
            runKind: runKind, doubleTapAt: doubleTapAt, maximumWakeTime: maximumWakeTime,
            switchOn: defaults.bool(forKey: SmartWakeStrapAlarm.confirmWakeKey),
            dayEnabled: loadSchedule()?.isEnabled(onWeekday: weekday) == true,
            configuration: configuration)
        // A tap too close to the still-armed maximum: that alarm rings in between, the confirmation follows it.
        let afterMaximum = plan == .skip(.tooCloseToMaximum) && doubleTapAt < maximumWakeTime
        if afterMaximum {
            log("wake check: too close to the maximum time for weekday \(weekday); the confirmation follows the maximum alarm")
        } else {
            guard case .schedule = plan else {
                if case .skip(.tooCloseToMaximum) = plan {
                    log("wake check: tap after the maximum time for weekday \(weekday): no confirmation, the maximum alarm already rang")
                } else if case let .skip(reason) = plan {
                    log("wake check: skipped (\(reason.rawValue), \(kindLabel)) for weekday \(weekday)")
                }
                return false
            }
        }
        guard activeFallbackID(for: weekday) != nil else {
            log("wake check: skipped, weekday \(weekday) has no armed fallback")
            return false
        }

        // A cycle already open for this maximum (the maximum-time start beat the tap) keeps its pending link.
        if let existing = loadChain(), existing.maximumWakeTime == maximumWakeTime, existing.links > 0 {
            log("wake recheck: tap ignored, link \(existing.links) of this cycle is already \(existing.isOpen ? "pending" : "ended (\(existing.endReason ?? "?"))")")
            return false
        }
        let alertDate = afterMaximum
            ? maximumWakeTime.addingTimeInterval(delay)
            : max(doubleTapAt.addingTimeInterval(delay), Date().addingTimeInterval(8))
        let skipsMaximum = runKind == .early && alertDate < maximumWakeTime
        guard let confirmID = await scheduleConfirmation(at: alertDate, weekday: weekday, skipsMaximum: skipsMaximum) else { return false }
        let alertClock = DateFormatter()
        alertClock.dateFormat = "HH:mm:ss"
        let liveActivities = ActivityAuthorizationInfo().areActivitiesEnabled ? "on" : "OFF"
        log("wake check: confirmation alarm \(confirmID.uuidString.prefix(8)) scheduled for \(alertClock.string(from: alertDate)) (\(Int(max(0, alertDate.timeIntervalSinceNow) / 60)) min from now, \(kindLabel)); weekday \(weekday)\(runKind == .early ? " maximum alarm kept" : ""); live activities \(liveActivities)")
        var chain = SmartWakeRecheckChain(maximumWakeTime: maximumWakeTime, isEarly: runKind == .early)
        let strap = strapState()
        registerLink(&chain, id: confirmID, at: alertDate, closedAt: doubleTapAt, skipsMaximum: skipsMaximum, by: "strap",
                     strap: SmartWakeRecheck.strapReaches(usable: strap.usable, at: alertDate, closedAt: doubleTapAt), why: strap.why)
        return true
    }

    /// Schedules one confirmation one-shot in the early slot and replaces the previous pending alarm (backup or
    /// confirmation) with it, never passing through zero. Returns its ID, or nil with everything left as it was.
    private func scheduleConfirmation(at alertDate: Date, weekday: Int, skipsMaximum: Bool) async -> UUID? {
        handoffInProgress = true
        defer { handoffInProgress = false }
        let confirmID = UUID()
        let alarmConfiguration = Self.alarmConfiguration(
            schedule: .fixed(alertDate),
            title: SmartWakeStrapAlarm.current?.earlyWakeOn ?? true   // fork
                ? SmartWakeAlarmTitle.early(at: alertDate) : SmartWakeAlarmTitle.wake(at: alertDate, earlyWake: false),
            // At the maximum time today's occurrence has passed and the weekly fallback was never moved: restore, never skip.
            stopIntent: SmartWakeRearmIntent(weekday: weekday, skipCurrentOccurrence: skipsMaximum, alarmID: confirmID.uuidString)
        )
        let previousID = defaults.string(forKey: earlyAlarmIDKey)
        let previousWeekday = defaults.object(forKey: earlyAlarmWeekdayKey)
        let previousScheduled = defaults.object(forKey: earlyAlarmScheduledKey)
        let previousKeeps = defaults.object(forKey: earlyKeepsFallbackKey)

        // Persist the handoff before the first async system call. keepsFallback is set up front: if iOS
        // kills the process after the alarm exists, reconciliation must never take it for a fallback replacement.
        defaults.set(confirmID.uuidString, forKey: earlyAlarmIDKey)
        defaults.set(weekday, forKey: earlyAlarmWeekdayKey)
        defaults.set(false, forKey: earlyAlarmScheduledKey)
        defaults.set(true, forKey: earlyKeepsFallbackKey)
        do {
            // Schedule first; the backup is only cancelled once the confirmation alarm exists.
            try await manager.schedule(id: confirmID, configuration: alarmConfiguration)
        } catch {
            log("wake check: confirmation alarm could not be scheduled (\(error.localizedDescription)); backup and maximum alarm kept")
            func restore(_ value: Any?, _ key: String) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            restore(previousID, earlyAlarmIDKey)
            restore(previousWeekday, earlyAlarmWeekdayKey)
            restore(previousScheduled, earlyAlarmScheduledKey)
            restore(previousKeeps, earlyKeepsFallbackKey)
            return nil
        }
        defaults.set(true, forKey: earlyAlarmScheduledKey)
        if let previousID, let backupID = UUID(uuidString: previousID), backupID != confirmID {
            try? manager.cancel(id: backupID)
        }
        return confirmID
    }

    // MARK: Confirmation cycle

    private let recheckChainKey = "smartWake.recheck.chain"

    private func loadChain() -> SmartWakeRecheckChain? {
        guard let data = defaults.data(forKey: recheckChainKey) else { return nil }
        return try? JSONDecoder().decode(SmartWakeRecheckChain.self, from: data)
    }

    private func saveChain(_ chain: SmartWakeRecheckChain) {
        if let data = try? JSONEncoder().encode(chain) { defaults.set(data, forKey: recheckChainKey) }
    }

    private func strapState() -> (usable: Bool, why: String) {
        guard let strap = SmartWakeStrapAlarm.current else { return (false, "no strap alarm") }
        guard strap.vibrates else { return (false, "strap vibration off") }   // fork
        if let why = strap.unusableReason() { return (false, why) }
        return (true, "")
    }

    /// Records a scheduled link, arms the strap for it when `strap`, restarts the heart-rate check and logs it.
    private func registerLink(_ chain: inout SmartWakeRecheckChain, id: UUID, at: Date, closedAt: Date,
                              skipsMaximum: Bool, by closer: String, strap: Bool, why: String) {
        chain.links += 1
        if at >= chain.maximumWakeTime { chain.linksFromMaximum += 1 }
        chain.pendingID = id.uuidString
        chain.pendingSkipsMaximum = skipsMaximum
        let baseline = chain.adoptBaseline(SmartWakeStrapAlarm.current?.sleepBaselineResolver?(chain.maximumWakeTime))
        saveChain(chain)
        var strapNote = "strap not armed (\(why.isEmpty ? "too far ahead" : why))"
        if strap {
            strapNote = SmartWakeStrapAlarm.current?.beginConfirmation(at: at, pendingID: id.uuidString) == true
                ? "strap armed" : "strap not armed (wake-up run in progress)"
        }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        log("wake recheck: link \(chain.links) \(id.uuidString.prefix(8)) scheduled for \(clock.string(from: at)) (\(chain.isEarly ? "early wake" : "maximum time"), closed by \(closer)); \(strapNote)")
        SmartWakeStrapAlarm.current?.onWakeCheckStarted?(closedAt, chain.maximumWakeTime, chain.isEarly ? .early : .maximumTime,
                                                         at.timeIntervalSince(closedAt), baseline)
    }

    /// Cycle stub for an early one-shot (backup, or the phone-only early alarm): stopping it on the phone starts the
    /// cycle (links == 0). Only with the switch on.
    private func saveStub(maximumWakeTime: Date, id: UUID, maximumMoved: Bool) {
        guard defaults.bool(forKey: SmartWakeStrapAlarm.confirmWakeKey) else { return }
        var stub = SmartWakeRecheckChain(maximumWakeTime: maximumWakeTime, isEarly: true)
        stub.pendingID = id.uuidString
        stub.pendingSkipsMaximum = true
        stub.maximumMoved = maximumMoved
        saveChain(stub)
    }

    private func endChain(_ reason: SmartWakeRecheck.End) {
        guard var chain = loadChain(), chain.end(reason) else { return }
        saveChain(chain)
        log("wake recheck: ended (\(reason.rawValue)) after \(chain.links) link(s)")
    }

    /// A confirmation or backup alarm of this cycle was closed (Stop on the phone, or a strap double tap). Schedules
    /// the next link or ends the cycle. Only the pending alarm advances it; any other closure is ignored, so a stop
    /// that is reported twice (intent and strap) never schedules two links. Never called from reconcile or a
    /// foreground: `alarmUpdates` can arrive hours late.
    func advanceRecheck(closedID: String, by closer: String, now: Date = Date()) async {
        await serialized { await self.performAdvance(closedID: closedID, by: closer, now: now) }
    }

    private func performAdvance(closedID: String, by closer: String, now: Date) async {
        guard var chain = loadChain(), chain.isOpen else { return }
        let skippedMaximum = chain.pendingSkipsMaximum
        guard chain.close(id: closedID) else {
            log("wake recheck: closure of \(closedID.prefix(8)) ignored (not the pending confirmation)")
            return
        }
        let weekday = Calendar.current.component(.weekday, from: chain.maximumWakeTime)
        // A strap tap deletes the ringing one-shot without running its stop intent; reconcile would then read that as an
        // early dismissal (skip). Do here what the intent does, with this link's own skip flag, before the next link.
        if closer == "strap" { await rearm(weekday: weekday, skipCurrentOccurrence: skippedMaximum) }
        let strap = strapState()
        let step = SmartWakeRecheck.nextLink(
            chain: chain, closedAt: now, switchOn: defaults.bool(forKey: SmartWakeStrapAlarm.confirmWakeKey),
            dayEnabled: defaults.bool(forKey: enabledKey) && loadSchedule()?.isEnabled(onWeekday: weekday) == true,
            strapUsable: strap.usable)
        guard case let .schedule(at, withStrap) = step, manager.authorizationState == .authorized else {
            saveChain(chain)
            if case let .end(reason) = step { endChain(reason) } else { endChain(.scheduleFailed) }
            return
        }
        let skips = chain.isEarly && at < chain.maximumWakeTime
        guard let id = await scheduleConfirmation(at: at, weekday: weekday, skipsMaximum: skips) else {
            saveChain(chain)
            endChain(.scheduleFailed)
            return
        }
        registerLink(&chain, id: id, at: at, closedAt: now, skipsMaximum: skips, by: closer, strap: withStrap,
                     why: strap.usable ? "" : strap.why)
    }

    /// A plain maximum-time ring (no tap, no early wake that already runs a cycle): the first link rings at
    /// maximum + N. Called once per morning from the heart-rate path on the first sample 2 min after the maximum.
    func startRecheckAtMaximum(maximumWakeTime: Date, now: Date = Date()) async {
        await serialized { await self.performStartAtMaximum(maximumWakeTime: maximumWakeTime, now: now) }
    }

    private func performStartAtMaximum(maximumWakeTime: Date, now: Date) async {
        guard defaults.bool(forKey: SmartWakeStrapAlarm.confirmWakeKey),
              defaults.bool(forKey: enabledKey), manager.authorizationState == .authorized else { return }
        if let existing = loadChain(), existing.maximumWakeTime == maximumWakeTime, existing.links > 0 { return }
        let weekday = Calendar.current.component(.weekday, from: maximumWakeTime)
        let strap = strapState()
        let step = SmartWakeRecheck.maximumStart(
            maximumWakeTime: maximumWakeTime, now: now, switchOn: true,
            dayEnabled: loadSchedule()?.isEnabled(onWeekday: weekday) == true, strapUsable: strap.usable)
        guard case let .schedule(at, withStrap) = step else {
            if case let .end(reason) = step { log("wake recheck: not started at the maximum time (\(reason.rawValue))") }
            return
        }
        guard let id = await scheduleConfirmation(at: at, weekday: weekday, skipsMaximum: false) else {
            log("wake recheck: not started at the maximum time (\(SmartWakeRecheck.End.scheduleFailed.rawValue))")
            return
        }
        var chain = SmartWakeRecheckChain(maximumWakeTime: maximumWakeTime, isEarly: false)
        registerLink(&chain, id: id, at: at, closedAt: maximumWakeTime, skipsMaximum: false, by: "maximum", strap: withStrap,
                     why: strap.usable ? "" : strap.why)
    }

    /// Proof of wakefulness after a wake check at the maximum time: withdraws the pending one-shot only. The weekly
    /// fallback was never touched there, so nothing is re-armed or skipped. Keys go first so a late `alarmUpdates`
    /// delivery cannot read the removal as a dismissal.
    func cancelWakeCheckAlarm() async {
        await serialized { await self.performWithdraw(.awake) }
    }

    /// Withdraws the pending confirmation one-shot and ends the cycle with `reason`. Callers are already serialized.
    private func performWithdraw(_ reason: SmartWakeRecheck.End) async {
        let label = reason == .awake ? "awake confirmed" : "withdrawn (\(reason.rawValue))"
        guard let raw = defaults.string(forKey: earlyAlarmIDKey), let id = UUID(uuidString: raw) else {
            log("wake check: \(label), no pending confirmation alarm to cancel")
            return
        }
        defaults.removeObject(forKey: earlyAlarmIDKey)
        defaults.removeObject(forKey: earlyAlarmWeekdayKey)
        defaults.removeObject(forKey: earlyAlarmScheduledKey)
        defaults.removeObject(forKey: earlyKeepsFallbackKey)
        endChain(reason)
        do {
            try manager.cancel(id: id)
            log("wake check: confirmation alarm cancelled (\(label)); weekly alarm untouched")
        } catch {
            log("wake check: cancel failed (\(label)): \(error.localizedDescription)")
        }
    }

    /// "Wake confirmation" or the chain's weekday turned off (`schedule` nil: no active alarm left) while a confirmation
    /// is pending: withdraws the one-shot and the strap vibration armed for it. Needs the open chain's own pending ID in
    /// the early slot, so a stub (backup) or a stale chain is never touched; the keys go before the cancel, so the
    /// removal is not read as a dismissal (which would move the maximum alarm to next week). Does nothing while both are on.
    private func withdrawConfirmationIfOff(schedule: SmartWakeSchedule?) async {
        guard let chain = loadChain() else { return }
        let weekday = Calendar.current.component(.weekday, from: chain.maximumWakeTime)
        guard let reason = SmartWakeRecheck.withdrawal(
            chain: chain, switchOn: defaults.bool(forKey: SmartWakeStrapAlarm.confirmWakeKey),
            dayEnabled: schedule?.isEnabled(onWeekday: weekday) == true),
              defaults.string(forKey: earlyAlarmIDKey) == chain.pendingID else { return }
        SmartWakeStrapAlarm.current?.cancelConfirmation(reason: "wake confirmation off (\(reason.rawValue))")
        SmartWakeLiveWiring.endWakeCheck()
        await performWithdraw(reason)
    }

    /// Stops NOOP's own alarms that are ringing right now (the user double-tapped the strap). A one-shot early
    /// alarm is deleted, which the alarm observer treats as a dismissal and restores the weekday's fallback;
    /// a repeating fallback is rescheduled by the system for its next occurrence. Returns how many were stopped.
    @discardableResult
    func stopAlertingAlarms() async -> Int {
        await serialized { await self.performStopAlerting() }
    }

    private func performStopAlerting() async -> Int {
        guard defaults.bool(forKey: enabledKey) else { return 0 }
        guard let alarms = try? manager.alarms else {
            log("stop from strap: the alarm list could not be read")
            return 0
        }
        var managed = Set(allFallbackIDs)
        if let raw = defaults.string(forKey: earlyAlarmIDKey), let earlyID = UUID(uuidString: raw) {
            managed.insert(earlyID)
        }
        var stopped = 0
        for alarm in alarms where managed.contains(alarm.id) {
            guard case .alerting = alarm.state else { continue }
            do {
                try manager.stop(id: alarm.id)
                stopped += 1
                log("alarm \(alarm.id.uuidString.prefix(8)) stopped from the strap")
            } catch {
                log("stopping alarm \(alarm.id.uuidString.prefix(8)) from the strap failed: \(error.localizedDescription)")
            }
        }
        if stopped == 0 {
            let seen = alarms.filter { managed.contains($0.id) }.map { "\($0.id.uuidString.prefix(8))=\($0.state)" }
            log("stop from strap: no NOOP alarm was ringing (managed: \(seen.isEmpty ? "none" : seen.joined(separator: ", ")))")
        }
        return stopped
    }

    /// The strap's double tap confirmed an early wake that the strap itself vibrated for. Moves the weekday's
    /// maximum-time alarm to next week and cancels the iPhone backup, in that order: the next occurrence is
    /// scheduled BEFORE today's is removed, and the backup is only cancelled once that succeeded, so a failure
    /// anywhere leaves alarms armed (at worst a spare one), never zero. Runs in-process from the BLE callback,
    /// so it does not depend on `alarmUpdates`, which iOS may deliver late while the app is suspended.
    func confirmEarlyWakeFromStrap(maximumWakeTime: Date) async {
        await serialized { await self.performConfirmFromStrap(maximumWakeTime: maximumWakeTime) }
    }

    private func performConfirmFromStrap(maximumWakeTime: Date) async {
        guard defaults.bool(forKey: enabledKey) else { return }
        let weekday = Calendar.current.component(.weekday, from: maximumWakeTime)
        let backupID = defaults.string(forKey: earlyAlarmIDKey).flatMap(UUID.init(uuidString:))
        guard await rearm(weekday: weekday, skipCurrentOccurrence: true) else {
            log("strap confirmed the wake-up but weekday \(weekday) could not be re-armed; alarms left as they are")
            return
        }
        if let backupID { try? manager.cancel(id: backupID) }
        endChain(.awake)
        log("strap confirmed the wake-up: backup cancelled, weekday \(weekday) maximum-time alarm moved to next week")
    }

    /// Entry point for the stop intent. Runs on the same serial queue as enable / sync / reconcile
    /// so a dismissal can never overlap one of them.
    fileprivate static func rearmFallback(for weekday: Int, skipCurrentOccurrence: Bool) async {
        guard #available(iOS 26.0, *) else { return }
        await shared.serialized {
            await SmartWakeAlarmScheduler.performRearmFallback(
                for: weekday,
                skipCurrentOccurrence: skipCurrentOccurrence
            )
        }
    }

    fileprivate static func advanceRecheckFromIntent(closedID: String) async {
        guard #available(iOS 26.0, *) else { return }
        await shared.advanceRecheck(closedID: closedID, by: "phone")
    }

    /// The unserialized body, for callers that already run inside the queue (reconcile).
    fileprivate static func performRearmFallback(for weekday: Int, skipCurrentOccurrence: Bool) async {
        guard #available(iOS 26.0, *) else { return }
        await shared.rearm(weekday: weekday, skipCurrentOccurrence: skipCurrentOccurrence)
    }

    @discardableResult
    private func rearm(weekday: Int, skipCurrentOccurrence: Bool) async -> Bool {
        guard (1...7).contains(weekday),
              defaults.bool(forKey: enabledKey),
              let schedule = loadSchedule(),
              schedule.isEnabled(onWeekday: weekday),
              let localeWeekday = Self.localeWeekday(for: weekday)
        else { return false }

        let minutes = schedule.wakeMinutes(onWeekday: weekday)
        do {
            let configuration: AlarmManager.AlarmConfiguration<SmartWakeAlarmMetadata>
            if skipCurrentOccurrence {
                let calendar = Calendar.current
                let today = calendar.startOfDay(for: Date())
                let todayWeekday = calendar.component(.weekday, from: today)
                let daysUntilWeekday = (weekday - todayWeekday + 7) % 7
                let nextOccurrenceOffset = daysUntilWeekday == 0 ? 7 : daysUntilWeekday
                guard let nextWeekday = calendar.date(byAdding: .day, value: nextOccurrenceOffset, to: today),
                      let nextOccurrence = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: nextWeekday)
                else { return false }
                configuration = Self.alarmConfiguration(
                    schedule: .fixed(nextOccurrence),
                    title: SmartWakeAlarmTitle.wake(hour: minutes / 60, minute: minutes % 60, label: schedule.label(onWeekday: weekday),
                                                    earlyWake: schedule.windowDuration(onWeekday: weekday) > 0),
                    stopIntent: SmartWakeRearmIntent(weekday: weekday, skipCurrentOccurrence: false)
                )
            } else {
                let relative = Alarm.Schedule.Relative(
                    time: Alarm.Schedule.Relative.Time(hour: minutes / 60, minute: minutes % 60),
                    repeats: .weekly([localeWeekday])
                )
                configuration = Self.alarmConfiguration(
                    schedule: .relative(relative),
                    title: SmartWakeAlarmTitle.wake(hour: minutes / 60, minute: minutes % 60, label: schedule.label(onWeekday: weekday),
                                                    earlyWake: schedule.windowDuration(onWeekday: weekday) > 0),
                    stopIntent: nil
                )
            }
            try await installFallback(weekday: weekday, configuration: configuration)
            defaults.removeObject(forKey: earlyAlarmIDKey)
            defaults.removeObject(forKey: earlyAlarmWeekdayKey)
            defaults.removeObject(forKey: earlyAlarmScheduledKey)
            defaults.removeObject(forKey: earlyKeepsFallbackKey)
            return true
        } catch {
            // The next foreground reconciliation can restore the fallback.
            return false
        }
    }

    /// Installs `configuration` as this weekday's fallback without ever passing through zero alarms:
    /// schedule it in the idle slot, record that slot as live, and only then remove the old alarm.
    /// If the removal fails the new alarm stays (a double alarm beats none); the next reconciliation
    /// finds both slots occupied and retries the removal.
    private func installFallback(
        weekday: Int,
        configuration: AlarmManager.AlarmConfiguration<SmartWakeAlarmMetadata>
    ) async throws {
        let live = activeSlot(for: weekday)
        guard let newID = Self.fallbackID(weekday: weekday, slot: 1 - live),
              let oldID = Self.fallbackID(weekday: weekday, slot: live)
        else { return }

        // The idle slot is not the live fallback; clear a leftover so schedule(id:) cannot collide with it.
        try? manager.cancel(id: newID)
        do {
            try await manager.schedule(id: newID, configuration: configuration)
        } catch {
            log("weekday \(weekday): scheduling slot \(1 - live == 0 ? "A" : "B") failed, slot \(live == 0 ? "A" : "B") kept: \(error.localizedDescription)")
            throw error
        }
        setActiveSlot(1 - live, for: weekday)
        log("weekday \(weekday): slot \(1 - live == 0 ? "A" : "B") is now live")

        // Always try, even when the list does not show the old alarm: a list that omits a live alarm
        // would otherwise leave both slots ringing. The new alarm is already armed and recorded, so
        // this can never take the day to zero. A failure for an alarm that really is absent is expected.
        do {
            try manager.cancel(id: oldID)
        } catch {
            guard presentAlarmIDs().contains(oldID) else { return }
            log("weekday \(weekday): superseded alarm could not be removed, both kept: \(error.localizedDescription)")
            defaults.set("Could not remove a superseded Smart Wake alarm (will retry): \(error.localizedDescription)", forKey: lastErrorKey)
        }
    }

    /// Schedules every selected weekday through `installFallback` and removes deselected days.
    /// A failure on one day keeps that day's existing alarm and does not stop the others; the first
    /// failure is thrown after the pass. The saved schedule advances only when every day succeeded,
    /// so a later sync retries.
    private func replaceFallbacks(with schedule: SmartWakeSchedule, plan: SmartWakeSyncPlan? = nil) async throws {
        let selectedDays = schedule.weekdays.isEmpty ? Set(1...7) : schedule.weekdays
        // fork: with a plan only the weekdays whose alarm changed are installed and only the dropped ones removed; without
        // one (the first enable) every selected weekday is installed and every other one cleared, as before.
        let installDays = plan.map { $0.installDays.intersection(selectedDays) } ?? selectedDays
        let removeDays = plan?.removeDays ?? Set(1...7).subtracting(selectedDays)
        var firstFailure: SmartWakeSchedulingError?
        for weekday in installDays.sorted() {
            guard let localeWeekday = Self.localeWeekday(for: weekday) else { continue }

            let minutes = schedule.wakeMinutes(onWeekday: weekday)
            let relative = Alarm.Schedule.Relative(
                time: Alarm.Schedule.Relative.Time(hour: minutes / 60, minute: minutes % 60),
                repeats: .weekly([localeWeekday])
            )
            let configuration = Self.alarmConfiguration(
                schedule: .relative(relative),
                title: SmartWakeAlarmTitle.wake(hour: minutes / 60, minute: minutes % 60, label: schedule.label(onWeekday: weekday),
                                                earlyWake: schedule.windowDuration(onWeekday: weekday) > 0),
                stopIntent: nil
            )
            do {
                try await installFallback(weekday: weekday, configuration: configuration)
            } catch {
                if firstFailure == nil {
                    firstFailure = SmartWakeSchedulingError.weekday(
                        weekday: weekday,
                        time: String(format: "%02d:%02d", minutes / 60, minutes % 60),
                        reason: error.localizedDescription
                    )
                }
            }
        }

        for weekday in removeDays.sorted() {
            for id in fallbackIDs(for: weekday) { try? manager.cancel(id: id) }
            // A one-shot (backup or wake confirmation) waiting for a day that was just switched off must not ring.
            if defaults.object(forKey: earlyAlarmWeekdayKey) as? Int == weekday,
               let raw = defaults.string(forKey: earlyAlarmIDKey), let id = UUID(uuidString: raw) {
                defaults.removeObject(forKey: earlyAlarmIDKey)
                defaults.removeObject(forKey: earlyAlarmWeekdayKey)
                defaults.removeObject(forKey: earlyAlarmScheduledKey)
                defaults.removeObject(forKey: earlyKeepsFallbackKey)
                try? manager.cancel(id: id)
                log("weekday \(weekday) removed: pending one-shot alarm cancelled")
            }
        }

        if let firstFailure { throw firstFailure }

        saveSchedule(schedule)
        // Recorded only after a fully successful pass, so a failed one is retried at the next foreground.
        defaults.set(Self.currentOSVersion, forKey: lastOSVersionKey)
    }

    /// Removes every alarm this component owns. Only for an explicit disable or a revoked permission.
    private func cancelAllManagedAlarms() async {
        for id in allFallbackIDs {
            try? manager.cancel(id: id)
        }
        defaults.removeObject(forKey: fallbackSlotsKey)
        if let raw = defaults.string(forKey: earlyAlarmIDKey),
           let id = UUID(uuidString: raw) {
            try? manager.cancel(id: id)
        }
        defaults.removeObject(forKey: earlyAlarmIDKey)
        defaults.removeObject(forKey: earlyAlarmWeekdayKey)
        defaults.removeObject(forKey: earlyAlarmScheduledKey)
        defaults.removeObject(forKey: earlyKeepsFallbackKey)
    }

    /// Writes the saved schedule only when its bytes differ (`SmartWakeSchedule` encodes deterministically).
    private func saveSchedule(_ schedule: SmartWakeSchedule) {
        if let data = try? JSONEncoder().encode(schedule) { defaults.setIfChanged(data, forKey: scheduleKey) }
    }

    private func loadSchedule() -> SmartWakeSchedule? {
        guard let data = defaults.data(forKey: scheduleKey) else { return nil }
        return try? JSONDecoder().decode(SmartWakeSchedule.self, from: data)
    }

    private static func alarmConfiguration(
        schedule: Alarm.Schedule,
        title: LocalizedStringResource,
        stopIntent: (any LiveActivityIntent)?
    ) -> AlarmManager.AlarmConfiguration<SmartWakeAlarmMetadata> {
        let stopButton = AlarmButton(
            text: "Stop",
            textColor: .white,
            systemImageName: "stop.circle.fill"
        )
        let alert = AlarmPresentation.Alert(title: title, stopButton: stopButton)
        let attributes = AlarmAttributes<SmartWakeAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: SmartWakeAlarmMetadata(),
            tintColor: .orange
        )
        return AlarmManager.AlarmConfiguration.alarm(
            schedule: schedule,
            attributes: attributes,
            stopIntent: stopIntent,
            secondaryIntent: nil,
            sound: .default
        )
    }

    private static func localeWeekday(for weekday: Int) -> Locale.Weekday? {
        switch weekday {
        case 1: .sunday
        case 2: .monday
        case 3: .tuesday
        case 4: .wednesday
        case 5: .thursday
        case 6: .friday
        case 7: .saturday
        default: nil
        }
    }
}

private enum SmartWakeSchedulingError: LocalizedError {
    case weekday(weekday: Int, time: String, reason: String)

    var errorDescription: String? {
        switch self {
        case let .weekday(weekday, time, reason):
            return "Could not schedule the maximum-time fallback for weekday \(weekday) at \(time): \(reason)"
        }
    }
}

/// Runs when the user dismisses an early Smart Wake alert, restoring the recurring
/// maximum-time fallback for that weekday.
@available(iOS 26.0, *)
public struct SmartWakeRearmIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = LocalizedStringResource("Restore Smart Wake fallback", table: "Fork")
    public static var isDiscoverable: Bool = false

    @Parameter(title: LocalizedStringResource("Weekday", table: "Fork"))
    public var weekday: Int

    @Parameter(title: LocalizedStringResource("Skip current occurrence", table: "Fork"))
    public var skipCurrentOccurrence: Bool

    /// The one-shot this intent belongs to; empty on alarms scheduled before the confirmation cycle existed.
    @Parameter(title: LocalizedStringResource("Alarm", table: "Fork"), default: "")
    public var alarmID: String

    public init(weekday: Int, skipCurrentOccurrence: Bool = true, alarmID: String = "") {
        self.weekday = weekday
        self.skipCurrentOccurrence = skipCurrentOccurrence
        self.alarmID = alarmID
    }

    public init() {
        self.weekday = 1
        self.skipCurrentOccurrence = false
        self.alarmID = ""
    }

    public func perform() async throws -> some IntentResult {
        await SmartWakeAlarmScheduler.rearmFallback(for: weekday, skipCurrentOccurrence: skipCurrentOccurrence)
        // Stop on the phone closes one alarm of the confirmation cycle: the next link starts here, in-process.
        if !alarmID.isEmpty { await SmartWakeAlarmScheduler.advanceRecheckFromIntent(closedID: alarmID) }
        return .result()
    }
}

/// Diagnostics only (`SmartWakeTestAlarm`): schedules a one-shot alarm with the exact configuration Smart Wake
/// alarms use, so the test shows the real Live Activity. Reads and writes none of the scheduler's state.
@available(iOS 26.0, *)
extension SmartWakeAlarmScheduler {
    static func scheduleTestAlarm(id: UUID, fireDate: Date, stopIntent: any LiveActivityIntent) async throws {
        let configuration = alarmConfiguration(schedule: .fixed(fireDate), title: SmartWakeAlarmTitle.wake(at: fireDate),
                                               stopIntent: stopIntent)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
}
#endif
