import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopProtocol
import WhoopStore

// MARK: - Split workout
//
// Cuts one saved workout into two at a chosen time, over the zone-coloured heart-rate curve of the whole session.
// The logic lives in `WorkoutSplit` (pure) and `Repository.splitWorkout` (writes the new row first, so a failure
// leaves the original untouched). Opened from the pencil sheet and from a Workouts row's ••• menu.
// Design-system only: StrandPalette / StrandFont / NoopMetrics.

struct WorkoutSplitSheet: View {

    let row: WorkoutRow
    /// Called once the split is saved and the rows refreshed, before the sheet closes.
    let onSplit: () -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @Environment(\.dismiss) private var dismiss

    @State private var samples: [HRSample] = []
    @State private var loaded = false
    @State private var cut: Date
    @State private var working = false
    @State private var failed = false
    @State private var pointsMemo = SheetMemo<[TrendPoint]>()

    private let range: ClosedRange<Int>?

    init(row: WorkoutRow, onSplit: @escaping () -> Void) {
        self.row = row
        self.onSplit = onSplit
        let allowed = WorkoutSplit.cutRange(for: row)
        range = allowed
        // Start in the middle of the session, on a whole minute.
        let mid = ((allowed?.lowerBound ?? row.startTs) + (allowed?.upperBound ?? row.endTs)) / 2
        _cut = State(initialValue: Date(timeIntervalSince1970: TimeInterval(mid - mid % 60)))
    }

    // MARK: Derived

    /// The cut as whole seconds, held inside the allowed range whatever the picker hands back.
    private var cutSec: Int {
        let raw = Int(cut.timeIntervalSince1970)
        guard let range else { return raw }
        return min(max(raw, range.lowerBound), range.upperBound)
    }

    private var pickerRange: ClosedRange<Date> {
        let lo = range?.lowerBound ?? row.startTs, hi = range?.upperBound ?? row.endTs
        return Date(timeIntervalSince1970: TimeInterval(lo))...Date(timeIntervalSince1970: TimeInterval(hi))
    }

    private var points: [TrendPoint] {
        pointsMemo.value(for: "\(samples.count)") {
            samples
                .filter { $0.ts >= row.startTs && $0.ts <= row.endTs }
                .map { TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: Double($0.bpm)) }
        }
    }

    private var canSplit: Bool { range != nil && !working }

    // MARK: Body

    var body: some View {
        #if os(macOS)
        content
            .padding(NoopMetrics.space6)
            .frame(width: 460)
            .background(NoopChromeSurface())
        #else
        ScrollView { content.padding(NoopMetrics.space6) }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxWidth: .infinity)
            .noopSheetPresentation(largeFirst: true)
            .presentationBackground(StrandPalette.surfaceBase)
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space5) {
            header
            chartCard
            field(String(localized: "Split at", table: "Fork")) {
                DatePicker("", selection: $cut, in: pickerRange, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            field(String(localized: "First part", table: "Fork")) {
                Text(summary(from: row.startTs, to: cutSec))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            field(String(localized: "Second part", table: "Fork")) {
                Text(summary(from: cutSec, to: row.endTs))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Text("Both parts keep the sport. Effort and calories are recalculated from the heart rate of each part.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if failed {
                Text("Couldn't split this workout. Nothing was changed.", tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .task { await load() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: NoopMetrics.space3) {
            Image(systemName: "scissors")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.accent)
                .frame(width: 30, height: 30)
                .background(StrandPalette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            Text("Split workout", tableName: "Fork")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
        }
    }

    @ViewBuilder private var chartCard: some View {
        let pts = points
        let values = pts.map(\.value)
        let lo = max(0, (values.min() ?? 60) - 8)
        let hi = (values.max() ?? 180) + 8
        let timeFmt = AppClock.hourMinuteFormatter()
        ChartCard(
            title: "HEART RATE",
            trailing: row.avgHr.map { String(localized: "avg \($0)") },
            tint: StrandPalette.effortColor
        ) {
            if pts.count > 1 {
                ZoneColoredHRChart(
                    points: pts,
                    zoneSet: profile.hrZoneSet,
                    valueRange: lo...hi,
                    valueFormat: { String(localized: "\(Int($0.rounded())) bpm") },
                    dateFormat: { timeFmt.string(from: $0) },
                    accessibilityLabel: String(localized: "Heart rate"),
                    workoutTimeAxis: Date(timeIntervalSince1970: TimeInterval(row.startTs))...Date(timeIntervalSince1970: TimeInterval(row.endTs))
                )
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
        } footer: {
            ChartFooter([("Duration", String(localized: "\(max(0, (row.endTs - row.startTs) / 60)) min"))])
        }
    }

    private var actions: some View {
        Button {
            confirm()
        } label: {
            Label(String(localized: "Split", table: "Fork"), systemImage: "scissors").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(StrandPalette.accent)
        .disabled(!canSplit)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).strandOverline()
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "HH:mm-HH:mm · 56 min · avg 97" for one part; the average is left out when no readings cover it.
    private func summary(from a: Int, to b: Int) -> String {
        let fmt = AppClock.hourMinuteFormatter()
        let times = "\(fmt.string(from: Date(timeIntervalSince1970: TimeInterval(a))))-\(fmt.string(from: Date(timeIntervalSince1970: TimeInterval(b))))"
        var parts = [times, String(localized: "\(max(0, (b - a) / 60)) min")]
        if let avg = DetectedWorkoutReview.stats(samples: samples, start: a, end: b)?.avgBpm {
            parts.append(String(localized: "avg \(avg)"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func load() async {
        samples = await repo.hrSamples(from: row.startTs, to: row.endTs, limit: 50_000)
        loaded = true
    }

    private func confirm() {
        let t = cutSec
        working = true
        failed = false
        Task {
            if await repo.splitWorkout(row, at: t) {
                // Rescore each part from the strap's heart rate straight away, as after a merge or an add.
                await intelligence.analyzeRecent()
                await repo.refresh()
                onSplit()
                dismiss()
            } else {
                working = false
                failed = true
            }
        }
    }
}
