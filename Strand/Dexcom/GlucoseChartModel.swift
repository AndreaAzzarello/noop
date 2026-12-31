import Foundation
import StrandDesign

/// One reading placed on the glucose chart. `segment` changes across a gap, so the line breaks there instead of
/// being drawn through the missing readings.
struct GlucosePlotPoint: Identifiable, Equatable {
    let date: Date
    let mgdl: Int
    let segment: String
    /// Alone in its segment: no line can show it, so the chart draws it as a dot.
    let isIsolated: Bool
    var id: Date { date }
}

/// Pure layout and wording behind the glucose card and chart, cross-platform so it is unit-tested on the macOS host.
enum GlucoseChartModel {

    /// A step longer than this breaks the line: 1.5x the 5-minute cadence, so normal jitter in the cadence never does.
    static let gapSeconds = 450
    /// Below and above this the G7 reports no number, only LOW / HIGH.
    static let displayFloor = 40
    static let displayCeiling = 400

    /// The readings inside the last `hours`, oldest first, with their line segments.
    static func points(_ readings: [GlucoseReading], hours: Int, now: Date) -> [GlucosePlotPoint] {
        points(readings, in: now.addingTimeInterval(-Double(hours) * 3600)...now)
    }

    /// The readings inside `window`, oldest first, with their line segments.
    static func points(_ readings: [GlucoseReading], in window: ClosedRange<Date>) -> [GlucosePlotPoint] {
        let shown = readings.filter { window.contains($0.date) }.sorted { $0.date < $1.date }
        let segments = hrGapSegments(bucketTs: shown.map { Int($0.date.timeIntervalSince1970) }, bucketSeconds: gapSeconds)
        var counts: [String: Int] = [:]
        for s in segments { counts[s, default: 0] += 1 }
        return zip(shown, segments).map {
            GlucosePlotPoint(date: $0.date, mgdl: $0.mgdl, segment: $1, isIsolated: counts[$1] == 1)
        }
    }

    /// The real reading under a finger at `date`, oldest-first `points` as `points(_:in:)` returns them: never an
    /// interpolated value. Between two readings of one segment, the nearer. Inside a gap only a reading within
    /// `tolerance` (at most a third of the gap, so its middle stays empty). Past either end, that end within a gap.
    static func reading(at date: Date, in points: [GlucosePlotPoint], tolerance: TimeInterval) -> GlucosePlotPoint? {
        func distance(_ p: GlucosePlotPoint) -> TimeInterval { abs(p.date.timeIntervalSince(date)) }
        guard let after = points.firstIndex(where: { $0.date >= date }) else {
            return points.last.flatMap { distance($0) <= TimeInterval(gapSeconds) ? $0 : nil }
        }
        let b = points[after]
        guard after > 0 else { return distance(b) <= TimeInterval(gapSeconds) ? b : nil }
        let a = points[after - 1]
        let nearest = distance(a) <= distance(b) ? a : b
        if a.segment == b.segment { return nearest }
        return distance(nearest) <= min(tolerance, b.date.timeIntervalSince(a.date) / 3) ? nearest : nil
    }

    /// Whether a finger is reading a glucose chart, or just stopped: Today's day swipe stays out of the way.
    /// `endedAt` because the swipe decides on the same finger-up that ends the reading, in no promised order.
    struct ScrubLatch {
        private(set) var active = false
        private(set) var endedAt: Date?

        mutating func set(_ on: Bool, now: Date) {
            if active && !on { endedAt = now }
            active = on
        }

        func blocksSwipe(now: Date) -> Bool {
            active || endedAt.map { now.timeIntervalSince($0) < 0.3 } ?? false
        }
    }

    @MainActor static var scrubLatch = ScrubLatch()

    /// The y range in mg/dL: the target band and the data with some air, on a 20 mg/dL grid, inside 40...400.
    static func yDomain(_ points: [GlucosePlotPoint], targets: ClosedRange<Int>) -> ClosedRange<Int> {
        let lo = min(points.map(\.mgdl).min() ?? targets.lowerBound, targets.lowerBound) - 20
        let hi = max(points.map(\.mgdl).max() ?? targets.upperBound, targets.upperBound) + 20
        let floor = max(displayFloor, Int((Double(lo) / 20).rounded(.down)) * 20)
        let ceiling = min(displayCeiling, Int((Double(hi) / 20).rounded(.up)) * 20)
        return floor...max(ceiling, floor + 20)
    }

    struct Summary: Equatable {
        let min: Int
        let max: Int
        /// Share of the readings inside the target range, 0...100.
        let inRangePercent: Int
    }

    static func summary(_ points: [GlucosePlotPoint], targets: ClosedRange<Int>) -> Summary? {
        let values = points.map(\.mgdl)
        guard let lo = values.min(), let hi = values.max() else { return nil }
        let inRange = values.filter { targets.contains($0) }.count
        return Summary(min: lo, max: hi, inRangePercent: Int((Double(inRange) * 100 / Double(values.count)).rounded()))
    }

    /// The number as shown, or "Low" / "High" beyond what the sensor reports as a number.
    static func displayValue(_ mgdl: Int, unit: GlucoseUnit, locale: Locale = .current) -> String {
        if mgdl < displayFloor { return String(localized: "Low", table: "Fork", comment: "Glucose below the sensor's numeric range (G7 LOW).") }
        if mgdl > displayCeiling { return String(localized: "High", table: "Fork", comment: "Glucose above the sensor's numeric range (G7 HIGH).") }
        return unit.format(mgdl, locale: locale)
    }

    /// Whether the number is a value (with a unit) rather than "Low" / "High".
    static func isNumeric(_ mgdl: Int) -> Bool { (displayFloor...displayCeiling).contains(mgdl) }

    static func spokenUnit(_ unit: GlucoseUnit) -> String {
        switch unit {
        case .mgdl: return String(localized: "milligrams per deciliter", table: "Fork", comment: "VoiceOver: the mg/dL unit spoken in full.")
        case .mmol: return String(localized: "millimoles per liter", table: "Fork", comment: "VoiceOver: the mmol/L unit spoken in full.")
        }
    }

    /// "Glucose 142 milligrams per deciliter, steady, 3 minutes ago": value, arrow and age read as one element.
    static func valueAccessibilityLabel(_ reading: GlucoseReading, unit: GlucoseUnit, now: Date,
                                        locale: Locale = .current) -> String {
        let value = displayValue(reading.mgdl, unit: unit, locale: locale)
        let amount = isNumeric(reading.mgdl) ? "\(value) \(spokenUnit(unit))" : value
        var parts = [String(localized: "Glucose \(amount)", table: "Fork", comment: "VoiceOver: glucose value with its unit spoken in full.")]
        if let trend = reading.trend.accessibilityLabel { parts.append(trend) }
        parts.append(age(of: reading.date, now: now, style: .full, locale: locale))
        return parts.joined(separator: ", ")
    }

    /// "Last 6 hours: minimum 85, maximum 190, 82% in range".
    static func chartAccessibilityLabel(_ points: [GlucosePlotPoint], hours: Int, targets: ClosedRange<Int>,
                                        unit: GlucoseUnit, locale: Locale = .current) -> String {
        guard let s = summary(points, targets: targets) else {
            return String(localized: "Last \(hours) hours: no readings", table: "Fork", comment: "VoiceOver: glucose chart with no readings in the window.")
        }
        let lo = displayValue(s.min, unit: unit, locale: locale)
        let hi = displayValue(s.max, unit: unit, locale: locale)
        return String(localized: "Last \(hours) hours: minimum \(lo), maximum \(hi), \(s.inRangePercent)% in range",
                      table: "Fork", comment: "VoiceOver: glucose chart summary. Window hours, lowest value, highest value, share in the target range.")
    }

    /// "3 min ago" (abbreviated, on screen) or "3 minutes ago" (full, for VoiceOver), in the user's language.
    static func age(of date: Date, now: Date, style: RelativeDateTimeFormatter.UnitsStyle,
                    locale: Locale = .current) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = style
        f.dateTimeStyle = .numeric
        // Whole minutes: a reading from 40 s ago is "0 minutes ago", never "in 20 seconds" from clock skew.
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        return f.localizedString(from: DateComponents(minute: -minutes))
    }
}
