import SwiftUI
import StrandDesign

// fork: Today in two columns on wide screens (iPhone Duo inner display, iPad). One layout over the same
// children as the single column, so folding moves the cards without rebuilding them (#519/#198).

/// What the iOS tab shell tells Liquid Today about its width. The default is the single column (macOS, sheets).
struct ForkTodayColumns: Equatable {
    var two = false
    /// Horizontal scroll-content margin for Today's own scroll view.
    var margin: CGFloat = 0
    /// The hinge's span in the coordinates of Today's padded column; nil on a screen without one.
    var fold: ClosedRange<CGFloat>?
}

private struct ForkTodayColumnsKey: EnvironmentKey {
    static let defaultValue = ForkTodayColumns()
}

extension EnvironmentValues {
    var forkTodayColumns: ForkTodayColumns {
        get { self[ForkTodayColumnsKey.self] }
        set { self[ForkTodayColumnsKey.self] = newValue }
    }
}

private struct ForkLeadingColumnKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Places this card in the left column. Ignored by a plain stack.
    func forkLeadingColumn(_ leading: Bool = true) -> some View {
        layoutValue(key: ForkLeadingColumnKey.self, value: leading)
    }
}

/// Two columns filled in child order, no height balancing (cards would jump as they load or expand).
/// The gutter sits on the fold when there is one; without a fold and with one column empty, a single
/// centred readable column.
struct ForkTwoColumnLayout: Layout {
    var fold: ClosedRange<CGFloat>?
    var spacing: CGFloat = NoopMetrics.gap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let gutter = NoopMetrics.twoColumnGutter(width: width, fold: fold)
        let leadingWidth = max(0, gutter.lowerBound)
        let trailingWidth = max(0, width - gutter.upperBound)
        func height(_ subview: LayoutSubview, _ width: CGFloat) -> CGFloat {
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        let filled = Set(subviews.filter {
            height($0, $0[ForkLeadingColumnKey.self] ? leadingWidth : trailingWidth) > 0
        }.map { $0[ForkLeadingColumnKey.self] })
        let two = fold != nil || filled.count == 2
        let single = min(width, NoopMetrics.readableContentWidth)
        var next: [Bool: CGFloat] = [:]
        return subviews.map { subview in
            let leading = two && subview[ForkLeadingColumnKey.self]
            let x = two ? (leading ? 0 : gutter.upperBound) : (width - single) / 2
            let column = two ? (leading ? leadingWidth : trailingWidth) : single
            let y = next[leading] ?? 0
            let frame = CGRect(x: x, y: y, width: column, height: height(subview, column))
            next[leading] = frame.maxY + spacing
            return frame
        }
    }
}
