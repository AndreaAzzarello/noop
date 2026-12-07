import Foundation
#if canImport(UIKit)
import UIKit
#endif

// fork-perf: TEMP — energy audit counters. Remove with `git revert` of the "perf(temp): energy counters" commit.

/// Per-hour counts and durations of the work that can wake the phone or write to Apple Health.
///
/// Counts and milliseconds only. The closed `Counter` set below is the whole vocabulary, so a health value,
/// a timestamp of a sample or an identifier cannot reach the file by construction.
///
/// Kept in `Strand/System` (shared target) so `StrandTests` can reach it; the callers are in both targets.
final class ForkEnergyCounters: @unchecked Sendable {

    enum Counter: String, CaseIterable, Codable {
        case offloadCompleted, bleReconnect
        case hkObserverWake, hkObserverEmptyWake, hkObserverCoalesced
        // fork-perf: TEMP: observer wakes skipped because they followed our own write to the same type.
        case hkObserverSelfWakeSkipped
        case hkSync, hkSyncMs
        case writeBack, writeBackMs
        case hkVitalsWritten, hkVitalsDeleted
        case hkSleepWritten, hkSleepDeleted
        case hkHeartRateWritten, hkHeartRateDeleted
        case hkWorkoutsWritten, hkWorkoutsDeleted
        case ledgerSkippedKeys, ledgerRewrittenKeys, ledgerFullRewrite, ledgerInvalidated
        case hkDeleteFailed, hkSaveFailed
        case fgSyncRun, fgSyncSkipped
        case bgHealthWriteback, bgCoachBrief, bgDebugExport, bgRescore, bgStaleBattery
        case watchPush, widgetReload
        case watchContextReceived, watchContextDuplicate, watchComplicationReload
        case watchWorkoutStart, watchWorkoutEnd, watchWorkoutRecovered
        case watchHrQueryStart, watchHrQueryStop, watchAppLaunch
        // Process CPU milliseconds (user + system) spent while a phase ran. Concurrent work of other phases is
        // included, so a phase reads as an upper bound; cpuProcessMs is the sampled total, and what the phases do
        // not add up to is the rest (BLE streaming, UI, system frameworks).
        case cpuProcessMs, cpuOffloadMs, cpuRefreshMs, cpuRescoreMs, cpuWriteBackMs, cpuWidgetMs
        // The post-offload window (`cpuOffloadMs`) split by step, in the order they run: the 120-day refresh, the "anything
        // unscored?" question, the re-score (or its deferral), the V5 signals, the widget publish and the Health write-back.
        // Same process-CPU meaning as above, so each reads as an upper bound; the six add up to cpuOffloadMs, less the
        // few lines between the steps.
        case offRefreshMs, offUnscoredMs, offRescoreMs, offV5Ms, offWidgetMs, offWriteBackMs
        // Where the process CPU went, by thread (sampled with cpuProcessMs): main thread, threads whose name says
        // "cooperative" (workers), other GCD root-queue threads, other named threads, unnamed threads, and threads that ended between two samples.
        // They add up to cpuProcessMs, so the part the phases above do not explain is read off these.
        case cpuThrMainMs, cpuThrWorkersMs, cpuThrDispatchMs, cpuThrNamedMs, cpuThrUnnamedMs, cpuThrExitedMs
        // The same sample read against the REAL main thread (the mach port captured on the main thread itself), not
        // "the first thread of task_threads": its CPU, the samples where the first thread was not the main one, and
        // the samples taken before the main thread was captured. `cpuThrMainMs` stays as it was, to compare a day.
        case cpuThrMainRealMs, mainThreadMismatch, mainThreadUnknown
        // Main run-loop iterations (`ForkRunLoopMeter`): count in the foreground and in the background, by thread-CPU band
        // (<1, 1-10, 10-100, >100 ms), their total CPU ms, the part in iterations a BLE call site touched, the part in
        // the background, and the LiveState change notices that fell inside iterations.
        case rlIterFg, rlIterBg, rlBandLt1, rlBand1to10, rlBand10to100, rlBandGt100
        case rlCpuMs, rlCpuBleMs, rlCpuBgMs, rlWillChange
        // Re-score passes that returned at a gate (nothing new since the last run); their CPU is not in cpuRescoreMs.
        case rescoreGateSkipped
        // fork-perf: TEMP: a background resume that waited out the spacing instead of running.
        case rescoreResumeSpaced
        // fork-perf: TEMP: of those, the ones whose debt a deferral recorded (no pass was killed), which now wait the full 60 min.
        case rescoreResumeSpacedDeferral
        // fork-perf: TEMP: calendar day index. Builds started, their wall milliseconds, and requests served from the memo.
        case calendarIndexLoad, calendarIndexLoadMs, calendarIndexMemoHit
        // The Night card: its load task started, its load finished, its content appeared on screen.
        case nightCardTask, nightCardLoaded, nightCardShown, nightCardSeeded
        // The Night card resolved a span that ends today while the cached day (`repo.today`) has no sleep total: the store
        // holds the night, the in-memory copy does not. Should read ~0 once the early refresh and the foreground check land.
        case nightCardSpanWithoutFigures
        // fork-perf: TEMP: the card had a span and figures, but the span does not count as today's (sleepIsToday false).
        case nightCardNoTodaySpan
        // fork-perf: TEMP: the span ended today but `repo.today` holds another day's figures (the residual case; expected 0).
        case nightCardFiguresDayMismatch
        // Repository refreshes started to close that window: right after the re-score banks the sessions
        // (`rescoreEarlyRefresh`), and on return to the foreground when the store's newest sleep outran the cache
        // (`fgStaleSleepRefresh`).
        case rescoreEarlyRefresh, fgStaleSleepRefresh
        // Offload widget publishes skipped because nothing new was banked.
        case widgetPublishSkipped
        // Widget reloads by the field that caused them (one reason per reload, first match in this order), the saves
        // that asked for none, and the reloads that do not go through `widgetReload` (NOOP+ widget, coach brief).
        case widgetReloadLive, widgetReloadScore, widgetReloadStress, widgetReloadBonded, widgetReloadLowBatt
        case widgetSavedNoReload, widgetReloadFork, widgetReloadCoach
        // NOOP+ reloads (`widgetReloadFork`) by reason, and the saves whose reload the background interval held back.
        case widgetReloadForkFirst, widgetReloadForkSmartWake, widgetReloadForkFormat, widgetReloadForkDay
        case widgetReloadForkContent, widgetReloadForkStale, widgetReloadForkOwed, widgetReloadForkDeferred
        // Widget publishes by call site: every full publish, every live-only publish, and the three background callers.
        case widgetPublishTotal, widgetPublishLive, widgetPublishPostOffload, widgetPublishResume, widgetPublishBackground
        // Re-score passes that ran, by trigger, with the process CPU each took (Resume = the deferred background pass).
        case rescoreIdle, rescoreIdleMs, rescorePostOffload, rescorePostOffloadMs
        case rescoreForced, rescoreForcedMs, rescoreResume, rescoreResumeMs
        // Days of those passes served from the per-day cache versus scored again.
        case rescoreDaysCached, rescoreDaysScored
        // fork-perf: TEMP: nights that reused their scan below the session low-water mark, with no fingerprint read.
        case rescoreLowWaterSkipped
        // fork-perf: TEMP: offload chunks whose `strap_trim` cursor was committed in the chunk's own transaction.
        case cursorBankedInChunk
        // Where a re-score pass that worked spent its time. Process CPU ms, so concurrent work of other threads is in each
        // figure: before the day loop; per day, the owner and cache-key reads, the stream reads (prep) and `analyzeDay`
        // (score); the loop's remainder and the CPU spent while it paced itself in the background (all other threads); after
        // the loop. `rescoreScoreThrMs` is the CPU of the thread that ran `analyzeDay`, so score minus it is what the rest of
        // the process did meanwhile. `rescoreWallMs` is the wall time of the passes (uptime, gates included).
        case rescorePreMs, rescoreKeyMs, rescorePrepMs, rescoreScoreMs, rescoreScoreThrMs
        case rescoreLoopRestMs, rescorePaceMs, rescorePostMs, rescoreWallMs
        // The MAIN thread's CPU while the key, prep and post phases ran (thread CPU, valid across awaits). The phase
        // figures above are process CPU and include it, so `rescoreKeyMs - rescoreKeyMainMs` is what the pass itself cost.
        case rescoreKeyMainMs, rescorePrepMainMs, rescorePostMainMs
        // Main-thread CPU by call site (`ForkMainCPU`), thread-CPU ms, EXCLUSIVE: a point's figure leaves out the points it
        // called, so they add up. `cpuThrMainMs` minus their sum is what no point explains.
        case mainBleNotifyMs, mainBleRouterMs, mainBleStdHRMs, mainBleCollectorMs, mainBleSmartWakeMs
        case mainIngestHRMs, mainLogMs, mainOffloadMs, mainSinksMs
        // Inbound BLE frames by class, count and bytes: standard heart rate (per notification), raw type 43, realtime
        // type 40, history offload (types 47/48/49/50/56) and the rest (per complete frame).
        case bleFrameStdHR, bleFrameStdHRBytes, bleFrameRaw43, bleFrameRaw43Bytes
        case bleFrameRealtime40, bleFrameRealtime40Bytes, bleFrameOffload, bleFrameOffloadBytes
        case bleFrameOther, bleFrameOtherBytes
        // Live heart rate on the main thread: samples ingested, smoothed values published, LiveState change notices.
        case hrSamples, bpmPublished, liveWillChange
        // SwiftUI body evaluations of the main screens while the app was not active.
        case uiBodyBg
        // UI-only live publishes held back while backgrounded (`LiveUIGate`), and the catch-up notices sent on return.
        case uiGatedPublishes, uiGateFlushes
        // Inbound BLE notifications (all, and those on the data characteristic), strap-log lines and their main-thread ms.
        case bleFrames, bleRawFrames, logLines, logAppendMs
        // Main-thread CPU (exclusive, ms) and calls of the offload chunk callbacks (`Backfiller`: onBankedOffload, the reject
        // archive sink, ackTrim, onChunk) and of the live-HR banner (`LiveActivityController`: the refresh and the
        // `Activity.activities` listing), plus the banner updates pushed to iOS.
        case mainChunkBankedMs, mainChunkRejectSinkMs, mainChunkAckMs, mainChunkOnChunkMs
        case mainLiveActivityMs, mainLiveActivityListMs
        case chunkBankedCalls, chunkRejectCalls, chunkAckCalls, chunkOnChunkCalls
        case liveActivityCalls, liveActivityListCalls, laPush
        // Run-loop iterations over 100 ms (`ForkRunLoopMeter`), by the condition that held when they ended: total CPU ms, how
        // many ran no `ForkMainCPU` call site at all, and per condition the count and CPU ms (an iteration counts under every
        // condition that held). Then the same by selected tab (CPU ms; `None` = unknown).
        case rlSlowMs, rlSlowNoPoint
        case rlSlowBg, rlSlowBgMs, rlSlowLocked, rlSlowLockedMs, rlSlowCharging, rlSlowChargingMs
        case rlSlowLowPower, rlSlowLowPowerMs, rlSlowOffload, rlSlowOffloadMs, rlSlowLiveActivity, rlSlowLiveActivityMs
        case rlSlowRefresh, rlSlowRefreshMs, rlSlowWifi, rlSlowWifiMs, rlSlowCellular, rlSlowCellularMs
        // The same iterations split by whether a smoothed bpm was published during them (`AppModel.bpm` changed): count and
        // CPU ms with and without, then per condition the iterations WITH a bpm (without = `rlSlow<Cond>` minus this).
        case rlSlowWithBpm, rlSlowWithBpmMs, rlSlowNoBpm, rlSlowNoBpmMs
        case rlSlowBpmBg, rlSlowBpmBgMs, rlSlowBpmLocked, rlSlowBpmLockedMs, rlSlowBpmCharging, rlSlowBpmChargingMs
        case rlSlowBpmLowPower, rlSlowBpmLowPowerMs, rlSlowBpmOffload, rlSlowBpmOffloadMs
        case rlSlowBpmLiveActivity, rlSlowBpmLiveActivityMs, rlSlowBpmRefresh, rlSlowBpmRefreshMs
        case rlSlowBpmWifi, rlSlowBpmWifiMs, rlSlowBpmCellular, rlSlowBpmCellularMs
        case rlSlowTab0, rlSlowTab1, rlSlowTab2, rlSlowTab3, rlSlowTab4, rlSlowTabNone
        // Exposure: one tick per ~10 s flush, booked under the conditions that held at that moment, so a condition's share of
        // the time is `rlExp<Cond> / rlExpTicks` (the denominator for the slow-iteration counters above).
        case rlExpTicks, rlExpBg, rlExpLocked, rlExpCharging, rlExpLowPower, rlExpOffload, rlExpLiveActivity
        case rlExpRefresh, rlExpWifi, rlExpCellular
        case rlExpTab0, rlExpTab1, rlExpTab2, rlExpTab3, rlExpTab4, rlExpTabNone
        // The main-thread stack sampler's own cost (`ForkMainStackSampler`): suspending samples taken, ticks classified as
        // waiting (no suspension), microseconds the main thread stayed suspended, ms spent resolving names and aggregating,
        // the watchdog thread's own CPU ms, ms writing the aggregates, samples dropped (hourly cap, unprimed tick, failed
        // read), walks cut at the frame cap, dictionary keys refused, frames resolved and how many had no symbol name.
        case stackSamples, stackWaitSamples, stackSampleUs, stackProcessMs, stackWatchdogMs, stackWriteMs
        case stackDropped, stackWalkTruncated, stackKeyOverflow, stackFrames, stackFramesNoSymbol
        // Frames whose symbol name the system hides (named Image+0xOFFSET instead) and bytes the stack aggregates wrote.
        case stackFramesRedacted, stackWriteBytes
        // The counters' own bookkeeping: disk writes of the hour buckets, their ms (and the part on the main thread), bytes
        // written, and `note` calls made on the main thread.
        case countersFlushes, countersFlushMs, countersFlushMainMs, countersFlushBytes, countersNoteMain
        // Logical bytes the PROCESS wrote (`ri_logical_writes`, the figure MetricKit reports), by the source whose call it
        // was taken around, with the number of such calls. Process-wide: a concurrent write or a WAL checkpoint lands on
        // whoever was committing, so read the sources against each other. `diskWProcessBytes` is the sampled hourly total
        // (every 5 minutes, with the CPU), the control to read the sources' sum against.
        case diskWProcessBytes
        case diskWChunkBytes, diskWChunkCommits, diskWCursorBytes, diskWCursorCommits
        case diskWStdHRBytes, diskWStdHRCommits, diskWRealtimeBytes, diskWRealtimeCommits
        // fork-perf: TEMP: pages the offload chunk / standard-HR commits appended (`WhoopStore.walPagesWrittenTotal`), to read against the bytes above.
        case diskWChunkWalPages, diskWStdHRWalPages
        case diskWRescoreBytes, diskWRescoreCommits
        // Nights whose sleep rows a re-score pass wrote, and nights it left alone because they were reused from the cache.
        case rescoreNightsPersisted, rescoreNightsPersistSkipped
        // Repository refreshes that PUBLISHED (the diff found a change and `refreshSeq` moved), and the part of them that read a
        // window narrower than the 4,000 days the other callers use. A narrow publish after a wide one shrinks the cache and
        // the next wide refresh grows it back: two bumps for one offload.
        case repoPublish, repoPublishNarrow
        // Background widget publishes that skipped the whole build (same score inputs as the last full build) and full builds that
        // carried the stored stress curve forward instead of re-scoring it.
        case widgetBuildSkipped, widgetStressCarried
        // Heart-rate write-back passes by what they did per hour block: hours extended in place (append), hours deleted and
        // rewritten whole (rewrite), and passes that rewrote the whole window (full). Plus ledger file writes and the saves
        // skipped because the ledger was unchanged.
        case hkHrPassAppend, hkHrPassRewrite, hkHrFullRewrite, ledgerSaved, ledgerSaveSkipped
        // fork-perf: TEMP: the writes the sources above leave unattributed. Same process-wide window as the other diskW
        // counters, so a concurrent write or a checkpoint lands in whichever window was open: the analysis saves of a
        // re-score pass (daily rows, metric series, provenance, weekly rows, steps estimate), the folder backup, the
        // scheduled debug export, each with its runs.
        case diskWAnalysisBytes, diskWAnalysisCommits, diskWBackupBytes, backupRuns // fork-perf: TEMP
        case diskWDebugExportBytes, debugExportRuns // fork-perf: TEMP
        // fork-perf: TEMP: bytes handed to the file system by the Health write-back ledger, the widget snapshot (App Group
        // defaults, written by cfprefsd) and the strap-log archive, with the archive's writes and the segment files it began.
        case ledgerSavedBytes, widgetSnapshotBytes, logArchiveBytes, logArchiveWrites, logArchiveSegments // fork-perf: TEMP
        // fork-perf: TEMP: pages every registered writer connection appended (`walPagesWrittenTotal`, sampled with the CPU),
        // the store-wide figure the chunk and standard-HR pages are part of; and full WAL checkpoints asked for by the app.
        case diskWSqliteWalPagesTotal, walCheckpointTruncate // fork-perf: TEMP
        // fork-perf: TEMP: background resumes that asked whether to wait out the spacing (`rescoreResumeSpaced` is the yes).
        case rescoreResumeSpacedChecked // fork-perf: TEMP
        // fork-perf: TEMP: why a ledger section was planned as a full rewrite (first match in this order: switch off, no
        // entry, another build, another scope, TTL or a negative age), and ledger files that did not decode.
        case ledgerFullDisabled, ledgerFullNoEntry, ledgerFullBuild, ledgerFullScope, ledgerFullTtl // fork-perf: TEMP
        case ledgerDecodeFailed // fork-perf: TEMP
        // fork-perf: TEMP: `rescorePostMs` split by the post-loop phase that just ended (`markPostLoopPhase`, the same names
        // as the strap log's `postLoop` line). Process CPU, so concurrent work is in each figure; together they cover
        // rescorePostMs up to the tail mark, less what an early return leaves unmarked.
        case rescorePostDayReplayMs, rescorePostBaselinesMs, rescorePostScore2Ms, rescorePostWatchFoldMs // fork-perf: TEMP
        case rescorePostPersistMs, rescorePostWeeklyMs, rescorePostStepsMs, rescorePostSleepWriteMs // fork-perf: TEMP
        case rescorePostSleepHealMs, rescorePostWorkoutsMs, rescorePostTailMs, rescorePostOtherMs // fork-perf: TEMP
        // fork-perf: TEMP: WAL checkpoints read passively from the `-wal` header and the `-shm` index (`ForkWalProbe`, sampled
        // with the CPU): WAL restarts, frames copied back into the database file (x page size = bytes), the largest `-wal`
        // seen in the hour (a maximum, not a sum) and the net growth of the database files.
        case walCkptResets, walCkptBackfillPages, walFileMaxBytes, dbFileGrowthBytes // fork-perf: TEMP
        // fork-perf: TEMP: the hourly walk of the app containers (`ForkFileScan`), per file category: bytes of the files whose
        // modification date moved in the hour (`fsTouched`) and the net growth of the category's total size (`fsGrowth`).
        // `fsTouched` is a sum of file SIZES (a 100 MB database rewritten every hour adds 100 MB each hour), not bytes written:
        // read a day's total as roughly size x hours touched. The names stay as stored; `reportLegend` says so in the report.
        case fsTouchedDbBytes, fsTouchedWalBytes, fsTouchedShmBytes, fsTouchedStrapLogBytes, fsTouchedForkPerfBytes // fork-perf: TEMP
        case fsTouchedPrefsBytes, fsTouchedCachesBytes, fsTouchedAppGroupBytes, fsTouchedOtherBytes // fork-perf: TEMP
        case fsGrowthDbBytes, fsGrowthWalBytes, fsGrowthShmBytes, fsGrowthStrapLogBytes, fsGrowthForkPerfBytes // fork-perf: TEMP
        case fsGrowthPrefsBytes, fsGrowthCachesBytes, fsGrowthAppGroupBytes, fsGrowthOtherBytes // fork-perf: TEMP
        // fork-perf: TEMP: process CPU ms of the re-score's two `repo.refresh()` calls, which `rescorePostSleepHealMs` and
        // `rescorePostWorkoutsMs` each fold in with other work: the early one (after the sleep write) and the final one.
        case rescoreRefreshEarlyMs, rescoreRefreshFinalMs // fork-perf: TEMP
        // fork-perf: TEMP: `rescorePostScore2Ms` split by sub-phase, in execution order: self-heal of edited nights, the
        // workout rows, the day-cycle integration, the apple-health and legacy-snapshot reads (the two input groups add to
        // `inputs`), and the per-night loop. Process CPU, so concurrent work is in each figure.
        case rescoreS2SelfHealMs, rescoreS2DayCycleMs, rescoreS2InputsMs, rescoreS2LoopMs // fork-perf: TEMP
        // fork-perf: TEMP: steps-calibration days that took their owner and gravity key from the previous pass (hit) and the
        // days that ran the owner and fingerprint queries (miss), counted per pass.
        case stepsOwnerReuseHit, stepsOwnerReuseMiss // fork-perf: TEMP
        // fork-perf: TEMP: Dexcom Share requests from the Today glucose card: readings requests and their ms, logins
        // (manual and automatic), and failed requests. Counts and ms only, never a glucose value.
        case dexcomFetch, dexcomFetchMs, dexcomLogin, dexcomError // fork-perf: TEMP
        // fork-perf: TEMP: the Dexcom archive and the open-time catch-up: catch-ups that asked and that were skipped, readings
        // saved to the archive (a quantity), archive file writes and their ms, and archive loads in ms. Counts and ms only.
        case dexcomCatchUp, dexcomCatchUpSkipped, dexcomReadingsSaved // fork-perf: TEMP
        case dexcomArchiveWrite, dexcomArchiveWriteMs, dexcomArchiveLoadMs // fork-perf: TEMP
        // fork-perf: TEMP: the newest catch-up request that brought readings: how many rows it returned and the minutes between
        // its oldest and newest reading. Two latest values (see `latestCounters`), never a glucose value or a timestamp.
        case dexcomCatchUpRows, dexcomCatchUpSpanMin // fork-perf: TEMP
        // fork-perf: TEMP: where the day-cycle integration spends a re-score pass, WALL milliseconds summed over its windows:
        // the boundary recovery reads, the three per-window probes (heart-rate fingerprint, step coverage, step revision), and
        // the two cache-miss branches (heart-rate load, step pages). Plus the windows seen and how many missed each cache.
        case rescoreS2DcRecoverMs, rescoreS2DcHrProbeMs, rescoreS2DcCoverageMs, rescoreS2DcRevisionMs // fork-perf: TEMP
        case rescoreS2DcMissMs, rescoreS2DcWindows, rescoreS2DcLoadMiss, rescoreS2DcCycleMiss // fork-perf: TEMP
        // fork-perf: TEMP: the day cache dropped because ONLY the learned sleep traits moved (the midnight drop), and, for the
        // nights whose raw inputs were unchanged, how many came out identical, how many differed, and how many could not be
        // compared (new data, or no earlier entry). Measure only: nothing reuses the old values.
        case rescoreHabitualDrop, rescoreHabitualDaysSame, rescoreHabitualDaysChanged, rescoreHabitualDaysUnattributable // fork-perf: TEMP
        // fork-perf: TEMP: the banked-sleep heal (#899). Per pass: whether its inputs (stored sessions, bank-recency witness,
        // device ids, day window) equalled the previous pass's AND that pass removed nothing, so the sweep would have been a
        // no-op (skippable), or not (needed), and for the "needed" ones whether the stored sessions or only the witness moved.
        // `rescoreHealLoopMs` is the sweep loop's wall time (reads, dedup, deletes), without the refresh around it.
        case rescoreHealSkippable, rescoreHealNeeded, rescoreHealSessionsChanged, rescoreHealWitnessChanged // fork-perf: TEMP
        case rescoreHealLoopMs // fork-perf: TEMP
        // fork-perf: TEMP: the manual-workout rescore (#137). Wall ms of the whole call, the rows it found eligible, and how
        // many of those attempts repeated the last one that did not improve the row (same stored row, same heart rate in its
        // window, same scoring inputs) against attempts with something new.
        case rescoreManualMs, rescoreManualEligible, rescoreManualRepeat, rescoreManualFresh // fork-perf: TEMP
    }

    /// `libproc.h` is not in the iOS SDK, but the symbol is exported by libSystem there too.
    @_silgen_name("proc_pid_rusage")
    private static func procPidRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

    /// Logical bytes this process has written so far (`ri_logical_writes`), 0 when the system call fails.
    static func logicalWriteBytesNow() -> Int {
        var info = rusage_info_v4()
        let kr = withUnsafeMutablePointer(to: &info) { procPidRusage(getpid(), 4, UnsafeMutableRawPointer($0)) }   // 4 = RUSAGE_INFO_V4
        return kr == 0 ? Int(clamping: info.ri_logical_writes) : 0
    }

    /// Book the logical bytes written since `startBytes` (from `logicalWriteBytesNow()`) and one commit to a source.
    func noteDiskW(_ bytes: Counter, commits: Counter, since startBytes: Int, at now: Date = Date()) {
        note(bytes, by: max(0, Self.logicalWriteBytesNow() - startBytes), at: now)
        note(commits, at: now)
    }

    // fork-perf: TEMP
    /// Register a writer connection whose appended WAL pages `diskWSqliteWalPagesTotal` reads with every CPU sample. A
    /// later registration under the same `name` (a rebuilt store) replaces the reader and starts a new baseline. `read`
    /// returns the connection's cumulative total, or 0 when there is nothing to read (no store open), which books nothing.
    func registerWalPagesSource(_ name: String, _ read: @escaping @Sendable () async -> Int) {
        lock.lock(); defer { lock.unlock() }
        walPagesSources[name] = read
        walPagesLast[name] = nil
    }

    // fork-perf: TEMP
    /// Book the pages a source appended since its previous read. The first read is the baseline; a total that went down
    /// (the connection was reopened) is a new baseline too, so a reopen never books a negative or a whole history.
    func bookWalPages(source name: String, total: Int, at now: Date = Date()) {
        guard total > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        guard walPagesSources[name] != nil else { return }
        defer { walPagesLast[name] = total }
        guard let last = walPagesLast[name], total > last else { return }
        let key = Self.bucket(for: now, timeZone: timeZone)
        hours[key, default: [:]][Counter.diskWSqliteWalPagesTotal.rawValue, default: 0] += total - last
        dirtyHours.insert(key)
    }

    // fork-perf: TEMP
    /// Watch the `*.sqlite` files in `directory` with every CPU sample (`ForkWalProbe`). A repeated directory is ignored.
    func registerWalProbeDirectory(_ directory: URL) {
        lock.lock(); defer { lock.unlock() }
        if !walProbeDirectories.contains(directory) { walProbeDirectories.append(directory) }
    }

    // fork-perf: TEMP
    /// Book what one more reading of a database adds. The first reading of a path is the baseline and books only the
    /// `-wal` size; a database that vanished is forgotten, so a recreated one starts a new baseline.
    func bookWalProbe(path: String, reading: ForkWalProbe.Reading?, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard let reading else { walProbeLast[path] = nil; return }
        let key = Self.bucket(for: now, timeZone: timeZone)
        func book(_ c: Counter, _ n: Int) {
            guard n > 0 else { return }
            hours[key, default: [:]][c.rawValue, default: 0] += n
            dirtyHours.insert(key)
        }
        let maxKey = Counter.walFileMaxBytes.rawValue
        if reading.walBytes > (hours[key]?[maxKey] ?? 0) {
            hours[key, default: [:]][maxKey] = reading.walBytes
            dirtyHours.insert(key)
        }
        if let last = walProbeLast[path] {
            let delta = ForkWalProbe.delta(previous: last, current: reading)
            book(.walCkptResets, delta.resets); book(.walCkptBackfillPages, delta.backfillPages)
            book(.dbFileGrowthBytes, delta.dbGrowthBytes)
        }
        walProbeLast[path] = reading
    }

    // fork-perf: TEMP
    /// Folders the hourly file scan walks and the report's recent-files section lists. Replaces any earlier registration.
    func registerFileScanRoots(_ roots: [ForkFileScan.Root]) {
        lock.lock(); defer { lock.unlock() }
        fileScanRoots = roots
        fileScanLast = nil
    }

    // fork-perf: TEMP
    /// Book what one more scan adds. The first scan after a registration is the baseline and books nothing.
    func bookFileScan(_ current: [String: (entry: ForkFileScan.Entry, category: ForkFileScan.Category)], at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        defer { fileScanLast = current }
        guard let last = fileScanLast else { return }
        let delta = ForkFileScan.delta(previous: last, current: current)
        let key = Self.bucket(for: now, timeZone: timeZone)
        for (category, bytes) in delta.touched where bytes > 0 {
            hours[key, default: [:]][category.touchedCounter.rawValue, default: 0] += bytes
            dirtyHours.insert(key)
        }
        for (category, bytes) in delta.growth where bytes > 0 {
            hours[key, default: [:]][category.growthCounter.rawValue, default: 0] += bytes
            dirtyHours.insert(key)
        }
    }

    /// Process CPU time so far, milliseconds (user + system), 0 when the system call fails.
    static func cpuNowMillis() -> Int {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        func ms(_ t: timeval) -> Int { Int(t.tv_sec) * 1000 + Int(t.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }

    // MARK: Thread attribution (TEMP)

    struct ThreadSlice: Equatable {
        let id: UInt64
        let name: String
        let cpuMs: Int
        let isMain: Bool
        /// This thread's port is the one captured on the main thread. false until it is captured.
        var isRealMain: Bool = false
    }

    // The main thread, captured once on the main thread itself (`mach_thread_self`, kept for the process lifetime).
    // Written and read under `lock` only (`note`), so no further synchronisation is needed.
    private static var mainPort: mach_port_t = 0
    private static var mainThreadCaptured: Bool { mainPort != 0 }

    /// The captured main-thread port, nil before `captureMainThreadIfNeeded` ran on the main thread. Read it on the main thread.
    static func mainThreadPort() -> mach_port_t? { mainPort == 0 ? nil : mainPort }

    /// Remember the main thread's port. A no-op off the main thread or once captured.
    static func captureMainThreadIfNeeded() {
        guard mainPort == 0, pthread_main_np() != 0 else { return }
        mainPort = mach_thread_self()
    }

    /// What one sample says about the "first thread is main" assumption: `.mainThreadUnknown` before the capture,
    /// `.mainThreadMismatch` when the first listed thread is not the captured main thread, nil when they agree.
    static func mainCheck(slices: [ThreadSlice], captured: Bool) -> Counter? {
        guard captured else { return .mainThreadUnknown }
        guard let first = slices.first else { return nil }
        return first.isRealMain ? nil : .mainThreadMismatch
    }

    /// The bucket a thread's CPU is booked to. Names only: no memory of a dispatch queue is dereferenced.
    static func bucket(threadName: String, isMain: Bool) -> Counter {
        if isMain { return .cpuThrMainMs }
        if threadName.isEmpty { return .cpuThrUnnamedMs }
        if threadName.contains("cooperative") { return .cpuThrWorkersMs }
        if threadName.hasPrefix("com.apple.root.") { return .cpuThrDispatchMs }
        return .cpuThrNamedMs
    }

    /// CPU per bucket since the previous sample, and the part of `processDelta` that live threads do not explain
    /// (threads that ended in between). A thread first seen now counts in full.
    static func attribute(slices: [ThreadSlice], previous: [UInt64: Int],
                          processDelta: Int) -> (byBucket: [Counter: Int], exited: Int) {
        var byBucket: [Counter: Int] = [:]
        var live = 0
        for slice in slices {
            let delta = max(0, slice.cpuMs - (previous[slice.id] ?? 0))
            live += delta
            byBucket[bucket(threadName: slice.name, isMain: slice.isMain), default: 0] += delta
            if slice.isRealMain { byBucket[.cpuThrMainRealMs, default: 0] += delta }
        }
        return (byBucket, max(0, processDelta - live))
    }

    /// Every thread of this process with its CPU time and name. The first thread the kernel lists is the main thread.
    static func threadSlices() -> [ThreadSlice] {
        var list: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var out: [ThreadSlice] = []
        for index in 0..<Int(count) {
            let thread = list[index]
            defer { mach_port_deallocate(mach_task_self_, thread) }

            var basic = thread_basic_info()
            var basicCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let basicOK = withUnsafeMutablePointer(to: &basic) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &basicCount)
                }
            } == KERN_SUCCESS

            var ident = thread_identifier_info()
            var identCount = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<integer_t>.size)
            let identOK = withUnsafeMutablePointer(to: &ident) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(identCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &identCount)
                }
            } == KERN_SUCCESS

            var ext = thread_extended_info()
            var extCount = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<integer_t>.size)
            let extOK = withUnsafeMutablePointer(to: &ext) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(extCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &extCount)
                }
            } == KERN_SUCCESS

            guard basicOK, identOK else { continue }
            func ms(_ t: time_value_t) -> Int { Int(t.seconds) * 1000 + Int(t.microseconds) / 1000 }
            var name = ""
            if extOK {
                name = withUnsafePointer(to: &ext.pth_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXTHREADNAMESIZE)) { String(cString: $0) }
                }
            }
            out.append(ThreadSlice(id: ident.thread_id, name: name,
                                   cpuMs: ms(basic.user_time) + ms(basic.system_time), isMain: index == 0,
                                   isRealMain: mainThreadCaptured && thread == mainPort))
        }
        return out
    }

    /// CPU (user + system) of the captured MAIN thread so far, microseconds; 0 before it is captured. Callable from any
    /// thread: a `thread_info` read of the main port, so it stays valid across the awaits a phase spans.
    static func mainThreadCPUMicros() -> Int {
        guard mainPort != 0 else { return 0 }
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(mainPort, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        func us(_ t: time_value_t) -> Int { Int(t.seconds) * 1_000_000 + Int(t.microseconds) }
        return us(info.user_time) + us(info.system_time)
    }

    /// CPU time of the calling thread so far, nanoseconds (0 when the clock is unavailable).
    static func threadCPUNanos() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    }

    /// Process-CPU laps through the day loop of a re-score pass: every `lap()` returns the CPU since the previous one,
    /// and the caller books it to the bucket that just ended.
    struct RescorePhaseTally {
        var keyMs = 0, prepMs = 0, scoreMs = 0, scoreThreadUs = 0, restMs = 0, paceMs = 0
        /// Main-thread CPU (µs) during the key and prep laps, booked by the caller from `lastMainUs`.
        var keyMainUs = 0, prepMainUs = 0
        /// The main thread's CPU (µs) since the previous lap, as of the last `lap()`.
        private(set) var lastMainUs = 0
        private var mark = ForkEnergyCounters.cpuNowMillis()
        private var mainMark = ForkEnergyCounters.mainThreadCPUMicros()
        mutating func lap() -> Int {
            let now = ForkEnergyCounters.cpuNowMillis()
            let mainNow = ForkEnergyCounters.mainThreadCPUMicros()
            defer { mark = now; mainMark = mainNow }
            lastMainUs = max(0, mainNow - mainMark)
            return max(0, now - mark)
        }
    }

    /// Book a finished re-score pass's phases (the loop's, plus the part before it).
    func noteRescorePhases(preMs: Int, _ tally: RescorePhaseTally, at now: Date = Date()) {
        note(.rescorePreMs, by: preMs, at: now)
        note(.rescoreKeyMs, by: tally.keyMs, at: now)
        note(.rescorePrepMs, by: tally.prepMs, at: now)
        note(.rescoreKeyMainMs, by: tally.keyMainUs / 1000, at: now)
        note(.rescorePrepMainMs, by: tally.prepMainUs / 1000, at: now)
        note(.rescoreScoreMs, by: tally.scoreMs, at: now)
        note(.rescoreScoreThrMs, by: tally.scoreThreadUs / 1000, at: now)
        note(.rescoreLoopRestMs, by: tally.restMs, at: now)
        note(.rescorePaceMs, by: tally.paceMs, at: now)
    }

    // fork-perf: TEMP
    /// The counter a post-loop phase of a re-score pass books to, by its `markPostLoopPhase` name; a name not listed here
    /// books to `rescorePostOtherMs`, so a phase added later is still counted.
    static func postLoopPhaseCounter(_ name: String) -> Counter {
        switch name {
        case "dayReplay": return .rescorePostDayReplayMs
        case "baselines": return .rescorePostBaselinesMs
        case "score2": return .rescorePostScore2Ms
        case "watchFold": return .rescorePostWatchFoldMs
        case "persist": return .rescorePostPersistMs
        case "weekly": return .rescorePostWeeklyMs
        case "steps": return .rescorePostStepsMs
        case "sleepWrite": return .rescorePostSleepWriteMs
        case "sleepHeal": return .rescorePostSleepHealMs
        case "workouts": return .rescorePostWorkoutsMs
        case "tail": return .rescorePostTailMs
        default: return .rescorePostOtherMs
        }
    }

    // fork-perf: TEMP
    /// Book the process CPU since `startMillis` to the post-loop phase `name` that has just ended.
    func notePostLoopPhase(_ name: String, cpuSince startMillis: Int, at now: Date = Date()) {
        noteCPU(Self.postLoopPhaseCounter(name), since: startMillis, at: now)
    }

    // fork-perf: TEMP
    /// The counter of a `score2` sub-phase; anything else lands in the loop's.
    static func postLoopSubPhaseCounter(_ name: String) -> Counter {
        switch name {
        case "selfHeal": return .rescoreS2SelfHealMs
        case "dayCycle": return .rescoreS2DayCycleMs
        case "inputs": return .rescoreS2InputsMs
        default: return .rescoreS2LoopMs
        }
    }

    // fork-perf: TEMP
    /// Book the process CPU since `startMillis` to the `score2` sub-phase `name` that has just ended.
    func notePostLoopSubPhase(_ name: String, cpuSince startMillis: Int, at now: Date = Date()) {
        noteCPU(Self.postLoopSubPhaseCounter(name), since: startMillis, at: now)
    }

    /// Add the CPU spent since `startMillis` to a phase counter.
    func noteCPU(_ counter: Counter, since startMillis: Int, at now: Date = Date()) {
        note(counter, by: max(0, Self.cpuNowMillis() - startMillis), at: now)
    }

    /// One inbound BLE notification. `isData`: it arrived on the data characteristic (raw stream and history offload).
    func noteBLEFrame(isData: Bool) {
        note(.bleFrames)
        if isData { note(.bleRawFrames) }
    }

    private var logAppendRemainderUs = 0

    /// One strap-log line that started at `start` (uptime ns) and has just ended; whole milliseconds are booked, the rest carries.
    func noteLogLine(sinceNanos start: UInt64) {
        let micros = Int(DispatchTime.now().uptimeNanoseconds &- start) / 1000
        note(.logLines)
        lock.lock()
        logAppendRemainderUs += micros
        let whole = logAppendRemainderUs / 1000
        logAppendRemainderUs %= 1000
        lock.unlock()
        if whole > 0 { note(.logAppendMs, by: whole) }
    }

    /// A body evaluation of a main screen (main thread); counted only while the app is not in the foreground.
    /// Always 0 on macOS, where there is no background state to ask about.
    @MainActor
    static func noteBodyEvaluated() -> Bool {
        #if canImport(UIKit) && !os(watchOS)
        if UIApplication.shared.applicationState != .active { shared.note(.uiBodyBg) }
        #endif
        return true
    }

    /// The counters a re-score pass books, by its trigger label (`idle`, `post-offload`, `forced`, `resume-…`).
    static func rescoreCounters(trigger: String) -> (runs: Counter, ms: Counter) {
        if trigger == "idle" { return (.rescoreIdle, .rescoreIdleMs) }
        if trigger == "post-offload" { return (.rescorePostOffload, .rescorePostOffloadMs) }
        if trigger.hasPrefix("resume") { return (.rescoreResume, .rescoreResumeMs) }
        return (.rescoreForced, .rescoreForcedMs)
    }

    func noteRescore(trigger: String, cpuSince startMillis: Int, at now: Date = Date()) {
        let pair = Self.rescoreCounters(trigger: trigger)
        note(pair.runs, at: now)
        noteCPU(pair.ms, since: startMillis, at: now)
    }

    static let shared = ForkEnergyCounters(fileURL: ForkEnergyCounters.defaultFileURL())

    /// Hours kept on disk: 7 days.
    static let keptHours = 7 * 24
    /// Minimum spacing between disk writes, seconds.
    static let flushInterval: TimeInterval = 300

    private let lock = NSLock()
    private let fileURL: URL?
    private let timeZone: TimeZone
    private var hours: [String: [String: Int]] = [:]   // "yyyy-MM-dd HH" → counter raw value → count
    /// Hour buckets changed since they were last written: a flush writes these files only.
    private var dirtyHours = Set<String>()
    /// The single JSON file of earlier builds exists and has not been deleted yet.
    private var legacyOwed = false
    private var lastFlush = Date.distantPast
    private var loaded = false
    private var lastCPUSample = Date.distantPast
    private var lastCPUMillis = 0
    private var lastLogicalWrites = 0
    private var lastThreadCPU: [UInt64: Int] = [:]
    // fork-perf: TEMP: writer connections whose appended WAL pages are read with the CPU sample (pull: the store never
    // calls in), keyed by a fixed name so a rebuilt store replaces its predecessor, and the last total read from each.
    private var walPagesSources: [String: @Sendable () async -> Int] = [:] // fork-perf: TEMP
    private var walPagesLast: [String: Int] = [:] // fork-perf: TEMP
    private var walProbeDirectories: [URL] = [] // fork-perf: TEMP
    private var fileScanRoots: [ForkFileScan.Root] = [] // fork-perf: TEMP
    private var fileScanLast: [String: (entry: ForkFileScan.Entry, category: ForkFileScan.Category)]? // fork-perf: TEMP
    private var lastFileScan = Date.distantPast // fork-perf: TEMP
    static let fileScanInterval: TimeInterval = 3600 // fork-perf: TEMP
    private var walProbeLast: [String: ForkWalProbe.Reading] = [:] // fork-perf: TEMP
    // The counters' own cost, booked into the current hour after each disk write (lock held).
    private var noteMainPending = 0
    private var flushRemainderUs = 0, flushMainRemainderUs = 0
    static let cpuSampleInterval: TimeInterval = 300

    /// One file per hour in a folder beside the (legacy) single file: `energy-counters/yyyy-MM-dd-HH.json`.
    private var hourDirectory: URL? { fileURL?.deletingPathExtension() }

    private static func hourFileName(_ key: String) -> String { key.replacingOccurrences(of: " ", with: "-") + ".json" }
    private static func hourKey(fromFileName name: String) -> String? {
        guard name.hasSuffix(".json"), name.count == "yyyy-MM-dd-HH.json".count else { return nil }
        let base = String(name.dropLast(5))
        return String(base.prefix(10)) + " " + String(base.suffix(2))
    }

    init(fileURL: URL?, timeZone: TimeZone = .current) {
        self.fileURL = fileURL
        self.timeZone = timeZone
    }

    static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("ForkPerf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("energy-counters.json")
    }

    /// `yyyy-MM-dd HH` in the counter's time zone.
    static func bucket(for date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour], from: date)
        return String(format: "%04d-%02d-%02d %02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0)
    }

    func note(_ counter: Counter, by amount: Int = 1, at now: Date = Date()) {
        guard amount != 0 else { return }
        lock.lock()
        loadIfNeeded()
        Self.captureMainThreadIfNeeded()
        if pthread_main_np() != 0 { noteMainPending += 1 }
        if counter == .liveWillChange { ForkRunLoopMeter.noteWillChange() }
        let key = Self.bucket(for: now, timeZone: timeZone)
        hours[key, default: [:]][counter.rawValue, default: 0] += amount
        // The process CPU total is sampled at most every 5 minutes and booked to the hour of the sample.
        if now.timeIntervalSince(lastCPUSample) >= Self.cpuSampleInterval {
            let cpu = Self.cpuNowMillis()
            let slices = Self.threadSlices()
            if lastCPUSample != .distantPast, cpu >= lastCPUMillis {
                hours[key, default: [:]][Counter.cpuProcessMs.rawValue, default: 0] += cpu - lastCPUMillis
                let split = Self.attribute(slices: slices, previous: lastThreadCPU, processDelta: cpu - lastCPUMillis)
                for (counter, ms) in split.byBucket where ms > 0 {
                    hours[key, default: [:]][counter.rawValue, default: 0] += ms
                }
                if let check = Self.mainCheck(slices: slices, captured: Self.mainThreadCaptured) {
                    hours[key, default: [:]][check.rawValue, default: 0] += 1
                }
                if split.exited > 0 { hours[key, default: [:]][Counter.cpuThrExitedMs.rawValue, default: 0] += split.exited }
            }
            let written = Self.logicalWriteBytesNow()
            if lastCPUSample != .distantPast, written >= lastLogicalWrites {
                hours[key, default: [:]][Counter.diskWProcessBytes.rawValue, default: 0] += written - lastLogicalWrites
            }
            lastLogicalWrites = written
            if self === Self.shared { // fork-perf: TEMP: pull the strap-log archive's write tallies (BLE never calls in)
                let log = StrapLogArchive.drainWriteTallies() // fork-perf: TEMP
                for (counter, n) in [(Counter.logArchiveBytes, log.bytes), (.logArchiveWrites, log.writes),
                                     (.logArchiveSegments, log.segments)] where n > 0 { // fork-perf: TEMP
                    hours[key, default: [:]][counter.rawValue, default: 0] += n // fork-perf: TEMP
                }
            } // fork-perf: TEMP
            let walSources = walPagesSources // fork-perf: TEMP
            if !walSources.isEmpty { // fork-perf: TEMP: read off the lock; booked by `bookWalPages`
                Task.detached(priority: .utility) { [weak self] in // fork-perf: TEMP
                    for (name, read) in walSources { self?.bookWalPages(source: name, total: await read()) } // fork-perf: TEMP
                } // fork-perf: TEMP
            } // fork-perf: TEMP
            let probeDirs = walProbeDirectories // fork-perf: TEMP
            if !probeDirs.isEmpty { // fork-perf: TEMP: file reads only, off the lock; booked by `bookWalProbe`
                Task.detached(priority: .utility) { [weak self] in // fork-perf: TEMP
                    for dir in probeDirs { // fork-perf: TEMP
                        for path in ForkWalProbe.databases(in: dir) { // fork-perf: TEMP
                            self?.bookWalProbe(path: path, reading: ForkWalProbe.read(databasePath: path)) // fork-perf: TEMP
                        } // fork-perf: TEMP
                    } // fork-perf: TEMP
                } // fork-perf: TEMP
            } // fork-perf: TEMP
            let scanRoots = fileScanRoots // fork-perf: TEMP
            if !scanRoots.isEmpty, now.timeIntervalSince(lastFileScan) >= Self.fileScanInterval { // fork-perf: TEMP: hourly, off the lock
                lastFileScan = now // fork-perf: TEMP
                Task.detached(priority: .utility) { [weak self] in // fork-perf: TEMP
                    self?.bookFileScan(ForkFileScan.scan(roots: scanRoots)) // fork-perf: TEMP
                } // fork-perf: TEMP
            } // fork-perf: TEMP
            lastThreadCPU = Dictionary(slices.map { ($0.id, $0.cpuMs) }, uniquingKeysWith: { _, last in last })
            lastCPUMillis = cpu
            lastCPUSample = now
        }
        dirtyHours.insert(key)
        let due = now.timeIntervalSince(lastFlush) >= Self.flushInterval
        if due { flushLocked(now: now) }
        lock.unlock()
    }

    /// Duration helper: one event plus its milliseconds.
    func note(_ event: Counter, millis: Counter, since start: Date, at now: Date = Date()) {
        note(event, at: now)
        note(millis, by: max(0, Int(now.timeIntervalSince(start) * 1000)), at: now)
    }

    // fork-perf: TEMP
    /// Overwrite a `latestCounters` value for the hour of `now` (the newest reading replaces the older one; a 0 is kept).
    func noteLatest(_ counter: Counter, value: Int, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        let key = Self.bucket(for: now, timeZone: timeZone)
        hours[key, default: [:]][counter.rawValue] = max(0, value)
        dirtyHours.insert(key)
        if now.timeIntervalSince(lastFlush) >= Self.flushInterval { flushLocked(now: now) }
    }

    /// Everything the audit keeps on disk: the counters, the background body counts and the stack aggregates.
    static func flushAll() {
        shared.flush()
        ForkBgBodies.flush()
        ForkBgPublishes.flush()
        ForkMainStackSampler.flush()
    }

    /// Write now (app going to background, or the report being exported).
    func flush(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        flushLocked(now: now)
    }

    /// Test seam.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        hours = [:]; dirtyHours = []; loaded = true; legacyOwed = false
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        if let dir = hourDirectory { try? FileManager.default.removeItem(at: dir) }
    }

    func snapshot() -> [String: [String: Int]] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return hours
    }

    // fork-perf: TEMP
    /// Counters that hold a maximum, not a sum: folding two hours (or a stored hour into a live one) takes the larger.
    static let maxCounters: Set<String> = [Counter.walFileMaxBytes.rawValue]

    // fork-perf: TEMP
    /// Counters that hold the newest value, not a sum or a maximum: folding two hours takes the later one.
    static let latestCounters: Set<String> = [Counter.dexcomCatchUpRows.rawValue, Counter.dexcomCatchUpSpanMin.rawValue]

    // fork-perf: TEMP
    /// Combine two values of one counter, `b` being the newer: the larger for a `maxCounters` key, `b` for a
    /// `latestCounters` key, the sum for every other.
    static func fold(_ key: String, _ a: Int, _ b: Int) -> Int {
        if latestCounters.contains(key) { return b }
        return maxCounters.contains(key) ? max(a, b) : a + b
    }

    // fork-perf: TEMP
    /// Printed under the report's title so a reader does not take two totals for what they are not.
    static let reportLegend = "note: walFileMaxBytes = largest -wal seen (max, not sum); fsTouched* = sizes of files modified, not bytes written; dexcomCatchUpRows/SpanMin = newest catch-up that brought readings (latest, not sum)"

    /// Plain-text report: per-day totals, then the last `lastHours` hours that have any count.
    func report(lastHours: Int = 24) -> String {
        let data = snapshot()
        guard !data.isEmpty else { return "Energy counters: nothing recorded yet." }
        var lines = ["Energy counters (counts and milliseconds only)", Self.reportLegend] // fork-perf: TEMP
        var perDay: [String: [String: Int]] = [:]
        for (hour, counts) in data.sorted(by: { $0.key < $1.key }) { // fork-perf: TEMP: oldest first, so a latest value ends on the newest hour
            let day = String(hour.prefix(10))
            for (k, v) in counts { perDay[day, default: [:]][k] = perDay[day]?[k].map { Self.fold(k, $0, v) } ?? v } // fork-perf: TEMP
        }
        for day in perDay.keys.sorted() {
            lines.append("\(day) total: " + Self.format(perDay[day] ?? [:]))
            if let split = Self.mainSplitLine(perDay[day] ?? [:]) { lines.append("\(day) " + split) }
            if let check = Self.mainCheckLine(perDay[day] ?? [:]) { lines.append("\(day) " + check) }
            lines.append(contentsOf: ForkRunLoopMeter.reportLines(day: day, counts: perDay[day] ?? [:]))
            lines.append(contentsOf: ForkBgBodies.reportLines(day: day))
            lines.append(contentsOf: ForkBgPublishes.reportLines(day: day))
            lines.append(contentsOf: ForkMainStackSampler.reportLines(day: day, counts: perDay[day] ?? [:]))
        }
        lines.append(contentsOf: ForkMainStackSampler.last24Lines())
        lock.lock(); let scanRoots = fileScanRoots; lock.unlock() // fork-perf: TEMP
        lines.append(contentsOf: ForkFileScan.recentLines(roots: scanRoots, now: Date())) // fork-perf: TEMP
        lines.append("— last \(lastHours) h —")
        for hour in data.keys.sorted().suffix(lastHours) {
            lines.append("\(hour)h: " + Self.format(data[hour] ?? [:]))
            if let split = Self.mainSplitLine(data[hour] ?? [:]) { lines.append("\(hour)h " + split) }
        }
        return lines.joined(separator: "\n")
    }

    /// The counters that book main-thread call sites (`ForkMainCPU`), in the order the split line names them.
    private static let mainPoints: [(label: String, counter: Counter)] =
        ForkMainCPU.Point.allCases.map { ($0.label, $0.counter) }

    /// "main split: main=… attributed=… (notify=… …) unattributed=… (n%)": the sampled main-thread CPU, what the call sites
    /// explain, and the rest. nil when nothing was sampled or no call site booked anything. The two come from different
    /// clocks (a 5-minute thread sample and the call sites' own flushes), so a single hour can be off at its edges; read days.
    static func mainSplitLine(_ counts: [String: Int]) -> String? {
        let main = counts[Counter.cpuThrMainMs.rawValue] ?? 0
        let parts = mainPoints.map { ($0.label, counts[$0.counter.rawValue] ?? 0) }
        let attributed = parts.reduce(0) { $0 + $1.1 }
        guard main > 0, attributed > 0 else { return nil }
        let rest = max(0, main - attributed)
        let share = Int((Double(rest) / Double(main) * 100).rounded())
        let named = parts.filter { $0.1 > 0 }.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
        return "main split: main=\(main)ms attributed=\(attributed)ms (\(named)) unattributed=\(rest)ms (\(share)%)"
    }

    /// "main check: first=… real=… mismatch=… unknown=…": the CPU booked to the first listed thread against the captured
    /// main thread, and how many samples disagreed. nil when neither was sampled. When `real` differs from `first`
    /// the premise of the main split changes, and the figure to trust is `real`.
    static func mainCheckLine(_ counts: [String: Int]) -> String? {
        let first = counts[Counter.cpuThrMainMs.rawValue] ?? 0
        let real = counts[Counter.cpuThrMainRealMs.rawValue] ?? 0
        let mismatch = counts[Counter.mainThreadMismatch.rawValue] ?? 0
        let unknown = counts[Counter.mainThreadUnknown.rawValue] ?? 0
        guard first > 0 || real > 0 else { return nil }
        return "main check: first=\(first)ms real=\(real)ms mismatch=\(mismatch) unknown=\(unknown)"
    }

    static func format(_ counts: [String: Int]) -> String {
        let order = Counter.allCases.map(\.rawValue)
        return order.compactMap { name in counts[name].map { "\(name)=\($0)" } }.joined(separator: " ")
    }

    // MARK: - Persistence (lock held)

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let fileURL else { return }
        let fm = FileManager.default
        // Merge: counts noted before the first load are already in `hours`.
        var fromFiles = Set<String>()
        if let dir = hourDirectory {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                guard let key = Self.hourKey(fromFileName: name),
                      let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                      let counts = try? JSONDecoder().decode([String: Int].self, from: data) else { continue }
                fromFiles.insert(key)
                for (k, v) in counts { hours[key, default: [:]][k] = hours[key]?[k].map { Self.fold(k, v, $0) } ?? v } // fork-perf: TEMP: the file is older than memory
            }
        }
        // Migration from the single file: an hour that has no file of its own is adopted and written out at the next flush;
        // the old file is deleted only after that write succeeded (see `flushLocked`).
        guard let data = try? Data(contentsOf: fileURL) else { return }
        legacyOwed = true
        guard let old = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else { return }
        for (hour, counts) in old where !fromFiles.contains(hour) {
            for (k, v) in counts { hours[hour, default: [:]][k] = hours[hour]?[k].map { Self.fold(k, v, $0) } ?? v } // fork-perf: TEMP: the file is older than memory
            dirtyHours.insert(hour)
        }
    }

    private func flushLocked(now: Date) {
        loadIfNeeded()
        guard !dirtyHours.isEmpty, let fileURL, let dir = hourDirectory else { return }
        let fm = FileManager.default
        var expired: [String] = []
        if hours.count > Self.keptHours {
            for key in hours.keys.sorted().dropLast(Self.keptHours) { hours[key] = nil; dirtyHours.remove(key); expired.append(key) }
        }
        let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var bytes = 0
        for key in dirtyHours.sorted() {
            guard let counts = hours[key], let data = try? JSONEncoder().encode(counts),
                  (try? data.write(to: dir.appendingPathComponent(Self.hourFileName(key)), options: .atomic)) != nil
            else { continue }   // stays dirty: the next flush tries again
            dirtyHours.remove(key)
            bytes += data.count
        }
        for key in expired { try? fm.removeItem(at: dir.appendingPathComponent(Self.hourFileName(key))) }
        // The single file of earlier builds goes only once every hour it held has been written.
        if legacyOwed, dirtyHours.isEmpty {
            try? fm.removeItem(at: fileURL)
            legacyOwed = false
        }
        lastFlush = now
        // fork-perf: TEMP — what this write cost, booked into the current hour (so the next write carries it). It does not
        // mark the hour dirty by itself: a flush with nothing else to write must not write again.
        let micros = Int((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- started) / 1000)
        let key = Self.bucket(for: now, timeZone: timeZone)
        func book(_ c: Counter, _ n: Int) { if n > 0 { hours[key, default: [:]][c.rawValue, default: 0] += n } }
        flushRemainderUs += micros
        book(.countersFlushMs, flushRemainderUs / 1000); flushRemainderUs %= 1000
        if pthread_main_np() != 0 {
            flushMainRemainderUs += micros
            book(.countersFlushMainMs, flushMainRemainderUs / 1000); flushMainRemainderUs %= 1000
        }
        book(.countersFlushes, 1); book(.countersFlushBytes, bytes); book(.countersNoteMain, noteMainPending)
        noteMainPending = 0
    }
}
