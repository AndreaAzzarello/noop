import StrandDesign
import SwiftUI
import WidgetKit

// fork: the personal goals widget (G04b). One App Group read, no database, no maths beyond the bar fraction.

// MARK: - Timeline

struct ForkGoalsEntry: TimelineEntry {
    let date: Date
    let snapshot: ForkGoalsWidgetSnapshot?
}

struct ForkGoalsProvider: TimelineProvider {
    func placeholder(in context: Context) -> ForkGoalsEntry {
        ForkGoalsEntry(date: Date(), snapshot: .sample(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (ForkGoalsEntry) -> Void) {
        let now = Date()
        completion(ForkGoalsEntry(date: now, snapshot: context.isPreview ? .sample(now: now) : ForkGoalsWidgetSnapshot.load()))
    }

    /// Content changes only when the app writes it (which reloads this kind) or at midnight, when steps, and on
    /// a Monday the week rows too, turn "—" by themselves. So: an entry now, one at the next midnight, and
    /// the next timeline at that midnight, about one system-driven reload a day.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ForkGoalsEntry>) -> Void) {
        let now = Date()
        let snapshot = ForkGoalsWidgetSnapshot.load()
        let midnight = ForkGoalsWidgetSnapshot.nextMidnight(after: now)
        completion(Timeline(entries: [ForkGoalsEntry(date: now, snapshot: snapshot),
                                      ForkGoalsEntry(date: midnight, snapshot: snapshot)],
                            policy: .after(midnight)))
    }
}

// MARK: - View

struct ForkGoalsView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: ForkGoalsEntry

    private var style: ForkStyle { ForkStyle(rendering) }
    private var rows: [ForkGoalsWidgetSnapshot.Row] { entry.snapshot?.rows(now: entry.date) ?? [] }
    private var title: String { entry.snapshot.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? FL.s("Goals") }

    var body: some View {
        Group {
            if rows.isEmpty {
                Text(FL.s("Set goals in Settings"))
                    .font(.system(size: 12))
                    .foregroundStyle(style.secondary)
                    .multilineTextAlignment(.center)
            } else if family == .accessoryRectangular {
                rectangular
            } else {
                card
            }
        }
        .containerBackground(StrandPalette.surfaceBase, for: .widget)
    }

    // MARK: systemSmall / systemMedium

    private var card: some View {
        // Large accessibility text: two rows fit a small widget, the rest would clip.
        let shown = family == .systemSmall && typeSize >= .accessibility1 ? Array(rows.prefix(2)) : rows
        return VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(style.secondary)
            ForEach(shown, id: \.kind) { row in bar(row) }
            if shown.count < rows.count {
                Text("+\(rows.count - shown.count)").font(.system(size: 11)).foregroundStyle(style.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bar(_ row: ForkGoalsWidgetSnapshot.Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: Self.symbol(row.kind)).font(.system(size: 10)).foregroundStyle(style.domain(Self.color(row.kind)))
                if family == .systemMedium {
                    Text(row.label).font(.system(size: 11)).foregroundStyle(style.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if row.isMet { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(style.domain(Self.color(row.kind))) }
                Text("\(row.valueText ?? "—") / \(row.goalText)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(style.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            ProgressBarShape(fraction: row.fraction, fill: style.domain(Self.color(row.kind)), track: style.track)
                .frame(height: 5)
            if family == .systemMedium, let note = row.note {
                Text(note).font(.system(size: 10)).foregroundStyle(style.tertiary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.label)
        .accessibilityValue("\(row.valueText ?? "—") / \(row.goalText)")
    }

    // MARK: accessoryRectangular

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            if rows.count == 1, let row = rows.first {
                Text(row.label).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Gauge(value: row.fraction) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
                Text("\(row.valueText ?? "—") / \(row.goalText)").font(.system(size: 11).monospacedDigit()).lineLimit(1)
            } else {
                ForEach(rows, id: \.kind) { row in
                    HStack(spacing: 4) {
                        Image(systemName: Self.symbol(row.kind)).font(.system(size: 10))
                        Text("\(row.valueText ?? "—") / \(row.goalText)")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if row.isMet { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func symbol(_ kind: ForkGoalsWidgetSnapshot.Kind) -> String {
        switch kind {
        case .steps: return "figure.walk"
        case .zone: return "heart.fill"
        case .strength: return "dumbbell.fill"
        }
    }

    private static func color(_ kind: ForkGoalsWidgetSnapshot.Kind) -> Color {
        switch kind {
        case .steps: return StrandPalette.metricCyan
        case .zone: return StrandPalette.hrZoneColor(5)
        case .strength: return StrandPalette.accent
        }
    }
}

private struct ProgressBarShape: View {
    let fraction: Double
    let fill: AnyShapeStyle
    let track: AnyShapeStyle

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: geo.size.width * fraction)
            }
        }
    }
}

// MARK: - Widget

struct ForkGoalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ForkGoalsWidgetSnapshot.kind, provider: ForkGoalsProvider()) { entry in
            ForkGoalsView(entry: entry)
        }
        .configurationDisplayName(LocalizedStringResource("Goals", table: "ForkWidgets"))
        .description(LocalizedStringResource("Steps today, zones 4-5 minutes and strength sessions this week, against your goals.",
                                             table: "ForkWidgets"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: - Gallery sample

extension ForkGoalsWidgetSnapshot {
    /// Placeholder / gallery figures, measured "now" so no row turns into "—".
    static func sample(now: Date) -> ForkGoalsWidgetSnapshot {
        let day = WidgetSnapshot.localDayNumber(now)
        let week = weekStart(now: now)
        var s = ForkGoalsWidgetSnapshot()
        s.title = FL.s("Goals")
        s.steps = .init(goal: 8_000, label: FL.s("Steps today"), goalText: "8,000", scope: day, value: 5_200, valueText: "5,200")
        s.zone = .init(goal: 75, label: FL.s("Zones 4-5 this week"), goalText: "1 h 15 min", scope: week, value: 40, valueText: "40 min")
        s.strength = .init(goal: 2, label: FL.s("Strength sessions this week"), goalText: "2", scope: week, value: 1, valueText: "1")
        return s
    }
}
