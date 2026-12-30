# iOS Smart Wake

## Status

The iOS Smart Wake path is implemented on `fork-main` as an opt-in feature:

- It consumes only readable WHOOP 5.0 standard Heart Rate Measurement notifications (GATT 0x2A37): heart rate at about 1 Hz and, when present, the RR intervals of the same packet.
- Two pure rules run in the window and the first to fire wins:
  - a **light-sleep estimate** (a causal variant of the V2 sleep stager, see below);
  - a **sustained heart-rate rise** (the older rule, which indicates the user is already awake).
- AlarmKit schedules the independent maximum-time phone alarm. It is recurring, with one system alarm per selected weekday.
- When either rule fires and the strap is connected, the strap vibrates through its **firmware alarm** (silent on the phone), and the iPhone's AlarmKit alarm is only a **backup** that rings 5 minutes later. The weekday's maximum-time alarm stays armed throughout. A strap double tap cancels the backup and moves the maximum-time alarm to next week; without one, both alarms ring. With no usable strap connection the iPhone alarm rings straight away (one-shot, replacing the weekday's fallback only after the one-shot is accepted, as before). See "Strap wake-up".
- If HR samples are missing, stale, insufficient, or interrupted by iOS suspension, the maximum-time AlarmKit alarm remains scheduled.

AlarmKit requires iOS 26 or later and the user's explicit alarm authorization. The app declares `NSAlarmKitUsageDescription`; if authorization is denied or unavailable, Smart Wake cannot be enabled; the alarm list and the strap alarm keep working, with a notice and a way to Settings. AlarmKit alerts can break through Silent mode and Focus when authorized, as documented by Apple.

## Alarm list and the schedule

On iOS 26 or later the Alarms screen is a list of alarms, with Smart Wake on or off. As in the Clock app, each alarm has a switch, a latest wake time, repeat days, an optional label (up to 32 characters), an early window (15, 20, 30, 45 or 60 minutes) and its own "Insistent strap alarm" switch. **At most one active alarm per weekday**: switching on or saving an alarm that shares a day with another active one is refused with a message that names the other alarm and its days, and offers "Switch off X and turn this on". Nothing is ever switched off silently.

The list is the source of the schedule (`SmartWakeScheduleOwner.listActive`):

- `SmartWakeAlarmBook` (`Strand/Data/SmartWakeAlarmBook.swift`) holds the list (`smartWake.alarms.v1`, JSON, versioned; an unreadable blob is kept in `smartWake.alarms.v1.corrupt` and the list is rebuilt from the upstream settings). `effectiveDays()` maps each weekday to the alarm that rings on it.
- `SmartWakeSchedule.compiled(days:earlyWake:)` turns that map into the schedule the detector, AlarmKit, the widget and the Night card already read: the most frequent time and window are the schedule-wide ones, the other days carry overrides, labels and insistence are per weekday. No active alarm means no schedule: nothing is armed and the detector stays idle.
- **First launch with the list:** the current configuration (`BehaviorStore.smartAlarmMinutes`, `smartAlarmWeekdays`, `WindDownNudge.perDayWakeOverrides`, the early window, the old insistent switch) becomes the first alarm, switched off if Smart Wake and the strap switch were both off. It compiles to the same schedule as before, so the sync plan is "nothing" and AlarmKit is not called. The upstream values are saved once in `smartWake.alarms.preMigrationUpstream`.
- **Upstream mirror** (`SmartWakeUpstreamMirror`): the upstream alarm settings are kept equal to what the list resolves to (and only written when they differ), so `applySmartAlarm()`, the strap's firmware alarm, the backup notification, the "next buzz" line and the evening reminder see the next occurrence among all active alarms. `SmartWakeArmHold` makes one list change arm the strap once, on the complete settings, however many `onChange` echoes the writes cause. Overrides of days that are not active are kept (the evening reminder reads them).
- **The Smart Wake switch only adds the early wake.** Off, every window compiles to zero (the stored value is kept): the detector never wakes early and still reports the maximum time, so the insistent repeat and the wake confirmation keep working. Toggling it changes metadata only; AlarmKit is not called, and titles already installed change at their next install.
- **One-time import** (`smartWake.listAlwaysOn.v1`): someone who had Smart Wake off keeps the single alarm they saw. A stored list that disagrees with it is kept switched off, and the single alarm is added (past the five-alarm limit if needed). With Smart Wake on the list is left alone.
- iOS below 26 and macOS are unchanged: the classic single alarm.
- The strap switch ("Vibrate the strap too") stays separate. The firmware alarm is disarmed when no alarm is active; with Smart Wake and the strap switch both off, the strap is not used at all.

**Limits of the strap alarm.** The firmware holds one instant. The next one is armed on the strap's alarm event, on reconnection, when the app opens and by a 00:01 timer (live process only). With the app force-quit or the strap disconnected only the instant already armed remains, and an edit made while disconnected leaves the old time on the strap until it reconnects. The weekly AlarmKit alarms ring regardless. The insistent repeat and the confirmation start from the live heart-rate stream, so they need a connected strap (5/MG: with Protocol probes).

AlarmKit keeps a separate weekly fallback for each weekday so an early wake can replace only the current weekday's fallback. The alarm ids (slot A/B per weekday) are unchanged. `SmartWakeSyncPlan` compares what each weekday actually asks of AlarmKit (time and label): a change of window or insistence only updates the saved schedule ("metadata updated, no alarm change"); a changed alarm reinstalls only its weekdays, through the idle slot as before. Several changes in a row (the time picker, a switch, a foreground) are merged into one sync after 1.5 s of quiet, or when the app goes to the background; the alarms already installed stay armed meanwhile.

The detector uses the window of the weekday that rings (also across midnight), and sample retention uses the longest window of the active days. The strap's insistent repeat is decided per morning by the alarm that rings (with no list, by the old global switch). When the user dismisses the early alert, its `LiveActivityIntent` skips the current day's maximum-time occurrence and schedules the same weekday for the following week; after that one-shot fires, its stop intent restores the normal weekly recurrence.

## Data path

`BLEManager.parseStandardHR` decodes the standard HR measurement and checks `LiveHeartRateReadability`. RR intervals go to `LiveState.rr` / `rrSeq`, then only readable WHOOP 5.0 samples are forwarded with their receive timestamp through `LiveState.onSmartWakeHeartRateSample`. The iOS root feeds them, and the RR of the packet when `rrSeq` changed, to `SmartWakeLiveController` (`SmartWakeLiveWiring`).

The callback is not `@Published`, so it does not cause SwiftUI updates for every HR sample. Do not use `AppModel.bpm` as detector input: it is a smoothed display value and is only republished when its median changes.

Gravity (motion) is **not** available live on a WHOOP 5.0: it arrives only with the history download, every 15 minutes or more. The live IMU stream is deliberately stopped by `BLEManager.stopUnexpectedRealtimeImu`. The live rules therefore use heart rate and RR only.

The controller retains a bounded local baseline in UserDefaults, periodically persisted, so a process relaunch does not automatically discard the entire pre-window baseline. It retains samples across midnight for schedules whose detection window crosses the day boundary. The baseline is filtered to the configured lookback before it is passed to the engine. If there are fewer than 20 valid baseline samples, the rise rule is disabled for that cycle. The persisted baseline holds heart rate only, so the RR of the reference epochs is not retained across a relaunch.

## Light-sleep rule

`SmartWakeLightSleepDetector` (`StrandiOSShared/SmartWakeEngine.swift`) is a causal variant of `SleepStagerV2` for the live window. V2 itself cannot run on a night in progress: its z-scores and percentiles span the whole night, its features look up to 390 s ahead, and it decodes with two Viterbi passes.

What it keeps from V2 (same constants): 30 s epochs, heart-rate mean, heart-rate spread over trailing 5 and 11 minute windows, respiration regularity from the RR (RSA peakedness), the log-priors, the sleep-cycle prior and the transition matrix. What it changes: the windows are trailing, normalisation is against the epochs seen so far, the position in the night is estimated from the time left to the maximum wake time, and decoding is a forward filter instead of Viterbi.

Without motion, V2's "still wrist" case applies to every epoch, so a raised heart rate alone never votes "awake": the live rule separates deep, REM and light, not wake.

Rule: at least 60 reference epochs before the window, then `P(light) >= 0.60` for 4 consecutive valid epochs (2 minutes; an epoch needs at least 20 samples and no hole above 10 s; a missing or unusable epoch restarts the count), **and** the run must be an entry into light sleep: at least one of the 10 window epochs before the run began must have been REM or deep (`transitionLookbackEpochs`). Epochs before the window do not count, with one exception: a run that opens the window also counts when at least 2 of the contiguous epochs right before it (inside the same 10-epoch lookback, no hole in the stream) were REM or deep. Otherwise the rule cannot fire until the window itself has shown a non-light epoch. The diagnostics summary lists the window epochs as letters (`D` deep, `R` REM, `L` light, `A` awake, `.` unusable).

**Why the transition condition.** Without movement, light is close to the model's prior and `P(light)` was already at or above 0.60 on the first window epoch in 15 of 27 replayed windows, so the earlier rule (`0.60` for 3 epochs, no transition) woke 58% of the time within 3 minutes of the window opening, whatever the sleep stage. Raising the threshold or the duration alone did not fix that (33-52% of wakes in the first 3 minutes across window lengths, with many windows no longer firing); an observation period at the start of the window moved the wakes to just after it instead of spreading them.

**What the replay shows, and its limits.** Nine recorded nights, 27 windows per configuration (the configurations re-use the same nights, so they are not independent), with the stage computed afterwards by V2 as the reference. It is not polysomnography. The rule was chosen on 30-minute windows ending 0 / 60 / 120 minutes after the session end and checked on other offsets and on 20 and 45 minute windows:

| | 30 min, tuning | 30 min, other offsets | 20 min | 45 min |
|---|---|---|---|---|
| Windows that fire early | 19/27 | 18/27 | 16/27 | 22/27 |
| Wakes in the first 3 min (earlier rule) | 5% (58%) | 0% (41%) | 6% (48%) | 5% (52%) |
| V2 light at the wake (light share of the window) | 42% (39%) | 72% (46%) | 56% (38%) | 59% (42%) |
| V2 deep at the wake (earlier rule) | 0% (4%) | 0% (9%) | 0% (9%) | 5% (4%) |

- In the windows where the rule does not fire, the maximum-time alarm is the guarantee, as before.
- The light share at the wake is above the window's own light share in every configuration but it did not reach the 60% target in the tuning set (42%) nor on 20 and 45 minute windows (56-59%). With only heart rate and RR, `P(light)` separates light from REM (mean 0.52 against 0.30) but **not** light from deep (0.52 against 0.51; AUC 0.70-0.74 for light against REM and deep). A higher light share would need movement, which is not available live on a WHOOP 5.0.
- "Wake" at the wake in the replay comes mostly from the few windows where the heart-rate-rise rule fired, i.e. the user was already awake.
- A single wake moves a percentage by 4-7 points. Read the table as a direction, not as a precision.

The rule has **not** been tested on a strap or in a real night.

Diagnostics: at the end of each window the Smart Wake window summary also carries why the rule did or did not wake early (reference epochs, window epochs, unusable epochs, the highest P(light), the stage counts, and the wake time or the reason for none).

## Strap wake-up (firmware alarm)

**The app never sends haptic commands for the wake-up.** On 2026-11-17 an early wake sent three stacked `runHapticsPattern` commands (8 loops each, 5 s apart) to a WHOOP 5.0 and the strap vibrated continuously for over 15 minutes, with Bluetooth off, until it was restarted from Devices. The double tap reached the app but did not stop the strap: `STOP_HAPTICS` is not on the 5.0/MG allowlist and a pattern the app started is not cancelled by the gesture. It happened at every early wake, with the insistent option off too.

The vibration is now the WHOOP firmware alarm, whose chain was captured on a 5/MG (#864): `STRAP_DRIVEN_ALARM_EXECUTED` (57), then `HAPTICS_FIRED` (60), dismissed by `DOUBLE_TAP`. `SmartWakeStrapAlarm` calls the existing `BLEManager.armStrapAlarm(at:)` (unchanged) for **now + 30 s**:

- 30 s covers the write and ack, the strap-clock skew set at connect, and a late 1 Hz tick; the "Test strap alarm" button checks it on the real strap.
- On a 5/MG the arm needs Protocol probes (Test Centre), exactly as the normal firmware alarm does. If the strap is not connected and bonded, or probes are off, the firmware alarm is "not usable" and the iPhone alarm rings straight away.
- The firmware alarm is one absolute instant that `AppModel.applySmartAlarm()` re-arms on every foreground, reconnect and settings change. While a wake-up run is live, `SmartWakeFirmwareWake` stores the instant and `applySmartAlarm()` re-sends it instead of the normal time (one line in `AppModel`). The override is dropped when the run ends and 120 s after its instant at the latest, so a stale value can never block the normal alarm.
- Event 57 during a run is consumed by the run: no "smart alarm" notification sound and no re-arm of tomorrow's alarm until the run ends. Event 60 is not routed to any callback (it would need a BLE change) and stays visible in the strap log. If event 57 is not seen within 90 s of the armed instant, the run logs "not observed" and carries on as if the alarm had fired.

## Strap wake-up lifecycle

`InsistentWakeAlarm` (pure) states: **armed** (waiting for 57) → **fired** (vibrating, waiting for a double tap) → stopped by **double tap**, **repeat limit** or **expired**.

- Default: one vibration. If nobody double-taps within 5 minutes of it, the run expires.
- "Insistent strap alarm" (card switch, off by default): a fired alarm with no double tap within 5 minutes is armed again for now + 30 s, up to 6 repeats (7 vibrations, about 35 minutes), then the run ends. It also starts at the maximum time when no early wake happened (the firmware alarm is already armed for that instant, so nothing is sent).
- A double tap ends the run at once: the override is cleared, anything NOOP's AlarmKit has ringing is stopped, and the normal firmware alarm is armed again through `applySmartAlarm()` (with `SmartWakeFirmwareSkip` for an early wake, below). A double tap with no run in progress goes to the user's own double-tap action.

Every step is written to Smart Wake diagnostics: armed for HH:mm:ss (first or repeat n), strap alarm fired (event 57), event 57 not observed, double tap, repeat limit, expired, test started and test ended.

## iPhone alarm order after an early wake

1. Strap connected and usable: the strap vibrates alone, silently. The AlarmKit one-shot is scheduled for **early wake + 5 minutes** (`SmartWakeBackupPlan`); no backup is scheduled when that would not be before the maximum time, because the maximum-time alarm covers it.
2. The weekday's maximum-time alarm is **not** removed when the backup is scheduled, and the reconcile step is told not to cancel it while the backup exists (iOS can deliver `alarmUpdates` late with the app suspended, so a stale list must never remove it).
3. A strap double tap runs `confirmEarlyWakeFromStrap` in-process (the BLE callback keeps the app alive; it does not wait for `alarmUpdates`): the next week's maximum-time alarm is scheduled **before** today's is removed, and the backup is cancelled only after that succeeded. If scheduling fails, everything stays armed: at worst a spare alarm, never zero.
4. No double tap: the backup rings at +5 minutes and the maximum-time alarm remains. Stopping the backup from the iPhone is handled by the existing dismissal path (it skips today's maximum time).
5. Strap not connected at the early wake: the iPhone one-shot rings after 8 s and replaces the weekday's fallback, as before.

## Testing the strap alarm

Smart Wake card, Diagnostics, **Test strap alarm in 1 minute**: arms the firmware alarm for now + 60 s without touching the iPhone alarms. Check on the strap that it vibrates and that a double tap stops it. The normal alarm is restored when the test ends (double tap, or 5 minutes after the instant), and the log shows armed, event 57, double tap and "normal alarm restored". Do this in daylight before trusting a real night.

## Wake confirmation

Off by default (`smartWake.confirmWake.enabled`, the "Wake confirmation" switch on the Smart Wake card). With it off, a strap double tap behaves exactly as described above.

With it on, the double tap no longer moves the maximum-time alarm at once. A morning where the user falls back asleep (early wake 06:55, double tap 06:56, asleep again until after the maximum time) would otherwise end with no alarm at all.

1. The double tap stops what rings and calls `beginWakeCheck`: a one-shot AlarmKit alarm is scheduled for **tap + 7 minutes** in the early slot (`keepsFallback`, stop intent `SmartWakeRearmIntent(skip: true)`), and only then is the backup cancelled. The keys are written before the async call. The maximum-time alarm is **not** moved.
2. When `tap + 7 min` falls within 2 minutes of the maximum time, the maximum alarm rings in between and the confirmation follows it, at maximum + 7 min.
3. The pure rule `SmartWakeWakeCheck` watches the live heart rate until the deadline. It ignores the first 30 s after the tap and confirms "awake" only when, in a rolling 120 s window, at least 80% of the samples (at least 100) are at least 12 bpm above the pre-window sleep baseline, with no gap over 30 s. A gap restarts the series. Missing data, no baseline, a removed band or a killed app never confirm anything: the alarm rings. The baseline is pinned in the cycle (`SmartWakeRecheckChain.sleepBaselineBPM`): the first known value is kept and reused by every later link, because the live controller drops that morning's pre-window samples once its day rolls over (relaunch, or a schedule refresh after the maximum has passed), which made "baseline unavailable" appear on a later link.
4. On proof of wakefulness `confirmEarlyWakeFromStrap` runs unchanged: the next week's alarm is scheduled first, then the confirmation alarm is cancelled. No alarm rings that morning.
5. Otherwise the confirmation alarm rings, on the phone **and** on the strap (see "Confirmation cycle"). Stopping it (Stop on the phone, or a double tap on the strap) restarts the check for the next link.

### At the maximum time

The same confirmation also follows a double tap that ends an **insistent** run at the maximum time (`SmartWakeWakeCheck.plan(runKind: .maximumTime, …)`). A maximum-time run without the insistent option starts no run, so its double tap is not consumed and no confirmation follows; the in-app description says "early or insistent wake-up". Differences from the early case:

- No `tap + 7 min` guard: the maximum has already passed, so the only limits are the switch and the day being enabled (`plan` returns `.skip(.switchOff)` / `.skip(.dayOff)`). The early case keeps its guard unchanged, including for an insistent early run tapped after the maximum.
- The weekly fallback was never moved, so the stop intent is `SmartWakeRearmIntent(skip: false)` and proof of wakefulness only withdraws the one-shot (`cancelWakeCheckAlarm`); `confirmEarlyWakeFromStrap` is not called.
- A test run never schedules a confirmation. Switching a weekday off while a one-shot waits for it withdraws the one-shot first (see "Withdrawal" under "Confirmation cycle").
- Known limits:
  - If the one-shot disappears without its stop intent running, `reconcileEarlyAlarm` takes it for a dismissed early alarm and re-arms with `skip: true`, so next week's occurrence becomes a fixed one-shot until it is stopped. That occurrence is lost only if the stop intent and every reconcile miss for about 6 days (the first reconcile then runs on the same weekday, before the alarm time).
  - Switching "Wake confirmation" off (or the day, or the last alarm) during the 7 minutes withdraws the pending one-shot and the strap vibration armed for it (see "Confirmation cycle", End). If the app was relaunched meanwhile, the strap's in-memory run is gone and its one vibration at the link's instant may still happen.
  - If removing the superseded slot fails after a re-arm, two alarms sit at the same time until the next reconcile removes the spare (`cancelIdle`).
- No Kotlin twin: this is the iOS-only Smart Wake strap path.

### Confirmation cycle

Only with "Wake confirmation" on; with it off none of this runs. One morning's cycle is a chain of confirmation alarms, **one pending at a time** (early slot, a new ID per link), persisted in `smartWake.recheck.chain` (`SmartWakeRecheckChain`) so a relaunch cannot reset the caps. The pure rules are `SmartWakeRecheck.nextLink` / `maximumStart`.

- **Start.** Early wake: the strap double tap (link 1 at tap + 7 min), or Stop on the phone backup (the backup is a stub of the chain). The maximum-time ring (plain, or after an early wake that left no link): the first heart-rate sample 2 min past the maximum schedules link 1 at **maximum + 7 min** (the maximum alarm's own closing is not observable: the weekly alarm has no stop intent; the 2 min keep the strap's own maximum vibration from being overwritten). A cycle that already has a link for that maximum is never restarted.
- **Restart.** Closing a link starts the next one at closure + 7 min, with a fresh heart-rate check (same rule as above): Stop on the phone runs `SmartWakeRearmIntent`, which then calls `advanceRecheck(closedID:)`; a strap double tap during a confirmation does the same. Only the pending alarm's ID advances the chain, so a closure seen twice (intent and strap) schedules one link. Reconcile and foreground never advance it (`alarmUpdates` can arrive hours late).
- **Strap too.** Each link arms the firmware alarm for the same instant through the existing `armStrapAlarm` path (`SmartWakeStrapAlarm.beginConfirmation`, single vibration; no new command). Not connected, 5/MG without probes, or an instant more than 14 min ahead: phone only, and the log says why. A double tap before the confirmation instant is not consumed (it goes to the user's own action).
- **Withdrawal.** While a link is pending, "Wake confirmation" going off, its weekday going off, or Smart Wake losing its last alarm ends the cycle (`switchOff` / `dayOff`) and cancels that link's one-shot and strap vibration (`SmartWakeRecheck.withdrawal`, applied by `sync` from the NEW schedule, and by `disable`). The early-slot keys are cleared before the cancel so the removal is not read as a dismissal and the maximum alarm is not moved to next week. A stub (the early-wake backup, `links == 0`) and a closed cycle are never touched. The maximum alarm is left as it was: if the early wake had not moved it, it still rings at its time.
- **End.** Proof of wakefulness (the strap confirmation is withdrawn and the normal alarm armed again), switch off, weekday off, or the caps: at most **3 links at or after the maximum** and none later than **maximum + 60 min**. Before the maximum there is no count cap (the window bounds it), so a cycle never ends before the maximum without proof. A link that would ring within 2 min of the still-armed maximum alarm moves to maximum + 7 min.
- **Diagnostics.** `wake recheck: link <n> <id> scheduled for HH:mm:ss (<early wake|maximum time>, closed by <strap|phone|maximum>); strap armed | strap not armed (<why>)`, `wake recheck: ended (<reason>) after <n> link(s)`, `wake recheck: closure of <id> ignored …`, `wake recheck: not started at the maximum time (<reason>)`, `wake check: confirmation alarm cancelled (withdrawn (<switchOff|dayOff>)); weekly alarm untouched` and, when the strap run is live, `strap wake-up ended: wake confirmation off (<switchOff|dayOff>), confirmation withdrawn`. Proof of wakefulness logs `… cancelled (awake confirmed) …` and `strap wake-up ended: awake confirmed, …`; a withdrawal never says "awake confirmed".

Known limits of the confirmation cycle:

- The maximum-time start is driven by the first heart-rate sample 2 min past the maximum: with the strap silent then, or the app force-quit, no link is scheduled (the maximum alarm itself still rings).
- The chain advances only from an in-process closure. If the stop intent does not run, reconcile moves the maximum as before but the cycle does not continue.
- A link never cuts short another strap run (an insistent repeat, an early wake still vibrating, the test): it is phone only and the log says `strap not armed (wake-up run in progress)`.
- Stop on the phone does not silence a strap that is vibrating: a double tap does; the next link re-arms the firmware alarm over it.
- When the strap is disconnected at the moment of proof, a confirmation already armed on the strap still vibrates (the normal alarm is re-armed on the next connect).
- Whether re-arming the firmware alarm during a vibration cuts it short is not verified on a strap. No Kotlin twin.

Known limits of the confirmation alarm (17 Dec report: it showed on screen but nothing was heard). Until the cycle it was phone only; it now also vibrates the strap, which does not change the phone-side limits below:

- The double tap that ended the early run already skipped this morning's firmware vibration (`onEarlyWakeConfirmed`, with "Vibrate the strap too" on), whether or not Wake confirmation is on. The confirmation vibration is armed separately through the run override (`SmartWakeFirmwareWake`), so the skip does not suppress it. Once a confirmation is dismissed, the maximum alarm is moved to next week as well (`reconcile: early alarm … was dismissed`); the cycle is what keeps ringing after that.
- Its configuration is the one every Smart Wake alarm uses (`alarmConfiguration`: `sound: .default`); the code has no silent or delayed variant. A silent alert is a device state: Live Activities off for NOOP (the Smart Wake card warns about it), or an OS volume reduction while the phone is unlocked and looked at (a hypothesis, not confirmed).
- The app cannot observe audio. The log can only say that AlarmKit reported the one-shot as `alerting`; `alarmUpdates` may arrive late while the app is suspended, so a missing line does not prove silence. The same line serves the backup and the confirmation; the ID prefix tells them apart.
- To retest: Live Activities on for NOOP, Diagnostics test alarm with the silent switch on and the phone locked and untouched, then once unlocked while looking at it.

The diagnostics log gets one line each for start, confirmation (with the alarm's ID prefix and `live activities on/OFF`) and deadline ("is due": whether it rings is up to AlarmKit), a `reconcile: one-shot alarm <id> reported alerting by AlarmKit` line once per one-shot, plus one for every skipped evaluation (`wake check: skipped (<reason>, <run kind>)`, the switch-off, no-fallback and not-authorized cases) and the managed alarm states when a tap stops nothing; no heart-rate values are written. The +12 bpm threshold is a physiological hypothesis (lying awake raises the rate by roughly 5-8 bpm, getting up by more) that is not yet validated: `Tools/SmartWakeReplay --tap <unix ts>` prints the post-tap heart rate and the rule's verdict for a recorded night, and the switch stays off until real nights and a device run confirm the threshold.

## WHOOP firmware alarm after an early wake

After an early wake ends (a double tap, or the repeating vibration running out or expiring) the strap's firmware alarm would still vibrate at the maximum time. `SmartWakeFirmwareSkip` remembers the maximum time that was replaced, and `AppModel.applySmartAlarm()` searches for the next firmware occurrence after it instead of after "now" (one changed argument). `armStrapAlarm` and `disableStrapAlarm` are not modified. The skip lasts at most 24 hours and applies wherever the alarm list is in charge; elsewhere, or with nothing recorded, the firmware alarm behaves exactly as before.

`applySmartAlarm()` also schedules a backup local notification at the maximum time. That notification is not covered by the skip.

## Detection and safety

- Rise rule baseline: median of valid pre-window samples. Trigger: at least 3 consecutive elevated samples, at least 6 BPM above baseline, spanning at least 120 seconds.
- Sample validity: 30–220 BPM; duplicates and out-of-order samples are ignored.
- Maximum sample age: 300 seconds; maximum gap between elevated samples: 180 seconds.
- Missing/poor data never causes an early wake.
- The maximum-time alarm is scheduled independently by AlarmKit, not by an in-process timer.
- An early AlarmKit alarm is scheduled before the current weekday's fallback is cancelled. If scheduling the early alert fails, the maximum-time fallback remains.
- BLE: no haptic command is sent for the wake-up. The strap is driven only through the existing, unchanged `armStrapAlarm` (SET_ALARM_TIME), the same call the normal alarm uses, which a double tap dismisses. No new opcode, no change to `Strand/BLE/`, no second CoreBluetooth manager.

## iOS lifecycle and limitations

CoreBluetooth state restoration and the `bluetooth-central` background mode can deliver BLE events while the app is backgrounded, but iOS does not promise continuous execution. The detectors and the vibration schedule can only act on samples delivered to the process.

- **App suspended but connected:** each heart-rate notification wakes the process briefly, so detection, the repeat re-arm and the double-tap handling continue; a timer alone would not.
- **Strap out of range or disconnected:** no heart rate, so no early wake from the app. The AlarmKit maximum-time alarm and the firmware alarm remain. A repeat arm that cannot be sent is queued and sent on the next connect.
- **App force-quit:** iOS does not relaunch it for BLE events. No early wake, no repeats, no double-tap handling from NOOP. An alarm already armed on the strap still fires and a double tap still ends it (firmware only); the AlarmKit maximum-time alarm still rings.
- **iOS 27 and `alarmUpdates`:** updates can arrive late while the app is suspended. The backup flow therefore never relies on them: the maximum-time alarm is not cancelled until a double tap has been handled in-process, and the reconcile step leaves it in place while the backup exists.
- A double tap while the app has no process is handled by the strap firmware only (it ends the firmware alarm).

AlarmKit is available only on iOS 26+. On earlier iOS versions, the Smart Wake control is not compiled when the SDK lacks AlarmKit, and enabling it is rejected when the runtime OS is earlier than iOS 26. The one-shot fallback immediately after an early wake uses an absolute date for the following week; the normal recurring schedule then returns to AlarmKit's timezone-relative weekly schedule.

Apple documents that AlarmKit alerts break through Silent mode and Focus when authorized. However, developers have reported delayed or missed overnight AlarmKit alerts on iOS 26 and early iOS 27 builds. This is not proof that the issue remains in iOS 27.2, but it means the system alarm must not be treated as infallible until tested on the actual device and OS version. Keep the iPhone Clock alarm as a backup during validation.

The AlarmKit fallback and early-alert lifecycle still require physical-device verification, including authorization denied/granted, phone locked, Focus/Silent mode, background suspension, reconnect, early dismissal, and weekly recurrence. Whether `AlarmManager.stop(id:)` on a ringing one-shot also runs its stop intent is not documented and must be checked on the device; the alarm observer restores the fallback either way.

## Verification

Unit tests cover the pure engine, the live controller, the light-sleep rule's gating (reference, window, holes, restarted count), its scoring pieces and respiration feature, the strap wake-up schedule (arm, fired, event not observed, repeat after 5 minutes, exactly 6 repeats then the limit, double tap while armed or fired, expiry, duplicate and late ticks, and that it can only ever ask to arm the firmware alarm), the firmware-alarm override and the backup date, and the firmware skip.

The light-sleep tests use synthetic data: they cover the gating, the 4-epoch requirement, and the transition decision (a pure function, `SmartWakeLightSleepDetector.enteredLight`), not the numeric calibration. A synthetic heart-rate trace cannot be steered into a run that starts after a REM epoch, so the positive case of the transition rule is exercised by the replay, not by a unit test. `Tools/SmartWakeReplay` checks the thresholds offline on recorded nights:

```bash
unzip -p ~/Backup.noopbak noop-backup.sqlite > /tmp/noop.sqlite
python3 Tools/SmartWakeReplay/export.py /tmp/noop.sqlite /tmp/smartwake-nights
swiftc -O StrandiOSShared/SmartWakeEngine.swift StrandiOSShared/SmartWakeLiveController.swift \
    Tools/SmartWakeReplay/main.swift -o /tmp/swr
/tmp/swr /tmp/smartwake-nights --window 30 --offsets 0,-60,-120
```

It runs each night through the real controller as the app feeds it, with a simulated maximum wake time at the session end plus each offset, and reports how early the rule woke, the distribution of wake times inside the window, and the after-the-night V2 stage and the strap's own `sleep_state` at that moment, next to each stage's share of the window. If most wakes land in the first minutes of the window, or in V2 deep sleep, the rule is not tracking sleep depth. The exported files hold personal health data: write them outside the repository and delete them afterwards.

The alarm list is covered by tests for the model and its Codable form, the overlap rule, the migration (a grid of configurations compiles to the same schedule, with zero writes to the upstream keys and zero AlarmKit calls), the mirror, the arm hold, the sync plan, the debouncer, per-weekday windows and insistence, and the widget's next wake. The list UI, AlarmKit and the strap path are verified only on the phone.

**Not yet verified:** the alarm list on a phone (migration of the current alarm, a second alarm, a refused overlap, two non-overlapping alarms active together, both test buttons, the widget and the Night card, a few real nights with a backup alarm in the Clock app). Nothing has been tested on a strap or an iPhone after the move to the firmware alarm (the 2026-11-17 stuck vibration is what it replaces). Run the test button first.

Before that: nothing had been tested on a strap or an iPhone. The rule was calibrated offline on nine nights (see above). No GitHub Actions, TestFlight, signing, release, merge, or changes to `main` have been performed.
