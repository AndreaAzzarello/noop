import Foundation
import StrandAnalytics

/// fork: the two week means shown in place of a percentage (`WeeklyMetricSummary.hasSmallPercentBase`), on the
/// user's Effort scale.
enum ForkSmallBaseText {
    static func values(_ s: WeeklyMetricSummary, effortScale: EffortScale) -> (previous: String, current: String) {
        func text(_ v: Double) -> String {
            s.metric == .effort ? ForkText.localizedDecimal(UnitFormatter.effortDisplay(v, scale: effortScale)) : "\(Int(v.rounded()))"
        }
        return (text(s.weekOverWeek.previous.mean), text(s.weekOverWeek.current.mean))
    }
}
