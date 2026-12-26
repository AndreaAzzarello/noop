import Foundation

/// fork: what the Trends averages card may say about its window. That card follows the range selector (not the
/// Monday-Sunday week of the rings above it), and each metric widens on its own when the range holds no reading.
// ponytail: labels only. The rings and this card still read Rest from two sources; unify them if they diverge.
enum ForkPeriodCaption {

    /// The selected window's own caption only when every shown metric was read over it; otherwise a caption that
    /// claims no number of days.
    static func text(selectedCaption: String, selected: TrendsView.Range, shown: [TrendsView.Range]) -> String {
        shown.allSatisfy { $0 == selected }
            ? selectedCaption
            : String(localized: "Latest available readings", table: "Fork")
    }
}
