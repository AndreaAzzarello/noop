# Fork touches on upstream files

Files that exist in `ryanbr/noop` `main` and are edited by this fork, so a merge from upstream knows where
conflicts can appear. Logic lives in fork-only files wherever possible; the edits below are the minimum hooks.

- Totals are `added/removed` lines of `git diff upstream/main --numstat` on the branch (all fork work in that file).
- Perf-session edits are marked in source with `// fork-perf:` (`grep -rn "fork-perf:" Strand StrandiOS Packages`).

## Earlier fork work (Smart Wake, workouts, NOOP+ widget, watch)

| File | Total | Reason |
|---|---|---|
| `Strand/App/AppModel.swift` | +6/-1 | Smart Wake hooks (firmware alarm ownership, fallback alarms) |
| `Strand/BLE/BLEManager.swift` | +1/-0 | feed readable HR samples to Smart Wake |
| `Strand/BLE/LiveState.swift` | +2/-0 | expose readable HR samples to Smart Wake |
| `Strand/Data/BehaviorStore.swift` | +9/-0 | independent Smart Wake preferences |
| `Strand/Liquid/LiquidPrimitives.swift` | +1/-1 | live HR thread at 30 fps |
| `Strand/Screens/AutoWorkoutCard.swift` | +32/-25 | detected-workout review, scan anchoring |
| `Strand/Screens/JournalReminderCard.swift` | +13/-8 | fix card never loading |
| `Strand/Screens/SmartAlarmView.swift` | +17/-32 | Smart Wake card moved to its own view, cached formatters (perf: see A7) |
| `StrandiOS/Resources/Info.plist` | +2/-0 | AlarmKit usage description (restore with `git checkout` after `xcodegen generate`) |
| `StrandiOS/Widgets/WidgetPublish.swift` | +1/-0 | fork NOOP+ publish hook |
| `StrandiOSWidgets/NOOPWidgetBundle.swift` | +2/-0 | register NOOP+ widget and alarm Live Activity |
| `project.yml` | +5/-0 | AlarmKit plist key, Smart Wake test targets |
| `NOOPWatch/WatchBreatheView.swift`, `WatchGlanceView.swift`, `WatchIntervalView.swift`, `WatchLiveHR.swift`, `WatchWorkoutView.swift` | +142/-28 | watch: tickers only while a session runs, HR sampling, session recovery |

## Perf session: fixes that stay

Fork-only helper files (no merge conflict possible): `Strand/Liquid/LiquidSkyGate.swift`,
`Strand/Liquid/LiquidLoadMemo.swift`, `Strand/Screens/DayNavHintLabel.swift`,
`Strand/Screens/TrendsPerfMemo.swift`, `Strand/System/LoadSeqMemo.swift`,
`Strand/System/DiagnosticsSnapshot.swift`, `Strand/System/RepositoryHandle.swift`.

| Fix | Upstream file | Lines touched by the fix | Reason |
|---|---|---|---|
| A1 | `Strand/Liquid/LiquidSky.swift` | +9/-0 | draw one frame at the last clock value instead of the 20 fps loop while the Today scroll view moves, the tab is off screen or the app is inactive |
| A1 | `Strand/Liquid/LiquidTodayView.swift` | +1/-0 | `.liquidSkyScrollGate()` on the Today `ScrollView` |
| A2 | `Strand/Liquid/LiquidTodayView.swift` | +8/-2 | skip an unchanged `load()` when returning to Today within 20 s (`loadKey`, `loadMemo`) |
| A3 | `Strand/Data/Repository.swift` | +12/-8 | test-mode `detectTrace` and shadow comparisons run in a detached task, same log order |
| A4 | `Strand/Screens/TodayView.swift` | +10/-27 | "Swipe"/"Tap" hint state moved into `DayNavHintLabel`; `StressModel` computed off the main actor |
| A5 | `Strand/Screens/SettingsView.swift` | +2/-1 | diagnostics sheet captured once (`DiagnosticsSnapshot`) |
| A6 | `Strand/Screens/SleepView.swift` | +10/-1 | skip the full reload on tab re-entry; `onChange(of: key)` reuses the model already built in the same body pass |
| A7 | `Strand/Screens/LiveView.swift`, `SmartAlarmView.swift`, `SettingsView.swift` (+ fork-only `Strand/Data/ForkFormatters.swift`) | +1/-3 each | cached relative-time, components and number formatters |
| A9 | `Strand/Screens/WorkoutsView.swift` | +5/-0 | list reload skipped on re-entry when `refreshSeq` is unchanged (`LoadSeqMemo`) |
| A10 | `Strand/Screens/WorkoutDetailView.swift` | +36/-30 | independent store reads in `load()` start together (`async let`) |
| A11 | `Strand/Screens/TrendsView.swift` | +11/-4 | year heat-strip parsed once per (refreshSeq, window, day count); sleep-performance series load skipped on re-entry |
| B1 | `Strand/Screens/TestCentreView.swift` | +14/-4 | captured-day count refreshed by a task (on toggle/appear, then every 5 s), not read from disk inside `body` |
| B5 | `Strand/Data/Repository.swift` | +21/-4 | registry list cached per store instance, dropped on any registry write |
| B5 | `Packages/WhoopStore/Sources/WhoopStore/DeviceRegistryStore.swift` | +39/-11 (+ test) | every registry write goes through `writeTracked`, which bumps `DeviceRegistryChangeCounter` |
| B9 | `StrandiOS/App/RootTabView.swift` | +4/-1 | shell holds the repository via the non-observing `repositoryHandle`; `StrandiOSApp.swift` +1 injects it |
| B10 | `StrandiOS/App/StrandiOSApp.swift` | +10/-0 | on foreground with data loaded, publish widget and watch immediately, then again after the Health sync |

## Perf session 2: fixes that stay

Fork-only helper files: `Strand/System/TabSeqGate.swift`, `Strand/System/RefreshCoalescer.swift`
(tests: `StrandTests/RefreshCoalescerTests.swift`). Counts are `added/removed` added by this session.

| Fix | Upstream file | Lines touched | Reason |
|---|---|---|---|
| P1.1 | `StrandiOS/App/StrandiOSApp.swift` | +1/-1 | root `\.locale` uses the memoised `AppClock.activeLocale`; a new `Locale` per App body pass invalidated every view reading it, hidden tabs included |
| P1.2 | `StrandiOS/Health/HealthKitBridge.swift` | +1/-1 | `lastError = nil` only when set (an equal assignment still publishes to the app root) |
| P1.3 | `StrandiOS/App/RootTabView.swift` | +6/-5 | `tab(...)` takes `index:` and injects `\.forkTabSelected` |
| P1.3 | `Strand/Screens/TodayView.swift`, `SleepView.swift`, `TrendsView.swift` | +3/-1 each | load `.task(id:)` keyed on `TabSeqGate.value(...)`, so a hidden tab keeps its key and does not reload on every refresh |
| P1.3, P2.2 | `Strand/Screens/AutoWorkoutSuggestionHost.swift` (fork-only) | +10/-3 | same gate; no scan before `repo.loaded` |
| P2.3 | `Strand/Screens/TodayView.swift` | +3/-0 | `loadAll` skips the history-wide pass until the first refresh has published |
| P2.4 | `Strand/Data/Repository.swift` | +21/-9 | `habitualMidsleepSec` memoised per (days, refreshSeq, offset, day); `dedupBlocks` and the pick run detached |
| P2.1 | `Strand/Data/Repository.swift` | +11/-1 | `refresh(days:)` goes through `RefreshCoalescer`; the old body is `refreshOnce(days:)` |

## Perf session 3: fix that stays

| Fix | Upstream file | Lines touched | Reason |
|---|---|---|---|
| P5.1 | `StrandiOS/Resources/Info.plist` | +2/-0 | `CADisableMinimumFrameDurationOnPhone` carried in the committed plist (same key as `project.yml`), so restoring the plist after a local `xcodegen generate` no longer drops ProMotion |

## Perf session 4: fixes that stay

Fork-only helpers: `Strand/System/HealthWriteBackGate.swift` (tests: `StrandTests/HealthWriteBackGateTests.swift`),
`Strand/System/UserDefaultsSetIfChanged.swift` (tests: `StrandTests/UserDefaultsSetIfChangedTests.swift`).

| Fix | Upstream file | Lines touched | Reason |
|---|---|---|---|
| A | `StrandiOS/Health/HealthKitBridge.swift` | +15/-7 | `writeBackPending` becomes `writeBackGate`: a `sync` that finds the bridge busy no longer queues a write-back (the observer wakes it answers are mostly our own write-back samples); fresh strap data reruns only when it arrived after the pass read its rows |
| B1 | `StrandiOS/Health/HealthKitBridge.swift` | +5/-2 | `persistAnchor` and the HR write cursor use `setIfChanged` (cursor still advances per chunk so an interrupted first run keeps its progress) |
| B1 | `Strand/System/BatteryNotifier.swift` | +5/-5 | the five alert latches use `setIfChanged` |
| B1 | `Strand/System/RescoreBackgroundScheduler.swift` | +4/-4 | `owed` and `owedAfterCompletedPass` use `setIfChanged` (token and timestamps stay `set`) |
| B1 | `Strand/Data/IntelligenceEngine.swift` | +1/-1 | analyze watermark uses `setIfChanged` |

## Perf session 5: fix that stays

Fork-only helper: `Strand/System/DefaultsKeys.swift` (tests: `StrandTests/DefaultsKeysTests.swift`).
A per-view observer of a few `UserDefaults` keys that publishes only when one of them changes (notification plus
snapshot compare; KVO is not usable because every key contains a dot).

| Fix | Upstream file | Lines touched | Reason |
|---|---|---|---|
| C | `StrandiOS/App/StrandiOSApp.swift` | +14/-14 | the six root `@AppStorage`s (appearance, chart style, accent, custom hex, effort scale, unit system) and the three `iOSRootView` gate keys read through `DefaultsKeys`; an `@AppStorage` re-evaluated the app root on every defaults write (probe: 20 foreign writes gave root.app 7-9) |
| C | `StrandiOS/App/RootTabView.swift` | +6/-4 | the four shell keys (Coach, bottom-bar auto-hide, More sections CSV, Liquid Today) read through `DefaultsKeys` (probe: root.tabs 9-10) |

Not changed in this session: the 28 `@AppStorage`s of `TodayView` (18-20 body passes in the pre-C probe). The 19 of
`LiquidTodayView` are handled in session 6 below.

## Session 6: Today cards (Night, workout stack, Effort target, repeated facts)

Fork-only files (no merge conflict possible), each with tests in `StrandTests/` unless noted:
`Strand/Data/StrainTargetBand.swift`, `NightSummary.swift`, `SmartWakeEarlyWakeRecord.swift`, `TodayFeatureStack.swift`,
`TodayDedup.swift`, `Strand/Screens/NightSummaryCard.swift` (preview), `StrainTargetArc.swift` (preview),
`TodayFeatureStackView.swift`, `Strand/System/ScopedAppStorage.swift`. New strings live in `Fork.xcstrings`.
Upstream hooks are marked `// fork` in source (`grep -rn "// fork" Strand`). Counts are `added/removed` by this session.

| Fix | Upstream file | Lines touched | Reason |
|---|---|---|---|
| Texts | `Strand/Screens/DashboardCards.swift` | +2/-2 | "Estimated, updated weekly" and the fitness-age unit "yrs" read from the `Fork` table (the default catalog had no Italian entry for the first and the second was a literal) |
| Effort target | `Strand/Liquid/LiquidTodayView.swift` | +5/-1 | `target:` on the private `HeroScoreCell` and the arc overlay on its gauge; the Effort cell passes `StrainTargetBand.resolve(...)` |
| Effort target | `Strand/Screens/TodayView.swift` | +5/-0 | arc overlay on `effortRing` |
| Stack | `Strand/Liquid/LiquidTodayView.swift` | +6/-6 | the fallback block and the `.hero` arm render `TodayFeatureStackView` (detected workout, today's workout, Night card) instead of `AutoWorkoutCard` + `TodayWorkoutSummaryCard` |
| Stack | `Strand/Screens/TodayView.swift` | +2/-2 | the two `TodayWorkoutSummaryCard` sites render the stack (`includesDetection: false`; the classic keeps its own `AutoWorkoutCard`) |
| Stack | `Strand/Screens/AutoWorkoutCard.swift` | +3/-1 | the card's visibility goes through `TodayFeatureStack.showsDetection`, the same rule the stack order uses |
| Repeats | `Strand/Liquid/LiquidTodayView.swift` | +12/-2 | `shownKeyMetrics`, and `TodayDedup` gates on the Recovery Vitals and Last workouts sections |
| Repeats | `Strand/Screens/TodayView.swift` | +5/-4 | `TodayDedup` gate on Recovery Vitals, today's workouts left out of the 14-day list, Charge/Effort chart labels only when the rings are hidden |
| Perf | `Strand/Liquid/LiquidTodayView.swift` | +20/-19 | the 19 `@AppStorage` become `@ScopedAppStorage` (same declaration and `$` binding; wakes the view only for its own key) |
| Smart Wake | `StrandiOS/System/SmartWakeLiveWiring.swift` (fork-only) | +1/-0 | `SmartWakeEarlyWakeRecord.record` once an early wake has actually started; write-only, never read by scheduling, stop or skip |

Left out on purpose: SpO2 auto-hide on the classic Today (its carried value is resolved by a scan of the day rows,
which would run several times per body), and `SmartWakeFirmwareSkip` (the Night card reads its key through
`NightSkipPeek` so a display never deletes a spent value).

### Hooks that were missing from the earlier tables

Measured against `upstream/main` after session 6, minus what the tables above list: `TodayView.swift` has about
+8/-8 more, `LiquidTodayView.swift` about +17/-10 more (the workout summary card, `.autoWorkoutSuggestionHost()`,
`LiquidFrameBox` and `ForkFormatters` call sites), `RootTabView.swift` about +5/-1 more (`MoreQueryScope`;
`MoreDestination` changed from `private` to internal), and `AutoWorkoutCard.swift` carries the detected-workout review
(+32/-25, in the first table). These are approximate residuals, not a per-hunk audit.

### Pre-existing, to evaluate later (resolved in session 7: a failed delete now skips the save)

`HealthKitBridge.writeHeartRate` deletes our previous samples in the window with `try? await store.deleteObjects(...)`
before saving the fresh batch. If the delete fails, the error is swallowed and the save still runs, so the window
holds the old and the new samples: duplicates in Apple Health. Candidate fix: skip the save (and keep the cursor) when
the delete throws. Needs a decision on whether a repeatedly failing delete should surface in `lastError`.

Proposed, not done: P4.2 (per-workout route/HR/steps fetch in a task group), B2 (bpm in a leaf-observed model),
B8/C5 (single `LoadResult` for Today), `CADisableMinimumFrameDurationOnPhone` (`project.yml`, owner adds it).

Not done (needs your decision, see the final report): A8 (Smart Wake diagnostics reload also runs
`SmartWakeTestAlarm.sweep()`, which is Smart Wake logic), the `.id(refreshToken)` rebuild in the Test Centre,
the list row identity in Workouts (`startTs|sport` is not guaranteed unique), `ProfileStore` duplication in
the workout detail (a missing environment object would crash).


## Session 7: battery audit (iPhone, Apple Health, Apple Watch)

Fixes that stay (every hook is marked `// fork-perf:`; logic lives in fork-only files):

| Area | File | Lines (+/-) | What changed |
|---|---|---|---|
| Health | `StrandiOS/Health/HealthKitBridge.swift` | +110/-20 | `writeVitals`, `writeSleep`, `writeHeartRate`, `writeWorkouts` filter their candidates through `HealthWriteBackLedger` (only changed keys are deleted and saved), call `HealthWriteBackLedgerHK.delete` instead of `try?`, skip the save when that delete throws, and settle the ledger only after a successful save |
| Health | `Strand/Screens/TestCentreView.swift` | +2/-0 | two cards: the ledger switch (`ForkHealthLedgerCard`) and the TEMP energy report |
| Health | `StrandiOS/App/StrandiOSApp.swift` | +15/-1 | foreground sync goes through `HealthForegroundSyncState` (skip within 15 min, window = days since the last pass, full 30 days every 24 h); TEMP probe attach and flush |
| Watch | `NOOPWatch/WatchScoreStore.swift` | +9/-1 | `apply` returns early for a snapshot equal to the one shown (no persist, no complication reload) |
| Watch | `NOOPWatch/WatchLiveHR.swift` | +5/-2 | `bpm` and `denied` are assigned only when they change |

The Smart Wake night-window notice added earlier in this session was removed again: the detector reads the standard 0x2A37 heart rate, which the "Night only" gate does not stop (it only gates the realtime stream toggle).

Fork-only files: `Strand/System/HealthWriteBackLedger.swift`, `HealthForegroundSyncPolicy.swift`,
`StrandiOS/Health/HealthWriteBackLedgerHK.swift`,
`Strand/Screens/ForkHealthLedgerCard.swift`, their tests, and strings in `Fork.xcstrings`.

TEMP instrumentation (remove after the 24 h measurement; find it with `grep -rn "fork-perf: TEMP"`):
`Strand/System/ForkEnergyCounters.swift`, `ForkMetricKitDays.swift`, `ForkLedgerTelemetry.swift`,
`StrandiOS/System/ForkMetricKitProbe.swift`, `Strand/Screens/ForkEnergyReportCard.swift`,
`NOOPWatch/WatchEnergyCounters.swift`, `StrandTests/ForkEnergyCountersTests.swift`, plus one-line hooks in
`AppModel`, `WatchSessionBridge`, `CoachBriefScheduler`, `RescoreBackgroundScheduler`, `ScheduledDebugExport`,
`HealthWritebackBackgroundScheduler`, `StaleBatteryBackgroundScheduler`, `WidgetPublish`, `HealthKitBridge`,
`StrandiOSApp`, `TestCentreView` and the Watch files. `fgSyncRun` and `fgSyncSkipped` are TEMP counters too.

Proposed, not done: W3 (workout timer cadence in always-on), B2 (low refresh), B3 (buffer `StrapLogArchive`),
B4 (`logRevision` rate), MetricKit on watchOS (check the SDK first).

## Multiple Smart Wake alarms

The alarm list lives in fork-only files; the upstream files touched are two, both marked `// fork:`:

| File | Lines (+/-) | What changed |
|---|---|---|
| `Strand/App/AppModel.swift` | +2/-1 | `applySmartAlarm` first asks `SmartWakeArmHold.shared.swallows()` (a list change arms the strap once), and, where the alarm list is in charge (iOS 26+, `SmartWakeScheduleOwner.listActive`), the strap alarm is not armed without an active alarm (`allowsStrapAlarm`) and a skipped morning stays skipped with Smart Wake off too (same two lines, no extra diff) |
| `Strand/Screens/SmartAlarmView.swift` | +46/-34 in total | one computed property (`smartWakeListOwnsSchedule`), then plain `if`s: the strap alarm's time and day editors and "Different wake time per day" are replaced or hidden only while the list owns them (classic cards only, so below iOS 26 and on macOS); plus `import Combine`, one computed property (`smartWakeListChanges`, `Empty` outside iOS) and one `.onReceive` that re-reads the per-day times once the list's mirror has written them (the screen named Sunday at the base time from stale overrides); session 10: two computed properties (`smartWakeScreenActive`, `smartWakeScreen`, each a complete `#if`) and one plain `if/else` in `body`: where the list is in charge, `SmartWakeAlarmsScreen` replaces the stacked cards, with Smart Wake on or off (the else branch keeps them unchanged, only re-indented, +30/-8); `smartWakeScreenActive` is now just `SmartWakeScheduleOwner.listActive` |

Fork files touched or added: `Strand/Data/SmartWakeAlarmBook.swift`, `SmartWakeUpstreamMirror.swift`, `SmartWakeCommitDebouncer.swift`, `Strand/Screens/SmartWakeAlarmListView.swift`, `SmartWakeManagedScheduleRow.swift`, `SmartWakeCardView.swift`, `SmartWakeDiagnosticsView.swift`, `NightSummaryCard.swift` (the window of the alarm that rings, reload on list change), `StrandiOS/System/SmartWakeAlarmStore.swift`, `AppModel+SmartWake.swift`, `SmartWakeLiveWiring.swift`, `SmartWakeAlarmScheduler.swift`, `SmartWakeStrapAlarm.swift`, `SmartWakeAlarmTitle.swift`, `StrandiOS/Widgets/ForkWidgetPublisher.swift`, `StrandiOSShared/SmartWakeLiveController.swift`, `ForkWidgetSnapshot.swift`, their tests, and strings in `Fork.xcstrings`.

Not touched: `Strand/BLE/**` (including `armStrapAlarm`), `SmartWakeFirmwareSkip.swift`, `project.yml`, `.github`, `fastlane`, the entitlements, `NOOPWidget.swift`, `WidgetSnapshot.swift`, `Localizable.xcstrings`.

## Session 8: battery follow-up, Effort band, Night card

Edits to upstream files, each marked `// fork:` or `// fork-perf:` in source. Totals are the whole fork's `git diff upstream/main --numstat` for the file.

| File | Total | What this session added |
|---|---|---|
| `StrandiOS/Health/HealthKitBridge.swift` | +181/-31 | locked-store deferral: `deferIfLocked`, the unlock debt and observer, the protected-data gate in `writeBackAfterNewData`, delete outcomes at the four delete sites; TEMP CPU hook around `writeBack` |
| `Strand/App/AppModel.swift` | +20/-4 | `refreshAfterCompletedBackfill`: `hasUnscoredRawData` asked once, passed to the rescore as `nothingNewToScore`, widget publish behind `shouldPublishWidgetAfterOffload`; TEMP offload CPU counter |
| `Strand/Data/IntelligenceEngine.swift` | +12/-1 | `hasUnscoredRawData()` (the post-offload fingerprint comparison, asked without a pass); TEMP rescore CPU hook |
| `Strand/System/RescoreBackgroundScheduler.swift` | +15/-4 | `run(nothingNewToScore:)`: a deferral records no debt when nothing is new and none is already owed |
| `Strand/Data/Repository.swift` | +82/-29 | TEMP CPU hook in `refresh(days:)` |
| `StrandiOS/Widgets/WidgetPublish.swift` | +4/-0 | TEMP CPU hook in `publish(from:)` |
| `Strand/Liquid/LiquidPrimitives.swift` | +9/-3 | `LiquidRender.vesselGeometry(frame:)`, the one place the vessel's radius and line width are computed, so the Effort band cannot drift from the ring |
| `Strand/Liquid/LiquidTodayView.swift` | +75/-39 | the Effort band is drawn from the vessel's own geometry and hidden while Effort has no score |
| `Strand/Screens/TodayView.swift` | +37/-42 | classic ring passes its real radius, line width and progress to the band |
| `NOOPWatch/WatchIntervalView.swift`, `WatchBreatheView.swift`, `WatchWorkoutView.swift` | +11/-3, +37/-16, +66/-5 | timers stop off-screen (Intervals, Breathe); Always-On clock at one redraw a minute |

Fork-only files added: `Strand/System/HealthWriteBackDeferral.swift`, `OffloadWidgetPublishGate.swift`, `Strand/Data/StrainTargetArcLayout.swift`, `StrandiOS/System/AppModel+WidgetGate.swift`, their tests, and `NightCardStyle` in `Strand/Data/NightSummary.swift`.

TEMP (removed with the rest of the audit): the CPU counters and `nightCard*` counters in `ForkEnergyCounters`.

Not touched: `Strand/BLE/**`, `project.yml`, `.github`, `fastlane`, `Localizable.xcstrings`, `NOOPWidget.swift`, `WidgetSnapshot.swift`, the entitlements, `SmartWake*`. No Android change: the iOS-only paths (HealthKit, WidgetKit, BGTask) have no twin, and the Effort-band formula (`optimalStrainRange`) is unchanged.

## Session 9: widget reload budget, CPU attribution

| File | Lines (+/-) this session | What changed |
|---|---|---|
| `StrandiOS/Widgets/WidgetPublish.swift` | +19/-0 | `saveAndReloadIfChanged`: a change confined to the heart rate and the battery reloads at most every 30 minutes (a low-battery crossing at once); the snapshot is saved either way. `// fork:` |
| `Strand/Data/IntelligenceEngine.swift` | +4/-2 | TEMP: a re-score pass that returns at a gate no longer adds to `cpuRescoreMs`; it counts `rescoreGateSkipped` |

Fork files added: `Strand/System/WidgetReloadThrottle.swift`, their tests. TEMP: per-thread CPU counters (`cpuThr*`) in `ForkEnergyCounters`.

Not touched: `Strand/BLE/**`, `WidgetSnapshot.swift`, `NOOPWidget.swift`, `SmartWake*`, `project.yml`, `.github`, `fastlane`.

## Session 10: Night card, Alarms screen

| File | What changed |
|---|---|
| `Strand/Screens/SmartAlarmView.swift` | see the row above: `if smartWakeScreenActive { smartWakeScreen } else { …classic cards… }` |
| `Strand/Data/SmartWakeAlarmBook.swift` | `maxAlarms = 5`, `canAdd`, `Change.limitReached` (only adding is refused) |
| `Strand/Data/SmartWakeEarlyWakeRecord.swift`, `StrandiOS/System/SmartWakeLiveWiring.swift` | the maximum time stored with an early wake; a maximum-time wake-up recorded (write-only, for the Night card) |
| `StrandiOSShared/SmartWakeEngine.swift` | a light run that opens the window counts after >= 2 contiguous REM/deep epochs just before it |
| `Strand/Screens/SmartWakeAlarmListView.swift` | editor, conflict type and two helpers made internal; the row moved to `SmartWakeAlarmRow` |

Fork files added: `SmartWakeAlarmsScreen.swift`, `SmartWakeAlarmRow.swift`, `NightSummaryFigureTests.swift`.

## Session 11: weekly minutes in heart-rate zones (G01)

Fork-only files, no upstream file edited for them:

| File | What it is |
|---|---|
| `Packages/StrandAnalytics/Sources/StrandAnalytics/HRZoneMinutes.swift` (+ `HRZoneMinutesTests.swift`) | pure helpers: day minutes via `HRZones.timeInZone`, zone-set fingerprint, refresh selection, Monday-first weekly summary with the 4-closed-week average |
| `Packages/WhoopStore/Sources/WhoopStore/ForkMetricSeriesPrefix.swift` (+ `ForkMetricSeriesPrefixTests.swift`) | `WhoopStore.metricSeriesPrefix(deviceId:keyPrefix:from:to:)`, an extension: one key-range query for every `fork_hrzone_*` point, so no upstream store file changes |

| `Strand/Data/IntelligenceEngine+ZoneMinutes.swift` | sink filled by the scoring loop and the post-pass finish step: persists day minutes, backfills at most 7 days per pass off the main thread |
| `Strand/Data/WorkoutZonesDerived.swift` (+ `WorkoutZonesDerivedTests.swift`) | Workouts-list HR Zones summary: imported split, else strap-derived minutes, with origin wording |
| `Strand/Screens/ZoneMinutesWeekCard.swift` (+ `ZoneMinutesWeekTests.swift`) | the weekly zone-minutes card (Trends and Today host) |
| `StrandTests/CsvExportSidecarKeysTests.swift` | pins the CSV sidecar filter |

Storage: `metricSeries` rows under the computed id with keys `fork_hrzone_m1`…`m5`, `fork_hrzone_fp`, `fork_hrzone_n` (no migration, `dayCacheConfigSig` untouched).

Upstream files touched (all marked `// fork`):

| File | Change |
|---|---|
| `Strand/Data/IntelligenceEngine.swift` | +18 lines: sink and zone set created before the day loop, one `add` per day inside the 35-day window, `forkZoneFinish` awaited after `onPersisted`. No `fork-perf: TEMP` line touched |
| `Strand/Data/Repository.swift` | `zoneMinutesByDay(days:)`, one prefix query per computed id |
| `Strand/Data/CsvExport.swift` | `sidecarKeys` filter: `fork_hrzone_*` never enters the CSV sidecar |
| `Strand/Screens/WorkoutsView.swift` | strap-derived zones per session (newest 60 per window, memoised per zone fingerprint), origin overline and footnote |
| `Strand/Screens/TrendsView.swift` | the card after the week-in-review block |
| `Strand/Screens/HostedCards.swift` | case `trends.zoneMinutes`: title, origin, no route, icon, tint. Default selection stays empty |
| `Strand/Screens/TodayView.swift`, `Strand/Liquid/LiquidTodayView.swift` | one dispatch line each for the hosted card |
| `Strand/Resources/Fork.xcstrings` | new `table: "Fork"` keys (Italian; English only for plurals) |
| `StrandTests/HostedCardPrefsTests.swift` | the "every hosted card has a route" check excludes the interactive zone-minutes card |

Parity: no Kotlin twin. The Android `HostedCard` has no `trends.zoneMinutes`, so Android drops that id when it restores a `.noopbak`. The persisted rows ride the backup as an inert derived cache.

## G04 personal goals (steps / zones 4-5 / strength)

Upstream files touched (numbers from `git diff fork-main --numstat` on the `feature/ios-g04` branch):

| File | Change |
|---|---|
| `Strand/Screens/TodayView.swift` | +12/-9: `resolvedSteps` (the one steps funnel of the Classic Today, through `ForkGoals.steps`), the Steps card value and the two `TodayFeatureStackView` call sites read it; the Steps `StatTile` calls `ForkGoals.steps` with `estimate: nil` to keep the "real" tier apart from the estimate |
| `Strand/Liquid/LiquidTodayView.swift` | +3/-3: `stepCount` goes through `ForkGoals.steps`; the two stack call sites pass `steps: stepCount` |
| `Strand/Screens/SettingsView.swift` | +1: `ForkGoalsSettingsSection()` after the custom HR zones block |
| `Strand/Screens/WorkoutSelectionScreen.swift` | +2/-2: the "Strength" tag uses `KnownWorkoutType.isStrength`. **Visible change: Powerlifting now gets the "Strength" tag** (before, only strength, bodybuilding and weightlifting did) |
| `Packages/StrandDesign/Sources/StrandDesign/SportIcon.swift` | +9: `KnownWorkoutType.isStrength` (strength, bodybuilding, weightlifting, powerlifting). Pure; no parity twin needed |

Fork-only: `ForkGoals`, `ForkGoalsCard`, `ForkGoalsSettingsSection`, `TodayFeatureStackView` (new required `steps:`), `Fork.xcstrings`, the tests.

Storage: three `UserDefaults` Ints (`noop.fork.goals.steps`, `.zoneHighMin`, `.strengthSessions`; 0 = off), written only by the settings steppers. Not in the `.noopbak` whitelist (no Kotlin twin). The card reads 14 days of zone minutes and 8 days of workouts, each only while its goal is on, on `refreshSeq`.

## G04b: goals widget (iOS)

| File | Change |
|---|---|
| `StrandiOSWidgets/NOOPWidgetBundle.swift` | +1: `ForkGoalsWidget()` |
| `project.yml` | +1: `StrandiOSShared/ForkGoalsWidgetSnapshot.swift` in the `StrandTests` sources (the app and widget targets take it through their folder sources) |

Fork-only: `StrandiOSShared/ForkGoalsWidgetSnapshot.swift`, `StrandiOS/Widgets/ForkGoalsWidgetPublisher.swift`, `StrandiOSWidgets/ForkGoalsWidget.swift`, `StrandTests/ForkGoalsWidgetSnapshotTests.swift`, six keys in `StrandiOSWidgets/ForkWidgets.xcstrings`. `ForkGoalsCard` and `ForkGoalsSettingsSection` (fork files) gain an iOS-only publish call.

Storage: own App Group key `noop.fork.widget.goals`; the `@AppStorage` goal keys are unchanged and copied out by the publisher. No queries: the Today card hands over the figures it shows, Settings only a goal change. Steps show "—" after midnight, the week rows after Monday, until Today is shown again.

## G14: Movement tile in the workout detail (experimental, default off)

Upstream files touched (every added line marked `// fork: G14`):

| File | Change |
|---|---|
| `Strand/Screens/WorkoutDetailView.swift` | +6: `@AppStorage` flag, `@State movingShare`, one `async let` in `load()` (read only while the flag is on), its assignment, and `WorkoutMovementTile` right after `WorkoutEffortTile` |
| `Strand/Screens/SettingsView.swift` | +1: `WorkoutMovementSettingsCard()` after `liveSessionsCard` in `experimentalCard` |

Fork files edited: `Strand/Screens/WorkoutWindowMetrics.swift` (`movingShare`, `loadMovement`, `movementKey`), `Strand/Screens/WorkoutExtraTiles.swift` (`WorkoutMovementTile`, `WorkoutMovementSettingsCard`), `StrandTests/WorkoutWindowMetricsTests.swift`, five keys in `Strand/Resources/Fork.xcstrings`. No new file, so no `project.yml` change.

Measure: share of covered seconds spent moving, from `AutoWorkoutMotionGate.tally` (the G20 definition: activity class on 5.0/MG, gravity fallback otherwise). Shown only when at least half of the session has motion data; no tile otherwise, never a zero placeholder. One bounded read over the session window when the detail opens; nothing in the refresh loop or the Workouts list.

`WorkoutMovementSettingsCard` builds on `StrandCard` with the same layout as Settings' sections, because `SettingsSection` is `private` to `SettingsView.swift`.

Storage: one `UserDefaults` Bool, `noop.fork.workoutMovement`, default off, not in the `.noopbak` whitelist.

Parity: no Kotlin twin, nothing persisted. The vault spec's dynAccel mean/percentiles and Kotlin twin were dropped by decision.

## G05: My day timeline in Today

Upstream files touched: none. The card and its stack are fork-only, so the four `TodayView` / `LiquidTodayView` call sites are unchanged.

Fork files edited: `Strand/Screens/TodayWorkoutSummaryCard.swift` (the three compact rows become the "My day" list, with no cap), `Strand/Screens/TodayFeatureStackView.swift` (+1/-1: passes `sleepDay`), `Strand/Resources/Fork.xcstrings` (five keys).

New files: `Strand/Data/MyDayTimeline.swift` (pure model), `StrandTests/MyDayTimelineTests.swift`. Both sit in folders `project.yml` already compiles, so no `project.yml` change.

Content: below the newest workout (still shown in full), the night's sleep and every other workout of the day (walks are workout rows), oldest first, in one list. Order is total (start, kind, end, source, sport). A workout belongs to the day it starts on, like every other Today readout; one running past midnight carries a "+1" on its end time. A sleep that began the previous day is read as "the day before" by VoiceOver. A workout row opens `WorkoutDetailView`, the sleep row opens the Sleep chart.

Sleep read: the same reads as the Night cards (`allSleepSessions` plus the memoized `habitualMidsleepSec`), with their gates (`NightSummary.sleepCountsToday` today, `PastNight` on a past day). The resolved span is memoized by a sleep-only key (day, today flag, `repo.sleeps.count`, and the gate's day and sleep total), so a refresh that moves strain, steps or calories, or an HR-sample retry, reuses it and reads nothing; it is read again only when that key changes.

Visibility: the card still shows only when the day has at least one workout; a day with sleep alone keeps the Night card. Naps and step or activity-class segments are out of scope.

Parity: no Kotlin twin, nothing persisted, no data-model change.

## G20: Auto-detection sensitivity

Upstream files touched: `Strand/Screens/SettingsView.swift`, one line, `AutoWorkoutGateSettingsRows(enabled: autoDetectWorkoutsEnabled)` in `featuresCard` under the "Auto-detect workouts" toggle (it carries no `// fork` marker; an earlier version of this section said the file was unchanged). `AutoWorkoutDetector` (package) is unchanged; the existing `minimumSustainedMinutes` parameter carries the level to the detector, and the control lives in the fork-only `AutoWorkoutGateSettingsRows`. The upstream Settings caption "Deliberately conservative, so the odd workout may be missed" stays and is not accurate at High; the fork's own explanation line under the control covers it.

Upstream test edited: `StrandTests/DetectedWorkoutReconciliationTests.swift`. The 12-minute candidate test was renamed to `testOptInThirteenMinuteBoutIsGatedTooShortAndOnlyLogsTenFifteenMinuteShadows` and adapted to the G20 gate (a 13-minute bout is `tooShort`), a passing 16-minute variant was added, and `withPreferences` also resets the G20 keys. Possible conflict on a merge from upstream; keep the fork version.

Fork files edited: `Strand/Data/AutoWorkoutMotionGate.swift` (`Sensitivity`, `resolve`, two new `Settings` fields), `Strand/Data/Repository+AutoWorkoutBlocks.swift` (one `Settings.load()` per scan, passed to both detector calls, the gate and the dismissal filter), `Strand/Data/Repository+AutoWorkoutMotionGate.swift` (settings are now a parameter), `Strand/Data/AutoDetectRunTrace.swift` (level line), `Strand/Screens/AutoWorkoutSuggestionHost.swift` (level in the reload key), `Strand/Screens/AutoWorkoutGateSettingsRows.swift` (control), `Strand/Resources/Fork.xcstrings` (eight keys), `StrandTests/AutoWorkoutMotionGateTests.swift`, `StrandTests/AutoWorkoutBlocksFlowTests.swift`, `StrandTests/AutoDetectRunTraceTests.swift`. No new file, so no `project.yml` change.

Storage: one `UserDefaults` String, `noop.fork.autoWorkoutSensitivity` (`low` / `medium` / `high`), default and any unknown value `medium`, not in the `.noopbak` whitelist.

| | Low | Medium (default) | High |
|---|---|---|---|
| Detector sustained minimum | 15 min | 12 min (`minSustainedMin`) | 10 min |
| Gate minimum duration | max(picker, 20) | the picker (15 / 20 / 30) | 10 min |
| Gate average HR | resting + 45 | resting + 45 | resting + 30 (the detector's own floor) |
| Detector floor, dip tolerance, merge gap, movement checks, derived blocks | unchanged | unchanged | unchanged |

Medium is the pre-G20 behaviour by construction: `Settings.resolve` returns the picker and the existing constants untouched, and a test pins it for every picker value. Low is never looser than Medium. At Low and High the Duration picker is replaced by a read-only value; the picker's choice stays stored and returns on Medium. The 10 and 15 minute values are the upstream shadow policies (`shadowSustainedMinutes`), which upstream documents as not yet validated; High using 10 minutes is an explicit choice of this fork, and High can suggest more false positives. Known limit: strength sessions with rests over 90 s, or heart rate under resting + 30, are still only partly detected, because the detector's floor and dip tolerance are not level-dependent.

Dismissals: at Low and High a dismissed detector window is also matched by overlap, measured against the LONGER of the two spans (more than half of it). A window dismissed at another level therefore does not return with shifted edges, and a short dismissed window (a 10-minute one rejected at High) never hides the full session it later grows into. Derived blocks keep their own rule (half of the shorter span). Medium keeps the exact-token rule, unchanged. Asymmetry on a level change: a window dismissed at Low or High can return with shifted edges once the level is back to Medium, because Medium compares exact tokens only.

Trace: at Low and High the scan emits one `autoDetect level=<level> detectorMin=<n> gateMin=<n> hrMargin=<n>` line (Test Centre, workouts) before the detector and shadow lines, so those lines are attributed to the level. At Medium no line is added; the trace is what it was before G20.

Accessibility: the Sensitivity control stacks label above control at accessibility Dynamic Type sizes, like the Duration row. The "Duration" label is localized (`String(localized:)`), and at Low and High the read-only Duration row is one combined VoiceOver element ("Duration, 20 min").

Consumers: only the Today suggestion card changes. Detection is computed per scan and never stored, so changing the level rewrites nothing; Effort, TodayDedup, G04 strength goals, `ZoneMinutesWeekCard`, the widgets and the zone minutes (G01/G29) read saved workouts or whole-day samples and change only when the user saves a suggestion. A level change re-runs the scan at once.

Parity: no Kotlin twin, excluded like G14.

## G02+G03: Unified sleep need

One pure function now states tonight's sleep need and the bedtime derived from it. The Night card and the wind-down reminder both read it, so they no longer hold different numbers for one concept. Behind an experimental switch, default off: with it off, nothing the wearer sees or receives changes (except one caption edge case, below).

Upstream files touched (every added line marked `// fork: G02`):

| File | Change |
|---|---|
| `Strand/System/WindDownNudge.swift` | +14/-3: `effectiveNeedMinutes(defaults:)` (the stored need unless the switch is on and a span is stored), `rescheduleIfEnabled()`, and the three nudge formulas (`nudgeMinuteOfDay()`, `nudgeMinuteOfDay(forWeekday:)`, `nudgeDayShift(forWeekday:)`) read `effectiveNeedMinutes()` instead of `sleepNeedMinutes` |
| `Strand/App/AppModel.swift` | +3: one `TonightSleepNeed.syncNudge(repo:)` call in `refreshAfterCompletedBackfill`, right after the re-score (`RescoreBackgroundScheduler.run`), so the reminder stores the same Effort and debt the Night card reloads with; a no-op with the switch off |
| `Strand/Screens/SmartAlarmView.swift` | +1/-1: the wind-down caption computes hours and minutes from `effectiveNeedMinutes() + leadMinutes`; same string key and format as before |
| `Strand/Screens/SettingsView.swift` | +1: `AdaptiveSleepNeedSettingsCard(repo: model.repo)` after `WorkoutMovementSettingsCard()` in `experimentalCard` |

`Packages/` is untouched. Smart Wake is untouched: its window and arming still come from the alarm list alone, and it serves only as a source of the wake time the bedtime is computed from (through `NightAlarmResolver`, as before).

New fork files: `Strand/Data/SleepNeedPlan.swift` (`SleepNeedPlan` pure function, `TonightSleepNeed` resolver, memo and switch), `Strand/Screens/AdaptiveSleepNeedSettingsCard.swift`, `StrandTests/SleepNeedPlanTests.swift`. Fork files edited: `Strand/Data/NightSummary.swift` (`Inputs.adaptive`, `plan`, `bedtime` derived from it), `Strand/Screens/NightSummaryCard.swift` (load key, 15-day read, the "Need tonight" lines), `Strand/Resources/Fork.xcstrings` (eight keys, en + it). No `project.yml` change.

Formula (`SleepNeedPlan.make`, all constants named):

| Part | Rule |
|---|---|
| Base | `SleepModel.debtNeedMin(days:)` (the personal upper-quartile need, at least 8 h, at most 9.5 h, 480 with fewer than seven nights); switch off: the stored need (480 unless set) |
| Effort share | `min(45, max(0, Effort - 40) x 0.75)` minutes, rounded; no Effort scored yet = 0 |
| Debt share | `min(60, magnitude of SleepModel.debtLedger)` minutes. The ledger already carries 0.55 of unmet need forward, windows to 14 usable nights, skips nights without data and clears a debt under 10 min |
| Need | clamp(base + Effort share + debt share, 300...660) |
| Falling-asleep margin | 15 min (adaptive only) |
| Bedtime | latest wake - (need + margin), rounded to 5-minute steps (adaptive only), and only while it is still ahead of now |

Before and after:

| | Switch off (default) | Switch on |
|---|---|---|
| Night card bedtime | latest wake - 480, as before | latest wake - stepped(need + 15) |
| Night card need line | last night against 480, as before | last night against the personal base, plus a "Need tonight" line with Base, Effort, Debt and Falling asleep beneath it |
| Wind-down reminder | wake - 480 - lead, as before | wake - stored span - lead, where the stored span is `stepped(need + 15)` |
| Card load | one 2-day read per key change, as before; the key holds only the switch and the stored need | one extra 15-day read, only when the data key moves (memoized) |
| Smart Wake | unchanged | unchanged |

Storage: two `UserDefaults` keys, `noop.fork.adaptiveSleepNeed` (Bool, default off) and `noop.fork.adaptiveSleepNeed.tonightMin` (Int, the last stored span, stepped to 5 minutes), neither in the `.noopbak` whitelist. The reminder is re-armed only when the stepped span changes, and at once when the switch is turned on or off (a request counter drops an on-flip that an off-flip overtook during the read).

Known limits:

- The reminder follows the app: the span is stored after an offload and its re-score, so a day without a sync keeps the last span. The 15-minute re-score tick (without an offload) and a re-score deferred to a background task do not update the reminder until the next offload refresh.
- With per-day wake overrides, all seven weekday triggers carry today's span.
- The reminder's wake time (`windDown.wakeMinutes` and its per-day overrides) is not the card's (the next alarm's latest time); this predates G02 and is unchanged, so the reminder and the card's bedtime can still differ by that gap. G02b closes the gap while the switch and Smart Wake are both on; with Smart Wake off the limit stands.
- With the switch on, the Night card compares last night with the personal base, while `PastNightSummaryCard` still uses the stored 480.
- The Night card reads 15 calendar days of sessions to credit naps; if the 14 usable nights span more days because of gaps, older naps are not credited and the debt can exceed the Sleep tab's.
- `SleepModel.sleepNeedMin` (the descriptive need behind the "hours vs needed" tile) is out of scope and unchanged. The personal base passes `age: nil`, as the debt surfaces do; the scoring engine passes the profile age, so the two differ only under 18.
- The `nudgeDayShift` comment still states a `raw` range of [-780, 1139]; with the span up to 675 minutes the minimum is now -795. The shift stays 0 or -1.
- The wind-down caption in `SmartAlarmView` joins hours and minutes from need + lead. With the default lead (30) the text is identical to before; with a lead of 60 minutes or more it changes even with the switch off ("8h 90m" becomes "9h 30m").
- The Effort share is a planning estimate, not a measurement: nothing validates a minutes-per-Effort mapping, so it is small, capped and behind a default-off switch. It feeds no score and no gate.

Parity: no Kotlin twin, excluded like G14, G05 and G20. Nothing in the data model or the database changes.

## Polish: heatmap labels, day workout list, unified steps tiers, experimental section, bedtime banner

Five small changes, one commit each. A corrected premise for two of them: there were no steps tiers to unify, and the bedtime banner already agreed with the reminder.

Upstream files touched (each touch is marked `// fork`, except in the catalogue; three added lines do not carry the marker on the line itself: the `.padding` continuation in `TrendsView`, the `stepsFillTarget` property in `LiquidTodayView` and the body of `nudgeLead` in `SmartAlarmView`, whose doc comment or neighbouring line is marked instead):

| File | Change |
|---|---|
| `Packages/StrandDesign/Sources/StrandDesign/YearHeatStrip.swift` | +1/-1: the weekday gutter's `Text(rowLabels[r])` becomes `Text(LocalizedStringKey(rowLabels[r]))`; a `String` variable is shown verbatim, so "Mon / Wed / Fri / Sun" never reached their existing translations |
| `Strand/Screens/TrendsView.swift` | +2/-1: the year strip gets `valueFormat:` so its tooltip reads "Charge 82%" (existing key `Charge %@%%`) instead of the package default "Recovery 82", English at any language |
| `Strand/Screens/WorkoutsView.swift` | +1/-1: the Active calories legend's "More" uses the Fork key `heatmap.legend.more` ("Di più"); the upstream "More" is translated "Altro", the menu sense |
| `Strand/Liquid/LiquidTodayView.swift` | +6/-2: `@ScopedAppStorage(ForkGoals.Keys.steps) stepsGoal`, the computed `stepsFillTarget`, and the two `fracOver(stepCount, 10000)` calls (the Steps dashboard card and the key-metric tile) now read `stepsFillTarget` |
| `Strand/Screens/SettingsView.swift` | +1/-2: `ForkExperimentalSection(repo: model.repo)` first in `experimentalCard`, replacing the two lines that placed `WorkoutMovementSettingsCard()` (G14) and `AdaptiveSleepNeedSettingsCard(...)` (G02) |
| `Strand/Screens/SmartAlarmView.swift` | +6/-1: `nudgeLead` and the "The nudge fires %lldh %lldm before this." caption read it; same key |
| `Strand/Resources/Localizable.xcstrings` | +110, additions only, no key renamed or removed: "Last 13 weeks" (9 languages), and four keys the Settings screen used without a catalogue entry, so they showed English: "Experimental · Liquid Today", "Experimental · Live Sessions", "Experimental · Blood Oxygen", "Blood Oxygen: strap estimate (WHOOP 5/MG, Oura)" (9 languages each; the i18n gate wants every focus locale for a new key) |

Fork files: new `Strand/Data/DayWorkoutList.swift`, `Strand/Screens/ForkExperimentalSection.swift`, `StrandTests/DayWorkoutListTests.swift`; edited `Strand/Screens/CalendarDaySheet.swift`, `Strand/Screens/ForkGoals.swift` (`stepsFillTarget`), `Strand/Data/SleepNeedPlan.swift` (`nudgeLeadCaption`), `Strand/Screens/WorkoutExtraTiles.swift` and `Strand/Screens/AdaptiveSleepNeedSettingsCard.swift` (the two experimental cards became rows), `Strand/Resources/Fork.xcstrings`, `StrandTests/ForkGoalsTests.swift`, `StrandTests/SleepNeedPlanTests.swift`. No `project.yml` change.

Heatmap labels: the calendar screens reached from the Trends strip were already clean. Known limit: the strip's pointer-only `.help("... · recovery N")` (Mac and iPad hover) still reads English; it sits inside the StrandDesign package and a key there would need eight more translations for a hover string. `DateFormatter()` and `Calendar.current` follow the app language, because `AppLanguage` writes `AppleLanguages` (the language applies after a restart), so the month and weekday formatters needed no change.

Day workout list: the day sheet opened from a calendar cell lists that day's workouts, oldest first, sport and duration, each row opening the workout detail. One `repo.workoutRows(days:)` read per sheet opening (from that day to now, one day of margin), kept in memory only; nothing in the refresh loop, nothing persisted. The day rule is `TodayWorkoutSummary.workouts` (a workout belongs to the day it starts on). An older day reads further back, bounded by the existing 5000-row limit per namespace. The sheet scrolls and offers a large detent.

Steps: neither Today had tiers. Classic has no bar; Liquid filled its bar against a fixed 10,000. The bar now fills against the G04 steps goal while it is on, else the same 10,000 (`ForkGoals.stepsFillTarget`: goal in 1...100,000, anything else counts as off). Classic is unchanged. With the goal off the bar is what it was.

Experimental section: Settings > Advanced > a card "Experimental" (heading with the header trait) with one sentence ("Estimates and trials: they can change, and they never feed Effort or any score.") and the two fork switches, G14 Movement and G02 adaptive sleep need, as rows. The switches, their `UserDefaults` keys (`noop.fork.workoutMovement`, `noop.fork.adaptiveSleepNeed`) and defaults are unchanged, and G02 keeps its `@State` and the `TonightSleepNeed.setEnabled` race guard. The two "Experimental · ..." title keys are gone from `Fork.xcstrings`. The upstream experimental cards (Liquid Today, Live Sessions, Blood Oxygen with its Oura / 5-MG condition, Oura all-day heart rate with its Oura condition, Sleep staging, Diagnostics) stay where they were, below the new card, with their conditions unchanged. The sentence about scores covers only the two rows inside the card; the upstream cards keep their own text. G20's auto-detection sensitivity is not experimental and stays in the Features card.

Bedtime banner: the "Tonight in bed by ..." line of the compact Night card is unchanged and already uses the G02 plan. Its figures agree with the reminder: with a 550-minute in-bed span (need plus the 15-minute falling-asleep margin) and a 07:20 wake, the banner reads 22:10 and the reminder 21:40, 30 minutes earlier because of the lead. The "6h 56m" in the banner is last night's sleep, not a need. What was wrong is the Smart Alarm caption under "Your usual wake time", which still used the stored need: `SleepNeedPlan.nudgeLeadCaption` keeps the old text exactly with the switch off (for every lead) and states need plus lead with it on. Known limit, unchanged: the banner's wake time is the next alarm's latest time, the reminder's is `windDown.wakeMinutes` (and its per-day overrides), so the two can differ by that gap; since G02b this holds only with Smart Wake off.

Known limit, from G02: with the adaptive sleep need off, the two Smart Alarm captions can say different things. `SmartAlarmView:145` ("A calm nudge ... before your usual wake time.") adds the lead to the need, while `:393` ("The nudge fires ... before this.") keeps its old form, the need's whole hours and the lead's minutes as typed. With a 90-minute lead they read "9h 30m" and "8h 90m". The rule "identical with the switch off" keeps `:393` as it was; with the switch on both state the real gap.

Parity: no Kotlin twin, nothing persisted, no data-model change.

## G02b: the evening reminder follows Smart Wake

With the adaptive switch on AND Smart Wake on, the reminder counts back from each weekday's Smart Wake maximum time, the same base the Night card and the Today banner use, instead of `windDown.wakeMinutes`. The card said "in bed by 01:40" for a 10:00 maximum while the reminder said 22:30 for the usual 07:20; both now resolve from the maximum. Smart Wake behaviour (alarm, confirmation, slots A/B) is untouched: it is only a source of the wake time.

The gate is `WindDownNudge.g02bActive`: switch on and the maxima present. With either off, every reader returns exactly what it did before: the single daily trigger (or the per-day fan-out when overrides exist), the same minutes and day shifts, the same strings and string keys. With the gate on the reminder fans out to the seven weekday triggers (the existing #1863 ids), each at its own day's maximum minus the need and the lead. A weekday without a Smart Wake alarm keeps today's base (the day's override, else `windDown.wakeMinutes`); the reminder is not dropped, so the set of scheduled notifications does not change.

Upstream files touched (every added line marked `// fork: G02b`):

| File | Change |
|---|---|
| `Strand/System/WindDownNudge.swift` | +104/-3: in-memory `smartWakeMaxima` (weekday → maximum minute, nil with Smart Wake off), `g02bActive`, the pure `nudgeWakeMinutes(weekday:adaptive:maxima:fallback:)` and its funnel `nudgeWakeMinutes(forWeekday:)` read by both `nudgeMinuteOfDay(forWeekday:)` and `nudgeDayShift(forWeekday:)`, `setSmartWakeMaxima` (re-arms only when the resolved maxima change; posts `smartWakeMaximaChanged` whenever they change), pure `nextNudge` and `nudgeReadout`; `schedule()` fans out when `hasPerDayOverrides \|\| g02bActive` |
| `StrandiOS/System/SmartWakeLiveWiring.swift` | +4: `refreshSchedule(from:)`, the one place the schedule is built, hands the active days' maxima to `setSmartWakeMaxima` |
| `Strand/Data/BehaviorStore.swift` | +1/-1: `smartWakeEnabled`'s `didSet` clears the maxima when Smart Wake turns off, on every path that switches it off (the toggle, a refused authorisation) |
| `Strand/Screens/SmartAlarmView.swift` | +40/-9: one `readout` (`WindDownNudge.nudgeReadout()`, re-read when `smartWakeMaximaChanged` bumps a state counter) feeds the "Wind down" time, "You'll be reminded around" and, when the next reminder counts back from a maximum, the figure beside it (a second `heroTime` labelled "Smart Wake max" in an `if/else`; the "Usual wake" line is untouched) and three captions from `Fork.xcstrings`; `heroTime` takes an optional `tableName` (nil = as before) |
| `Strand/Resources/Fork.xcstrings` | +48: four new keys (en source, it), none renamed |

Storage: none. The maxima live in memory and are rebuilt by every Smart Wake schedule refresh, including the one at launch; no `UserDefaults` key is added and no default changes. Tests: `StrandTests/WindDownNudgeG02bTests`.

Known limits:

- Smart Alarm's captions read the next reminder, so on a day without a Smart Wake alarm they keep today's wording while the time may belong to another weekday's base.
- The Night card still names "in bed by" for the next alarm even when it is days away (`recommendedBedtime` only checks that the time is ahead); the reminder works per weekday and does not inherit this.
- Android has no twin: out of scope.

## Polish 2: Workouts screen labels

With the app in Italian the Workouts screen still showed "All sports", "All sources" (the two filter menus) and "Select" in English. Cause: those calls are `String(localized:)` / `Text("...")` on the default table, and the keys were not in `Localizable.xcstrings`. "Select" existed only in `Fork.xcstrings`, which that call site never reads. No Swift change.

| File | Change |
|---|---|
| `Strand/Resources/Localizable.xcstrings` | +299, additions only, no key renamed or removed. 23 keys, 9 languages each (the i18n gate wants every focus locale for a new key): the filter bar ("All sports", "All sources", "Filter by sport", "Filter by source", "Clear filters", " · filtered"), the selection mode ("Select", "Finish selecting", "Select sessions to merge or delete", "Double-tap to select", "Imported history can't be merged", "Merge (%lld)", "Delete (%lld)"), the merge sheet ("Name the merged session", the sport-label sentence, "Merge"), and the VoiceOver rows ("Effort %@", "Typical effort %@", "Typical effort, no data", "no Effort recorded", "%@. Selected.", "%@. Not selected.", "%@. Imported, can't be merged.") |

Left untranslated on purpose: the pure-format keys `%@, %@, %@` (VoiceOver row) and `%@ kcal`, which have nothing to translate except `ru` ("ккал"), and a catalogue entry for one language would trip the i18n gate.

The "Last 13 weeks" heatmap (`WorkoutsView.heatmapSection`) appears between the summary tiles and the sport breakdown, only when the Workouts list has at least one session and at least one day of the last 13 weeks has `activeKcalEst` in the daily metrics (`ActivityHeatmap.isEmpty`); otherwise the whole section is hidden.

Parity: no Kotlin twin (iOS/macOS strings catalogue), nothing persisted, no data-model change.

## More > Experimental features (iOS)

The experimental switches moved out of Settings > Advanced and Automations into one More row. iOS only: the
removals sit under `#if os(iOS)` / `#if !os(iOS)`, so macOS Settings and Automations are unchanged. Storage keys
and defaults are untouched (pinned by `StrandTests/ForkExperimentalKeysTests.swift`). Fork-only files:
`StrandiOS/App/ExperimentalFeaturesView.swift`, `Strand/Screens/ForkExperimentalSection.swift` (Rhythm row).

| File | Total | Reason |
|---|---|---|
| `Strand/Screens/SettingsView.swift` | +26/-0 | `init(experimentalOnly:)`; `experimentalFeatureCards` renders the moved cards; on iOS `experimentalCard` keeps only the CSV diagnostics |
| `Strand/Screens/AutomationsView.swift` | +13/-1 | Rhythm rows only on macOS; Health insights card hidden on iOS when cycle awareness does not apply |
| `StrandiOS/App/RootTabView.swift` | +3/-1 | "Experimental features" row between Test Centre and Siri; `MoreDestination.experimentalFeatures` |

Known leftovers (left unchanged on purpose, upstream copy): `Strand/Screens/TodayCustomizationSheet.swift` says
"Requires Live Sessions to be enabled in Settings." but the switch now lives in More > Experimental features on
iOS; the Settings > Advanced subtitle still mentions "experimental probes".

## Stress calendar (iOS)

A monthly Stress calendar opened from Today's Stress card (Liquid). It reuses the fork's `CalendarMonthBuilder` for the
grid, `CalendarIndexMemo` for Sleep and Recovery, and the daily trend `StressView` charts (`StressModel.fullTrend`) for
stress, so the two screens cannot disagree. Read-only: one `stress` series read per `refreshSeq`, one workout read per
month shown, nothing persisted. macOS is unchanged: the card pushes `TabRoute.stressCard` (fork-only extension in
`StressCalendarModel.swift`), which is `.stressCalendar` on iOS and `.stress` elsewhere. Parity: no Kotlin
twin, no data-model change. Fork-only files: `Strand/Screens/StressCalendarModel.swift`,
`Strand/Screens/StressCalendarView.swift` (`#if os(iOS)`), `Strand/Screens/DayWorkoutRow.swift` (the row extracted from
`CalendarDaySheet`, now shared), `StrandTests/StressCalendarModelTests.swift`.

| File | Total | Reason |
|---|---|---|
| `Strand/App/TabRoute.swift` | +7/-0 | `case stressCalendar` and its destination (`StressCalendarView` on iOS, `StressView` on macOS) |
| `Strand/Liquid/LiquidTodayView.swift` | +1/-1 | the Stress card pushes `.stressCard` instead of `.stress`; the classic `TodayView` card is unchanged |

## GPS route on the workout detail (iOS)

Builds on upstream's route support (#524 recorder, #1205 Apple Health route import, `RouteStore` in `UserDefaults`):
adds the elevation gain, HR-zone colours, a Watch route for a NOOP session, and a switch. No data-model migration: the
altitude is one optional field on the stored point, so move, merge, evict and remove carry it. No Kotlin twin, no
entitlement, no `project.yml` change (`NSLocationWhenInUseUsageDescription` and the `location` background mode were
already there). Fork-only files: `Strand/Data/ForkRouteAnalysis.swift` (pure, also compiled on macOS),
`Strand/Data/ForkGpsRoute.swift`, `Strand/Data/Repository+ForkRoute.swift` and `Strand/Screens/ForkRouteCard.swift`
(iOS only), `StrandiOS/Resources/InfoPlist.xcstrings` (Italian text of the location prompt, the
only key), `StrandTests/ForkRouteAnalysisTests.swift`.

Backup and export: routes live in `UserDefaults`, outside the SQLite file, so a `.noopbak` does not carry them, and the
workouts CSV has no track. That stays. A route leaves the device only through the explicit GPX/FIT export and, upstream
(#2340), through the Apple Health write-back when write access is granted.

Known leftover, left unchanged on purpose: the Apple Health write-back (`HealthKitBridge.swift`, route builder) still
writes `altitude: 0` for every point, although the stored points now carry the trusted altitude.

The card loads from a real container: on a `Group` with no child its `.task` never ran and no map appeared
(`ForkEmptyGroupTaskTests`). No upstream touch: fork-only files.

`LiveActivitiesNotice` had the same defect. It must take no space while hidden, so it watches the setting from a
`@StateObject` instead of a container. The start pin has its own key, "Route start". Both: fork-only files.

| File | Total | Reason |
|---|---|---|
| `Strand/App/GpsWorkoutRecorder.swift` | +9/-2 | `altitudeM` on `RawFix` and `WorkoutRoutePoint`, filled from the CoreLocation fix |
| `StrandiOS/Health/HealthKitBridge.swift` | +3/-1 | the same field, filled from the imported Watch route |
| `Strand/Data/WorkoutSource.swift` | +1/-1 | `overlapsInTime` no longer `private`: the Watch lookup uses the dedup's own "same activity" rule |
| `Strand/App/AppModel.swift` | +2/-2 | `ForkGpsRoute.shouldRecord` gates the recorder in `startWorkout` and `rehydrateActiveWorkout` |
| `Strand/Screens/WorkoutDetailView.swift` | +5/-1 | on iOS `ForkRouteCard(row:)` replaces `routeCard` (macOS keeps it); upstream's `route` state and `load()` read stay, unused on iOS |

## iPhone Duo: readable width, single window

Wide screens (iPhone Duo inner display, iPad) get a centred readable column of at most
`NoopMetrics.readableContentWidth` (600 pt). `RootTabView` measures each tab stack's usable width (its width minus
the horizontal safe-area insets, so the Duo's vertical tab rail stays out of the figure) and applies ONE unconditional
`.contentMargins(.horizontal, inset, for: .scrollContent)` per stack. The inset is `0` at or below 600 pt, so there is
no width branch and no view-identity change (#519/#198). Backgrounds and the Liquid sky are not scroll content and stay
full-bleed. `safeAreaPadding` was tried first and had no effect on the scroll content. The width cap is
`NoopMetrics.readableContentInset(containerWidth:)`, covered by `ReadableContentInsetTests` in StrandDesign.

| File | Total | Reason |
|---|---|---|
| `StrandiOS/App/RootTabView.swift` | +60/-13 | (this change +19/-0) `widthProbe` + `readableInset`; `.contentMargins` on the `tab(...)` and `moreTab(...)` stacks |
| `Packages/StrandDesign/Sources/StrandDesign/Components.swift` | +23/-0 | (this change +6/-0) `NoopMetrics.readableContentWidth` and `readableContentInset(containerWidth:)` |

Single window: `StrandiOS/Resources/Info.plist` declares no `UIApplicationSceneManifest`, so
`UIApplicationSupportsMultipleScenes` defaults to NO. The scene is created through
`HomeScreenQuickActionAppDelegate.application(_:configurationForConnecting:options:)`
(`StrandiOS/System/HomeScreenQuickActions.swift`). No `openWindow`, `requestSceneSessionActivation`,
`UISceneSessionActivationRequest` or `handlesExternalEvents` in `Strand/`, `StrandiOS/` or `StrandiOSShared/`, and the
built `NOOP.app/Info.plist` has no scene keys. `project.yml` is unchanged.

Measured (simulator, iOS 27.3): the Duo inner display is a 951×669 pt landscape window with the tab rail trailing
(84 pt) and a 34 pt bottom inset, so 867 pt are usable; the outer display is 466 pt wide, 382 beside the rail.
`proxy.size` already excludes those insets, so `readableInset` subtracts them twice and the column of the other tabs
comes out wider than 600 pt on the Duo (783 pt measured width). Left as is on purpose.

Liquid Today in two columns: at 730 pt or more of `proxy.size.width` (`NoopMetrics.twoColumnInset`, content capped at
960 pt) the sections sit in `ForkTwoColumnLayout`, otherwise in the same `VStackLayout` as before. Both are one
`AnyLayout` around the single `ForEach(sectionOrder)`, meant to keep every card's identity across a fold (not yet
observed: no shape change of a running app could be driven from the command line). The left column holds
the health and active-workout banners, the rings, the Night card, the live-session row, Synthesis, glucose, Heart Rate,
Your Cards and the hosted Sleep and heart-rate-zone cards; everything else goes right (Data Sources last), in the saved
order, with no height balancing. Fork-only file: `Strand/Screens/ForkTwoColumnLayout.swift`.

The gutter sits on the hinge. `RootTabView.hingeSpan` reads the vertical `.division` reserved region (iOS 27.1+,
inactive ones included, since a flat Duo reports none otherwise) from the Today tab's probe;
`NoopMetrics.twoColumnGutter` centres a gutter of at least `sectionGap` on it, so the columns differ in width. Below
iOS 27.1 the middle of the window is used, and only beside a side rail. No hinge region (iPad): equal columns as before.
The wordmark centres over the left column. A window under 730 pt stays one column even if the hinge crosses it.

| File | Reason |
|---|---|
| `Strand/Liquid/LiquidTodayView.swift` | `sectionsLayout` (banners and Data Sources inside), left-column marks, hosted cards as direct layout children, wordmark width, Today's own `.contentMargins` |
| `Strand/Screens/TodayFeatureStackView.swift` | left-column marks on the Night cards |
| `StrandiOS/App/RootTabView.swift` | `todayColumns` into the environment |
| `Packages/StrandDesign/Sources/StrandDesign/Components.swift` | `twoColumnMinWidth`, `twoColumnMaxWidth`, `twoColumnInset` |

Not verified, to check on the device:
- A real fold/unfold while the app runs.
- Nested `ScrollView`s inheriting the margin: not reproduced on the open Duo with the Trends year strip. The Coach
  transcript (needs an API key), BreathingView, FullDayChartView and JournalLogCard were not looked at.
- Sheets presented from `RootTabView` itself (quick actions, Devices, pillars) are not covered; sheets presented from
  inside a tab screen may inherit the margin.
- Fixed elements outside the scroll (for example the Coach composer) stay full-width.
- Tabs other than Today, the pushed screens (Workouts, Calendar, route map) and a second window from Split View or the dock.

## Test tooling

| File | Total | Reason |
|---|---|---|
| `Tools/i18n_audit.py` | +25/-2 | `scan_ios` reads `Strand/Resources/Fork.xcstrings` for literals whose call names `tableName:`/`table: "Fork"` (existence only: that catalogue is en + it by design) and no longer reports the `"Fork"` table value as copy. Self-check: `Tools/test_i18n_fork_table.py` (fork-only). |

## Energy battery (Experimental, off by default)

Fork-only files (no merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/EnergyBank.swift`
(+ `EnergyBankTests.swift`), `Strand/Data/ForkEnergyBankDay.swift`, `Strand/Screens/ForkEnergyBankCard.swift`,
`StrandTests/ForkEnergyBankDayTests.swift`. Texts live in `Strand/Resources/Fork.xcstrings` (en + it).

| File | Total | Reason |
|---|---|---|
| `Strand/Screens/HostedCards.swift` | +13/-1 | `HostedCard.energyBank` (`fork.energyBank`, fork-only like `trendZoneMinutes`; Android drops it on restore); `canonicalOrder` hides it from Customize while its switch is off |
| `Strand/Liquid/LiquidTodayView.swift` | +1/-0 | draw `ForkEnergyBankCard` for the new case |
| `Strand/Screens/TodayView.swift` | +1/-0 | same, classic Today and macOS |
| `Strand/Screens/ForkExperimentalSection.swift` | +24/-0 | the switch (`fork.energyBank.enabled`) |
| `StrandTests/HostedCardPrefsTests.swift` | +4/-1 | `energyBank` opens a sheet, so `route == nil` like `trendZoneMinutes` |

## Accumulated stress (experimental, default off)

Fork-only files (no merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/CumulativeStress.swift`
(+ `CumulativeStressTests.swift`), `Strand/Screens/ForkCumulativeStressSection.swift`. Texts live in
`Strand/Resources/Fork.xcstrings` (en + it). No Today card, nothing stored, no Android twin.

| File | Total | Reason |
|---|---|---|
| `Strand/Screens/StressView.swift` | +4/-0 | `ForkCumulativeStressSection` after the trend section, `#if os(macOS)` only (iOS shows it in the Stress calendar) |

## Monthly report and personal records (experimental, default off)

One calendar month against the previous one, plus seven records. Opened from a Trends row that draws nothing while the
switch (`noop.fork.monthlyReport`, Bool, default off, not in the `.noopbak` whitelist) is off. Read-only: no write,
notification, timer or background work. The screen opens on the current month, or on the previous one on the 1st (no
complete day yet). No PDF (the existing report is tied to `RangeReport`, and exporting writes a temp file). No Kotlin twin.

Fork-only files (no merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/MonthlyReport.swift`
(+ `MonthlyReportTests.swift`), `Strand/Data/MonthlyReportData.swift` (+ `StrandTests/MonthlyReportDataTests.swift`),
`Strand/Screens/MonthlyReportView.swift` (screen, Trends row, switch row). Texts live in `Strand/Resources/Fork.xcstrings` (en + it).

| File | Total | Reason |
|---|---|---|
| `Strand/App/TabRoute.swift` | +3/-0 | `case monthlyReport` and its destination |
| `Strand/Screens/TrendsView.swift` | +1/-0 | `MonthlyReportEntryRow()` after the export row |
| `Strand/Screens/ForkExperimentalSection.swift` (fork) | +2/-0 | `MonthlyReportSwitchRow()` |
| `StrandTests/ForkExperimentalKeysTests.swift` (fork) | +1/-0 | pins the switch key |

Rules (all thresholds are named constants in `MonthlyReportEngine.Limits`, tested):

- Current month ends yesterday and is labelled partial; the previous month is cut to the same days (31 Mar against 1-28/29 Feb). A past month is whole against whole.
- A side with fewer than 7 days of data gives no verdict. A missing metric is "no data", never zero, and nothing is filled.
- Data comes from `repo.days` already loaded (no refresh), `TrendsReportData.metricMaps` for the five scores (same numbers as the PDF), steps through `ForkGoals.steps` with no estimate (0 steps is absent), zone 4-5 minutes from the weekly card's cache with the current zone fingerprint (about 35 days back), workouts from `repo.workoutRows()` (already de-duplicated across sources).
- Records are "since the first day NOOP has data": highest HRV and lowest resting HR (night of at least 3 h, plausible range), most steps (today excluded, 100,000 cap), longest workout (up to 6 h), longest distance (`distanceM`, up to 300 km and 60 km/h average), longest streak of days with a Charge score (same rule as the Settings Streak card), longest streak of days with a workout. A record needs 30 qualifying days, or 5 sessions for the workout ones; below that the screen says the history is too short. No outlier rejection, because it would delete the extremes. Ties go to the earliest day.

## Alertness forecast (experimental, default off)

A curve from today's wake to bedtime with peak and slow windows, under the body-clock dial in Sleep (iOS and macOS). Switch
`noop.fork.alertness` (Bool, default off, not in the `.noopbak` whitelist). Read-only: no write, notification, timer or
background work. No Today card. **No Kotlin twin: Android is out of scope for this feature (a deliberate exception to the
parity contract).** Our own estimate, not a medical or safety measure.

Model: three-process model of alertness, Ingre et al. 2014, PLoS ONE 9(10): e108679, eq. 1.1-1.9 (constants and equation numbers
next to each one in `AlertnessForecast.swift`). Our own assumptions, also marked in that file: the circadian phase is the
temperature minimum + 12.3 h, sleep inertia applies after naps too, a peak is within 0.5 of the day's highest value, and the
sleep history restarts after a gap of more than 20 h. A slow stretch is a predicted KSS of 5 or more (eq. 1.9).
Where the body clock cannot be read (`.unreadable` or no fit) the minimum is put 1.5 h after the usual midsleep and the card
says so; with neither, the card says there is no estimate. The bedtime that ends the curve is the Night card's (`SleepNeedPlan`
over the same alarms).

Known limits: one time-zone offset for the whole day (a clock change inside the day is not modelled), and a time-zone change
cannot be detected (`TimeZone.current` is one zone), so the first days after travel rest on a body clock fitted in the old zone.

Fork-only files (no merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/AlertnessForecast.swift`
(+ `AlertnessForecastTests.swift`), `Strand/Data/ForkAlertnessDay.swift` (+ `StrandTests/ForkAlertnessDayTests.swift`),
`Strand/Screens/ForkAlertnessCard.swift`. Texts live in `Strand/Resources/Fork.xcstrings` (en + it).

| File | Total | Reason |
|---|---|---|
| `Strand/Screens/SleepView.swift` | +1/-1 | `ForkAlertnessSection()` after the dial in the `.bodyClock` slot |
| `Strand/Screens/ForkExperimentalSection.swift` (fork) | +22/-0 | `AlertnessSwitchRow` |
| `StrandTests/ForkExperimentalKeysTests.swift` (fork) | +1/-0 | pins the switch key |

## Orthostatic test (experimental, default off)

A guided test in Live (iOS and macOS): 2 minutes lying, a cue, 3 minutes standing, from the strap's live R-R stream.
Switch `noop.fork.orthostatic` (Bool, default off, not in the `.noopbak` whitelist). Results: mean heart rate lying and
standing, their difference, RMSSD lying and standing. Stored under source `fork-orthostatic`, keys `ortho_hr_lying`,
`ortho_hr_standing`, `ortho_hr_delta`, `ortho_rmssd_lying`, `ortho_rmssd_standing`, one test per day (upsert). **No Kotlin
twin: Android is out of scope for this feature (a deliberate exception to the parity contract).** Our own estimate, not a
medical measure, no clinical threshold.

Sources: Polar "Orthostatic Test" white paper (18 Jan 2024), Table 1 and section 3, and the Polar Vantage V3 manual, both
read in full; Borst et al. 1982, Am J Physiol 243:H676-81, Ewing et al. 1978, Br Med J 1:145-147, and Munoz et al. 2015,
PLoS ONE 10:e0138921, abstracts only. Windows (ms since start): lying 60-120 s (Polar), standing 180-300 s, the transition
120-180 s is never used. Cleaning and gates are the spot-HRV ones (`HRVAnalyzer`: range, Malik 20%, `minBeats`,
`defaultSpotMaxRejectedFraction`, `spotCaptureOverCounted`).

Not computed on purpose: the peak heart rate after standing and the 30:15 ratio. Polar states that optical beat-to-beat
intervals cannot reliably follow the beats right after a postural change, and a WHOOP 5.0 R-R comes from the PPG. A single
shortest interval in that window is exactly where a movement artifact would become "the peak".

Our own choices, not the sources': standing window 60-180 s after standing (Polar 60-120 s); a window is refused when a
packet gap exceeds 5 s (window edges included) or the clean beats cover under 65% of it; history of 28 days (Polar's RMSSD
baseline also spans 28 days); the comparison shows from the 7th test, today counted but left out of the mean (Polar leaves
the new value out from the 7th test on). The whole test ends with no number when the strap disconnects, the app goes to the
background, the user cancels or the sheet closes. The stand cue is the acknowledged strap buzz `buzzStrapOnce()` (#921), a
phone haptic and a VoiceOver announcement.

Known limits: the sources are not clinical validation of a PPG-derived R-R; standing RMSSD is the weakest figure kept; the
source id `fork-orthostatic` is not in the Metric Explorer or the CSV sidecar (like `manual-hrv`); the strap buzz and the
background rule need a real strap and phone to be checked.

Fork-only files (no merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/OrthostaticTest.swift`
(+ `OrthostaticTestTests.swift`), `Strand/Screens/ForkOrthostaticView.swift`. Texts live in `Strand/Resources/Fork.xcstrings` (en + it).

| File | Total | Reason |
|---|---|---|
| `Strand/Screens/LiveView.swift` | +1/-0 | `ForkOrthostaticEntry(...)` after the Session card |
| `Strand/Screens/ForkExperimentalSection.swift` (fork) | +24/-0 | `OrthostaticSwitchRow` |
| `StrandTests/ForkExperimentalKeysTests.swift` (fork) | +1/-0 | pins the switch key |

## Session 12: iOS polish

Upstream hooks are marked `// fork`. New strings live in `Fork.xcstrings`; the upstream catalog is not edited.

| Point | Upstream file | Lines touched | Reason |
|---|---|---|---|
| A1 | `Strand/AI/AICoach.swift` | +8/-6 | suggestion chips through `ForkCoachChips` (fork-only), localized "Today's brief" prefix |
| A1 | `Strand/Screens/SleepDebtLedgerCard.swift`, `SleepView.swift`, `StagesCard.swift` | +3/-3 each | debt advice and stage caption read from the `Fork` table |
| A1 | `Strand/Screens/SettingsView.swift` | +5/-5 | experimental blurbs and the SpO2 note read from the `Fork` table |
| A1 | `StrandiOS/App/RootTabView.swift` | +2/-2 | More section headers localized; `title` stays the persisted key |
| A2 | `Strand/Screens/TrendsView.swift` | +5/-1 | the range-means card is titled as such and names its window (`ForkPeriodCaption`, fork-only) |
| A3 | `Packages/StrandAnalytics/Sources/StrandAnalytics/WeeklyDigest.swift` | +1/-1 | no percentage off a small base (`ForkPercentBase.swift`, fork-only; the Android twin keeps the percentage) |
| A3 | `Strand/Screens/WeeklyDigestView.swift` | +12/-1 | chip, row and VoiceOver show the two values instead (`ForkSmallBaseText`, fork-only) |
| A4 | `Strand/Screens/SleepView.swift` | +17/-10 | sleep-mark buttons stack when the labels do not fit side by side |
| A5 | none | fork only | "now" line, band legend and spoken windows in `ForkAlertnessCard` |
| A6 | `Strand/Screens/TrendsView.swift` | +1/-1 | monthly report row moved above the range selector |
| B1 | none | fork only | waiting states now say how many days or tests are missing (stress, monthly report, orthostatic) |
| B2 | `Strand/Screens/SleepView.swift` | +15/-0 | longest stretch without waking under the stage chart (`ForkSleepStretch`, fork-only); cycles deliberately not shown |
| B3 | `Strand/Screens/MetricExplorerView.swift` | +4/-0 | normal-range card for HRV, resting HR and respiration (`ForkNormalRangeCard`, fork-only) |

## Session 13: iOS polish 2

Italian defects seen on the phone. Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in
`StrandTests/ForkPolish2Tests.swift`.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | none | fork only: the "Now" label of `ForkAlertnessCard` stays inside the plot |
| 2 | `Strand/Screens/LiveView.swift`, `Packages/StrandDesign/Sources/StrandDesign/NoopButton.swift` | Live buttons stack when a label would truncate; opt-in `wraps` on `NoopButton` (default off) |
| 3 | `TrendsView`, `CompareView`, `AppleHealthView`, `IntelligenceView`, `XiaomiBandView`, `MetricExplorerView`, `StrandDesign/Components.swift` | range labels "W" and "ALL" from the `Fork` table; equal-width segments may shrink their text |
| 4 | `Strand/Screens/SleepDebtLedgerCard.swift` | whole "need met" sentences (`Data/ForkText.swift`, fork-only) |
| 5 | `Data/JournalCatalog.swift`, `JournalLogCard`, `InsightsView`, `InsightsHubView` | catalog questions translated for display only; the stored question is unchanged |
| 6 | `InsightsView`, `WorkoutsView` | activity cost sentence, tiles and "building" wording from the `Fork` table; the package sentence is unchanged |
| 7 | `Strand/Screens/InsightsView.swift` | metric relationship sentence from whole phrases; `strengthWord` removed |
| 8 | `NightDetailCard`, `AsleepDurationCard` | decimals with the language's separator |
| 9 | `Strand/AI/AICoach.swift` | Italian score names appended to the system prompt at send time (`AI/ForkCoachLanguage.swift`, fork-only) |
| 10 | `InsightsView`, `InsightsHubView` | behaviour effect and dose-response sentences and lead/lag chip from the `Fork` table; the package sentences are unchanged |
| 11 | `Strand/Screens/CompareView.swift` | pair sentences from whole phrases; `strengthWord`, `directionWord` removed |
| 12 | `HealthView`, `VitalSignsSummary` | respiration with the language's decimal separator |

## Session 14: iOS polish 3

Italian defects seen on the phone. Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in
`StrandTests/ForkPolish3Tests.swift`.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `StrandDesign/Components.swift`, `Strand/Screens/InsightsView.swift` | opt-in `wraps` on `StatTile` (default off); activity cost tiles in equal-height rows, one column at accessibility sizes |
| 2 | `InsightsView`, `InsightsHubView` | whole heading per outcome (`ForkText`); experiment lines no longer lowercase or misgender the score |
| 3 | `InsightsView`, `InsightsHubView` | whole "not enough overlap" sentence per outcome |
| 4 | `InsightsView`, `InsightsHubView` | "RHR" from the `Fork` table; outcome selectors adapt to the width instead of truncating |
| 5 | `Strand/Screens/InsightsHubView.swift` | dose-response overline in plain words instead of "prior-shrunk" |
| 6 | `Strand/Screens/InsightsHubView.swift` | dose card sentences and tiles whole per behaviour (`ForkText`); caffeine names its time slot |
| 7 | `InsightsView`, `InsightsHubView` | effect cards (delta, "d =", VoiceOver) and dose values with the language's decimal separator |
| 8 | `Strand/Screens/JournalLogCard.swift` | VoiceOver group header in whole localized phrases |
| 9 | `NightDetailCard`, `ConsistencyCard`, `HoursVsNeededCard`, `StagesVsTypicalCard`, `AsleepDurationCard`, `TrendsView`, `MetricExplorerView`, `InsightsView`, `InsightsHubView`, `BreathingView` | a change shown as zero has no sign (`ForkText.sign`) |
| 10 | none | fork only: the Coach's Italian glossary asks for the decimal comma |
| 11 | `Data/MetricCatalog.swift`, `MetricExplorerView`, `CompareView` | category, units and HR zone titles translated for display only (stored keys, `unit` and `category` unchanged); titles no longer lowercased |
| 12 | `MetricExplorerView`, `CompareView`, `LabBookView` | decimal separator of the language where figures are shown (`ForkText.localizedDecimal`); `MetricDescriptor.format` itself is unchanged |

## Session 15: iOS polish 4

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish4Tests.swift`.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/Screens/LiveView.swift` | "FULL BOND", "Bonded · streaming" and "Paired · idle" read from the `Fork` table (pairing wording, strap's gender); pill and badge stack when they don't fit one row |
| 2 | `StrandDesign/Components.swift`, `Strand/Screens/InsightsView.swift` | opt-in `reservedCaption` on `StatTile` (default nil): activity cost tiles reserve each other's caption height |
| 3 | none | fork only: "bevande" instead of "drink" on the dose-response card |
| 4 | `Strand/Screens/MetricExplorerView.swift` | loading line without an article (`ForkText.loading`) |

## Session 16: ghost run

Live comparison with an earlier run at the same distance (iPhone GPS only, off by default). Fork-only files (no
merge conflict possible): `Packages/StrandAnalytics/Sources/StrandAnalytics/ForkGhostRun.swift` (+ tests),
`Strand/Data/ForkGhostReference.swift` (+ `StrandTests/ForkGhostReferenceTests.swift`),
`Strand/Screens/ForkGhostRunViews.swift`. Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`. The
idea is from OpenStrap; no code was copied.

| Upstream file | Reason |
|---|---|
| `Strand/App/GpsWorkoutRecorder.swift` | `ghostClock` (first to last accepted fix, pauses out) and `locationDenied` |
| `Strand/App/AppModel.swift` | the chosen reference is bound to the workout at start and cleared at end or discard |
| `Strand/Screens/WorkoutSelectionScreen.swift` | "Reference run" row on live starts, when the switch is on |
| `Strand/Screens/LiveWorkoutView.swift` | the ghost card under TIME, only with a chosen reference |

## Session 17: iOS polish 5

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish5Tests.swift`.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/Screens/LiveView.swift` | header stats in two columns on a narrow screen (one at large text); whole words and device name |
| 2 | `Strand/Screens/LiveView.swift` | on iOS the R-R, Frame and Event tiles stack at full width and wrap; a code breaks after "_" |
| 3 | `LiveView`, `SettingsView`, `DevicesView`, `OnboardingWizard`, `AddDeviceWizard`, `DataSourcesView`, `BreathingView` | pairing sentences read from the `Fork` table so Italian always says "abbinata/abbina"; the Settings strap pill is translated at the display site |
| 4 | `Strand/Data/MetricCatalog.swift` | the two "Restorative Sleep" metrics have distinct names (share, time) |

## Session 18: live RMSSD

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish6Tests.swift` and `LiveConsoleReadoutTests.swift`.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/BLE/LiveState.swift`, `Strand/Screens/LiveView.swift`, `StrandTests/LiveConsoleReadoutTests.swift` | the two live RMSSD readouts share one cleaned, gap-aware figure; "—" under 8 clean beats |
| 2 | `Strand/Screens/LiveView.swift` | Signal Trust titles on their own row and whole; the column floor follows text size; equal tile heights in a row |
| 3 | `Strand/Screens/LiveView.swift` | "Encrypted" on the Connection tile read from the `Fork` table ("Cifrata") |

## Session 19: R-R artifacts

Upstream hooks are marked `// fork`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/Screens/BreathingView.swift`, `Strand/BLE/LiveState.swift`, `StrandTests/LiveConsoleReadoutTests.swift` | Breathe shares the cleaned, gap-aware RMSSD; "—" on too few beats; no outcome under 20 readings |
| 2 | `Strand/Screens/HRVSnapshotView.swift`, `StrandTests/HRVSnapshotViewTests.swift` | the running figure of the 60 s reading passes the final filter and gates; "—" until then |
| 3 | `Packages/StrandAnalytics` (`StressOnsetDetector`, `ResonanceEngine` and their tests), `Strand/App/AppModel.swift`, `Strand/Screens/BiofeedbackController.swift` | stress check-in and resonance RMSSD skip differences across dropped beats; callers pass every interval; thresholds unchanged |

## Session 20: duplicate R-R and Automations strings

Upstream hooks are marked `// fork`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/BLE/LiveState.swift`, `Strand/BLE/BLEManager.swift`, `Strand/BLE/FrameRouter.swift` | live WHOOP R-R from one transport at a time (0x2A37, then type 40, then type 43); test in `StrandTests/ForkRRSourceTests.swift` |
| 2 | `Strand/Screens/AutomationsView.swift` | 13 untranslated strings read from the `Fork` table; test in `StrandTests/ForkPolish7Tests.swift` |

## Session 21: UI residues

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish8Tests.swift`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `WorkoutCatalog`, `WorkoutSource`, `LiquidTodayView`, `InsightsView`, `ManualWorkoutSheet`, `MonthlyReportView`, `TodayView`, `WorkoutDetailView`, `WorkoutSelectionScreen`, `WorkoutsView` | sport names drawn in the app language (stored values unchanged); search matches either name |
| 2 | `WorkoutDetailView`, `WorkoutsView`, `FullDayChartView`, `XiaomiBandView`, `VitalSignsSummary`, `LabBookView`, `AppleHealthView`, `HydrationView` | visible dates use the app-language locale instead of a fixed English one |
| 3 | `WorkoutDetailView`, `WorkoutsView`, `WorkoutExtraTiles`, `TodayWorkoutSummaryCard`, `LiveWorkoutView`, `LiveView`, `TodayView`, `LiquidTodayView`, `TrendsView`, `WeeklyDigestView`, `IntelligenceView`, `HostedTrendCard`, `MonthlyReportView`, `XiaomiBandView` | Effort and distance drawn with the language's decimal separator (`UnitFormatter` unchanged); "strap", "phone", "of 21", "Needs strap HR" read from the `Fork` table |
| 4 | `HRVSnapshotView` | the spot reading caveat is translated at the display site (the package keeps its English) |
| 5 | `HRVSnapshotView` | the four reading tiles sit in two columns, and units and labels never wrap |
| 6 | `ManualWorkoutSheet`, `WorkoutSource` | numbers accept a comma or a point (`LiftFormat.number`); saving an untouched edit keeps the stored kcal, distance and duration |
| 7 | `MarkerEditorView`, `CaffeineLogCard` | lab values and caffeine amounts accept a comma; a caffeine amount that is not a number is said so and not logged |
| 8 | `WeeklyDigestView` | the sleep steadiness line has a localized decimal and its wording is read from the `Fork` table |
| 9 | `StrandiOSWidgets/NOOPWidget.swift` | the 0–21 Effort is drawn with the device's decimal separator (`ForkDecimal`) |

## Session 22: UI residues 2

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings` / `ForkWidgets.xcstrings`; tests in `StrandTests/ForkPolish9Tests.swift`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/Screens/WorkoutsView.swift` | the Effort headline is one whole sentence per range (agreement in Italian); `heroWord` removed |
| 2 | `Strand/Screens/WorkoutsView.swift` | iPhone session rows wrap instead of truncating: name, date and time, metrics, source badge under the text |
| 3 | `Strand/Screens/WorkoutDetailView.swift` | the heart-rate chart footer says "Minima", not the level word "Bassa" |
| 4 | `Strand/Screens/LabBookView.swift` | the CSV import button, its VoiceOver label and errors, and "Choose a signal" read from the `Fork` table |
| 5 | `Strand/Screens/LabBookView.swift`, `Strand/Screens/MarkerEditorView.swift`, `Packages/StrandImport/.../LabMarkerCsvImport.swift` | catalog marker names shown in the app language (stored keys unchanged); search matches either name; names wrap; correlation sentence without gender; CSV accepts the Italian names |
| 6 | `Strand/Screens/CaffeineLogCard.swift` | "Assunta" instead of "Fatto"; label and pills re-flow instead of squeezing |
| 7 | `StrandiOSWidgets/NOOPWidget.swift` | every visible and spoken string, and the gallery description, read from `ForkWidgets` (keeps #1715's rule); large-widget captions never wrap |
| 8 | `StrandiOSWidgets/NOOPLiveActivity.swift` | "Carica" and "Sforzo" on the Lock Screen and in the Dynamic Island; the live HR column scales before truncating |
| 9 | `Strand/Screens/TrendsView.swift` | the Charge card footer says "Minima", as the workout chart does |
| 10 | `Strand/Screens/WorkoutsView.swift`, `Strand/Screens/WorkoutStartControl.swift` | the start and add workout buttons stack when they don't fit side by side, and wrap instead of truncating |

## Session 23: widget and residues

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish10Tests.swift`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `StrandiOS/Widgets/WidgetPublish.swift`, `Strand/App/AppModel.swift` | no widget publish before the repository has loaded (it blanked every score); the resumed re-score loads first |
| 2 | `Strand/Screens/WorkoutSelectionScreen.swift` | picker title, subtitle, search prompt and category labels read from `Fork`; the ghost run note no longer says "Running" in Italian (catalog only) |
| 3 | `Strand/Screens/LiveWorkoutView.swift` | the live bar has one background (no glass circles), 48pt controls, and the timer takes the free width |
| 4 | `Strand/Screens/LiveWorkoutView.swift` | "Sforzo in accumulo" under the live Effort figure |
| 5 | `Strand/Screens/MarkerEditorView.swift` | the reference range placeholder read from `Fork`, with a decimal comma in Italian |
| 6 | `Strand/Screens/LabBookView.swift`, `Strand/Screens/MarkerEditorView.swift` | marker values (list, history, chart, trend sentence) and the unit conversion factor use the language decimal separator |
| 7 | `Strand/Screens/LabBookView.swift` | "ultima lettura", not "ultima assunzione", under each marker |
| 8 | `Strand/Screens/SettingsView.swift` | Weight, step calibration and its sheet use the language decimal separator; the step help text says "1,0" |
| 9 | `Strand/Screens/SettingsView.swift` | Advanced subtitle, HRV card text and the two oversize backup messages read from `Fork` |

## Session 24: settings labels

Upstream hooks are marked `// fork`; strings live in `Fork.xcstrings`; tests in `StrandTests/ForkPolish10Tests.swift`. The Android twins are intentionally unchanged.

| Point | Upstream file | Reason |
|---|---|---|
| 1 | `Strand/Data/Units.swift`, `Strand/Screens/SettingsView.swift` | trend chart options and their VoiceOver label read from `Fork` (stored values unchanged) |
| 2 | `Strand/Screens/SettingsView.swift` | the three backup buttons stack when they don't fit side by side, and wrap instead of truncating |
| 3 | `Strand/Screens/SettingsView.swift` | the raw sensor export button wraps instead of truncating |

## Glucose chart cursor

Holding a glucose chart and dragging reads one real reading (`GlucoseChart`, fork-only). The hold is a UIKit
long press: a SwiftUI long-press-then-drag stopped the page scrolling from the chart.

| Upstream file | Reason |
|---|---|
| `Strand/Liquid/LiquidTodayView.swift` | +1: the day swipe is ignored while a chart is being read (its gesture is simultaneous). The classic `TodayView` needed no change |

## Heart-rate zone totals

| Upstream file | Reason |
|---|---|
| `Strand/Screens/WorkoutDetailView.swift` | the "in zone" header and the per-zone minutes come from `TodayWorkoutSummary.wholeMinutes`, so they add up ("4m in zone" over a "3m" Z1) |

## Italian residues: Today

Upstream hooks are marked `// fork`; tests in `StrandTests/ForkPolish11Tests.swift`. The Android twins are intentionally unchanged.

| Upstream file | Reason |
|---|---|
| `Strand/Liquid/LiquidTodayView.swift`, `Strand/Screens/TodayView.swift` | weight, skin temperature and hydration use the language decimal separator (formatters unchanged) |
| `Strand/Liquid/LiquidPrimitives.swift` | the one-decimal Effort in the hero ring uses the language decimal separator |
| `Strand/Liquid/LiquidTodayView.swift` | the Last workouts count reads the plural `%lld workouts` from `Fork` ("0 total" stayed English) |
