import SwiftUI
import StrandDesign
import WhoopStore

/// fork: the ghost run's two views, the reference choice on the start screen and the live card. Strings name
/// their table at each call site, where the i18n audit reads it.
private func runDate(_ ts: Int) -> String {
    Date(timeIntervalSince1970: TimeInterval(ts))
        .formatted(.dateTime.day().month().year().locale(AppLanguage.activeLocale))
}

// MARK: - Choice

struct ForkGhostPickerRow: View {
    @AppStorage(ForkGpsRoute.recordingKey) private var recording = true
    @State private var chosenTs: Int?
    @State private var showList = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if recording {
                Button { showList = true } label: {
                    HStack {
                        Label(String(localized: "Reference run", table: "Fork"), systemImage: "figure.run")
                        Spacer(minLength: NoopMetrics.space2)
                        Text(chosenTs.map(runDate) ?? String(localized: "None", table: "Fork"))
                            .foregroundStyle(StrandPalette.textSecondary)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text(String(localized: "Used only if you start a Running workout.", table: "Fork"))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            } else {
                Text(String(localized: "Turn on Record GPS route in Experimental features to compare with an earlier run.", table: "Fork"))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { chosenTs = ForkGhost.pending?.refStartTs }
        .sheet(isPresented: $showList) {
            ForkGhostRunList { reference in
                ForkGhost.pending = reference
                chosenTs = reference?.refStartTs
                showList = false
            }
        }
    }
}

private struct ForkGhostRunList: View {
    let onPick: (ForkGhost.Reference?) -> Void
    @EnvironmentObject private var repo: Repository
    @State private var candidates: [ForkGhost.Candidate]?

    var body: some View {
        NavigationStack {
            List {
                Button(String(localized: "None", table: "Fork")) { onPick(nil) }
                if let candidates {
                    if candidates.isEmpty {
                        Text(String(localized: "No saved run with a GPS track.", table: "Fork"))
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    ForEach(candidates) { candidate in
                        Button { onPick(ForkGhost.reference(for: candidate)) } label: { row(candidate.row) }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(String(localized: "Reference run", table: "Fork"))
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #endif
        .task { await load() }
    }

    private func row(_ row: WorkoutRow) -> some View {
        let seconds = Int(row.durationS ?? Double(row.endTs - row.startTs))
        return HStack {
            Text(runDate(row.startTs))
            Spacer(minLength: NoopMetrics.space2)
            Text([row.distanceM.map { ForkText.localizedDecimal(UnitFormatter.distanceFromMeters($0, system: distanceSystem)) },
                  ActiveWorkoutClock.clock(seconds)].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(StrandPalette.textSecondary)
        }
    }

    private var distanceSystem: UnitSystem {
        let d = UserDefaults.standard
        return UnitPrefs.resolveDistance(
            system: d.string(forKey: UnitPrefs.systemKey).flatMap(UnitSystem.init) ?? .metric,
            override: d.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
    }

    private func load() async {
        let rows = await repo.workoutRows()
        var health: [WorkoutRow] = []
        if let store = await repo.storeHandle(), let first = rows.last?.startTs, let last = rows.first?.endTs {
            health = (try? await store.workouts(deviceId: WorkoutSource.appleHealthSource,
                                                from: first - 12 * 3600, to: last, limit: 5000)) ?? []
        }
        candidates = ForkGhost.candidates(rows: rows, healthRows: health) {
            UserDefaults.standard.object(forKey: RoutePointStore.defaultsKey(for: $0)) != nil
        }
    }
}

// MARK: - Live card

struct ForkGhostCard: View {
    @ObservedObject var recorder: GpsWorkoutRecorder
    let reference: ForkGhost.Reference
    let paused: Bool
    /// The last comparison, kept on screen past the reference's end.
    @State private var held: Double?

    /// Under this the distance is mostly GPS scatter.
    private static let startMeters = 50.0
    private static let staleFixSeconds = 10.0

    private var current: Double? {
        guard let clock = recorder.ghostClock, recorder.distanceM >= Self.startMeters else { return nil }
        return reference.run.delta(liveSeconds: clock.seconds, atMeters: recorder.distanceM)
    }

    var body: some View {
        // Ticks so that a silent GPS shows up; the figure itself only moves with a new fix.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            card(now: context.date)
        }
        .onAppear { held = current }
        .onChangeCompat(of: current) { if let value = $0 { held = value } }
    }

    private func status(now: Date) -> String {
        if recorder.locationDenied { return String(localized: "Location not allowed", table: "Fork") }
        if paused { return String(localized: "Paused") }
        if recorder.distanceM > reference.run.totalMeters {
            return String(localized: "Reference finished", table: "Fork")
        }
        guard let clock = recorder.ghostClock,
              now.timeIntervalSince1970 - Double(clock.lastFixMs) / 1000 <= Self.staleFixSeconds
        else { return String(localized: "Waiting for GPS", table: "Fork") }
        if recorder.distanceM < Self.startMeters {
            return String(localized: "The comparison starts after 50 m", table: "Fork")
        }
        return String(localized: "Against your run of \(runDate(reference.refStartTs))", table: "Fork")
    }

    /// The comparison in words; `spoken` spells out the unit for VoiceOver.
    private func phrase(_ seconds: Int, spoken: Bool) -> String {
        if seconds < 0 {
            return spoken ? String(localized: "\(-seconds) seconds ahead", table: "Fork")
                : String(localized: "\(-seconds) s ahead", table: "Fork")
        }
        if seconds > 0 {
            return spoken ? String(localized: "\(seconds) seconds behind", table: "Fork")
                : String(localized: "\(seconds) s behind", table: "Fork")
        }
        return String(localized: "Level", table: "Fork")
    }

    private func card(now: Date) -> some View {
        let delta = current ?? held
        let whole = delta.map { Int($0.rounded()) }
        let note = status(now: now)
        let tint: Color = switch whole {
        case .some(let s) where s < 0: StrandPalette.statusPositive
        case .some(let s) where s > 0: StrandPalette.statusCritical
        default: StrandPalette.textPrimary
        }
        return NoopCard(padding: NoopMetrics.cardInnerPadding, tint: tint) {
            VStack(spacing: NoopMetrics.space1) {
                Text(String(localized: "Ghost run", table: "Fork"))
                    .font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .textCase(.uppercase)
                if let whole {
                    HStack(spacing: NoopMetrics.space2) {
                        Image(systemName: whole < 0 ? "arrow.up.circle.fill"
                              : whole > 0 ? "arrow.down.circle.fill" : "equal.circle.fill")
                        Text(phrase(whole, spoken: false))
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .font(StrandFont.number(34))
                    .foregroundStyle(tint)
                }
                Text(note)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
        // One stop, read when focused; nothing is announced on each fix.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(localized: "Ghost run", table: "Fork")))
        .accessibilityValue(Text([whole.map { phrase($0, spoken: true) }, note].compactMap { $0 }
            .joined(separator: ", ")))
    }
}
