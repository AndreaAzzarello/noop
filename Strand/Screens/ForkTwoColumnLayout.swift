import SwiftUI
import StrandDesign

// fork: Today in two columns on wide screens (iPhone Duo inner display, iPad). One layout over the same
// children as the single column, so folding moves the cards without rebuilding them (#519/#198).

/// What the iOS tab shell tells Liquid Today about its width. The default is the single column (macOS, sheets).
struct ForkTodayColumns: Equatable {
    var two = false
    /// Horizontal scroll-content margin for Today's own scroll view.
    var margin: CGFloat = 0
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
    func forkLeadingColumn() -> some View { layoutValue(key: ForkLeadingColumnKey.self, value: true) }
}

/// Two columns filled in child order, no height balancing (cards would jump as they load or expand).
/// With one column empty, a single centred readable column.
struct ForkTwoColumnLayout: Layout {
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
        let half = max(0, (width - spacing) / 2)
        func height(_ subview: LayoutSubview, _ width: CGFloat) -> CGFloat {
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        let filled = Set(subviews.filter { height($0, half) > 0 }.map { $0[ForkLeadingColumnKey.self] })
        let two = filled.count == 2
        let column = two ? half : min(width, NoopMetrics.readableContentWidth)
        var next: [Bool: CGFloat] = [:]
        return subviews.map { subview in
            let leading = two && subview[ForkLeadingColumnKey.self]
            let x = two ? (leading ? 0 : half + spacing) : (width - column) / 2
            let y = next[leading] ?? 0
            let frame = CGRect(x: x, y: y, width: column, height: height(subview, column))
            next[leading] = frame.maxY + spacing
            return frame
        }
    }
}
