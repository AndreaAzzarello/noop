import SwiftUI
import StrandDesign

// MARK: - Calendar day rings
//
// The marks inside a calendar cell. Plain trimmed circles with no `animatableData` and animation
// explicitly disabled, because a month renders up to 42 of them and a page change must not tween.
// `RecoveryRing` / `StrainGauge` are built for one hero each and are far too heavy here.

/// One progress ring: a hairline track and a fill proportional to `fraction` (0...1), starting at 12
/// o'clock. A nil fraction draws nothing at all, so a day without data shows only its number.
struct CalendarRing: View {
    let fraction: Double?
    let color: Color
    var diameter: CGFloat = NoopMetrics.calendarRingDiameter
    var stroke: CGFloat = NoopMetrics.calendarRingStroke

    var body: some View {
        ZStack {
            if let fraction {
                Circle()
                    .stroke(StrandPalette.hairline, lineWidth: stroke)
                Circle()
                    .trim(from: 0, to: min(max(fraction, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        // Inset by half the stroke so the outer edge sits exactly on `diameter`.
        .padding(stroke / 2)
        .frame(width: diameter, height: diameter)
        .transaction { $0.animation = nil }
    }
}

/// Three concentric rings for the "All" tab: Charge outside, Effort in the middle, Rest inside. A
/// missing value leaves its ring out entirely. At cell size this reads as an overall shape, not a
/// precise value; the exact numbers live in VoiceOver and the day sheet.
struct CalendarStackedRings: View {
    let values: CalendarDayValues
    var diameter: CGFloat = NoopMetrics.calendarStackedRingDiameter
    var stroke: CGFloat = NoopMetrics.calendarRingStroke
    var gap: CGFloat = NoopMetrics.calendarRingGap
    /// When true the outer Charge ring takes the day's recovery colour, as the Today hero does. Off by
    /// default so the compact (Trends) calendar keeps its flat Charge colour.
    var chargeFollowsScore: Bool = false

    /// The colour of the outer Charge ring: the single `CalendarCellMark.color` resolver when it follows the
    /// score, the flat Charge colour otherwise.
    static func chargeRingColor(value: Double?, followsScore: Bool) -> Color {
        followsScore ? CalendarCellMark.color(.charge, value: value) : StrandPalette.chargeColor
    }

    var body: some View {
        let step = (stroke + gap) * 2
        ZStack {
            ring(values.charge, .charge,
                 Self.chargeRingColor(value: values.charge, followsScore: chargeFollowsScore), diameter)
            ring(values.effort, .effort, StrandPalette.effortColor, diameter - step)
            ring(values.rest, .rest, StrandPalette.restColor, diameter - step * 2)
        }
        .frame(width: diameter, height: diameter)
        .transaction { $0.animation = nil }
    }

    private func ring(_ value: Double?, _ metric: CalendarMetric, _ color: Color, _ size: CGFloat) -> some View {
        CalendarRing(fraction: value.map { CalendarMonthBuilder.fraction($0, metric: metric) },
                     color: color, diameter: size, stroke: stroke)
    }
}

/// The ring a cell shows for `metric`: the stacked rings for `all`, otherwise one ring in the metric's
/// colour. Charge alone follows the value along the recovery ramp, as the Today hero does.
struct CalendarCellMark: View {
    let values: CalendarDayValues
    let metric: CalendarMetric
    /// The mark's frame and ring stroke. The defaults are the compact grid's (Trends); the roomy calendar
    /// passes its larger size and heavier stroke.
    var diameter: CGFloat = NoopMetrics.calendarStackedRingDiameter
    var stroke: CGFloat = NoopMetrics.calendarRingStroke
    /// Forwarded to the "All" stacked rings; the roomy Today calendar turns it on.
    var chargeFollowsScore: Bool = false

    var body: some View {
        switch metric {
        case .all:
            CalendarStackedRings(values: values, diameter: diameter, stroke: stroke,
                                 chargeFollowsScore: chargeFollowsScore)
        case .charge, .effort, .rest:
            let value = values.value(for: metric)
            // A single ring sits inside the same frame as the stacked mark, a fixed inset smaller.
            let inset = NoopMetrics.calendarStackedRingDiameter - NoopMetrics.calendarRingDiameter
            CalendarRing(fraction: value.map { CalendarMonthBuilder.fraction($0, metric: metric) },
                         color: Self.color(metric, value: value),
                         diameter: diameter - inset, stroke: stroke)
                .frame(width: diameter, height: diameter)
        }
    }

    static func color(_ metric: CalendarMetric, value: Double?) -> Color {
        switch metric {
        case .charge: return value.map(StrandPalette.recoveryColor) ?? StrandPalette.chargeColor
        case .effort: return StrandPalette.effortColor
        case .rest: return StrandPalette.restColor
        case .all: return StrandPalette.accent
        }
    }
}
