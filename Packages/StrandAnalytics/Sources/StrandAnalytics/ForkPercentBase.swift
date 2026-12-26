/// fork: when a week-over-week percentage is not worth printing. Off a previous mean smaller than one typical
/// day-to-day swing (`WeeklyMetric.typicalSpread`: 12 points for the scores, 4 bpm, 8 ms), a percentage explodes
/// ("up 361%" for 5 → 23), so the two values are shown instead. Judged on the stored scale.
// ponytail: reuses `typicalSpread` as the threshold; give it its own constant if the two ever need to differ.
extension WeeklyMetricSummary {
    public var hasSmallPercentBase: Bool {
        weekOverWeek.previous.n > 0 && weekOverWeek.previous.mean < metric.typicalSpread
    }
}
