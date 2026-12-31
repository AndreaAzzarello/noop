#if os(iOS)
import SwiftUI
import Charts
import StrandDesign

/// fork: the Today glucose chart. Fixed x window, target band behind the line, the line broken at real gaps and
/// never interpolated across them, and only the out-of-range readings marked.
struct GlucoseChart: View {

    let points: [GlucosePlotPoint]
    /// The x range shown.
    let window: ClosedRange<Date>
    let targets: ClosedRange<Int>
    let unit: GlucoseUnit
    /// A span of the window to shade (a workout), drawn behind the line in a neutral token.
    let band: ClosedRange<Date>?
    /// The window length spoken by the default label; nil with a custom label.
    private let hours: Int?
    private let customLabel: String?

    /// The Today card's chart: the last `hours` hours up to `now`.
    init(points: [GlucosePlotPoint], hours: Int, now: Date, targets: ClosedRange<Int>, unit: GlucoseUnit) {
        self.points = points
        self.window = now.addingTimeInterval(-Double(hours) * 3600)...now
        self.targets = targets
        self.unit = unit
        self.band = nil
        self.hours = hours
        self.customLabel = nil
    }

    /// A chart over an arbitrary window, with an optional shaded span and the VoiceOver label the caller composed.
    init(points: [GlucosePlotPoint], window: ClosedRange<Date>, band: ClosedRange<Date>?, targets: ClosedRange<Int>,
         unit: GlucoseUnit, accessibilityLabel: String) {
        self.points = points
        self.window = window
        self.targets = targets
        self.unit = unit
        self.band = band
        self.hours = nil
        self.customLabel = accessibilityLabel
    }

    /// Compact by default, grown with the axis labels' text size so a large Dynamic Type setting does not squeeze
    /// the plot area, and capped at the full chart height.
    @ScaledMetric(relativeTo: .caption) private var scaledHeight: CGFloat = NoopMetrics.compactChartHeight

    /// Where the held finger is, in the chart's coordinates; nil while nothing is being read.
    @State private var scrubX: CGFloat?

    private func scrub(to x: CGFloat?) {
        GlucoseChartModel.scrubLatch.set(x != nil, now: Date())
        if scrubX == nil && x != nil { StrandHaptic.selection.play() }
        scrubX = x
    }

    var body: some View {
        let start = window.lowerBound
        let now = window.upperBound
        let domain = GlucoseChartModel.yDomain(points, targets: targets)
        Chart {
            RectangleMark(xStart: .value("Start", start), xEnd: .value("End", now),
                          yStart: .value("Target low", targets.lowerBound), yEnd: .value("Target high", targets.upperBound))
                .foregroundStyle(StrandPalette.statusPositive.opacity(0.12))
            if let band {
                RectangleMark(xStart: .value("Session start", band.lowerBound), xEnd: .value("Session end", band.upperBound))
                    .foregroundStyle(StrandPalette.textTertiary.opacity(0.18))
            }
            ForEach(points) { p in
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.mgdl), series: .value("Segment", p.segment))
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            ForEach(points.filter { !targets.contains($0.mgdl) || $0.isIsolated }) { p in
                PointMark(x: .value("Time", p.date), y: .value("Glucose", p.mgdl))
                    .symbolSize(24)
                    .foregroundStyle(color(for: p.mgdl))
            }
        }
        .chartXScale(domain: start...now)
        .chartYScale(domain: domain.lowerBound...domain.upperBound)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel(format: .dateTime.hour())
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [targets.lowerBound, targets.upperBound]) { value in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel {
                    if let mgdl = value.as(Int.self) {
                        Text(verbatim: unit.format(mgdl))
                            .font(StrandFont.captionNumber)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
        }
        .chartOverlay { proxy in scrubOverlay(proxy) }
        .onDisappear { scrub(to: nil) }
        .frame(height: min(scaledHeight, NoopMetrics.chartHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: customLabel ?? GlucoseChartModel.chartAccessibilityLabel(points, hours: hours ?? 0, targets: targets, unit: unit)))
    }

    /// The crosshair and readout, drawn over the chart so nothing moves when they appear.
    private func scrubOverlay(_ proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            let plot = proxy.plotRectCompat(in: geo)
            ZStack(alignment: .topLeading) {
                // Clamped to the plot: the axis labels sit to its right.
                if let finger = scrubX.map({ min(max($0, plot.minX), plot.maxX) }),
                   let date: Date = proxy.value(atX: finger - plot.minX) {
                    readout(at: date, finger: finger, proxy: proxy, plot: plot, container: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .overlay(HoldToScrub(onChange: scrub(to:)))
        }
    }

    @ViewBuilder
    private func readout(at date: Date, finger: CGFloat, proxy: ChartProxy, plot: CGRect, container: CGSize) -> some View {
        // A few points of the screen, so a lone reading stays selectable on a wide window.
        let seconds = window.upperBound.timeIntervalSince(window.lowerBound)
        let tolerance = max(150, seconds * 8 / Double(max(plot.width, 1)))
        if let p = GlucoseChartModel.reading(at: date, in: points, tolerance: tolerance),
           let px = proxy.position(forX: p.date), let py = proxy.position(forY: p.mgdl) {
            let anchor = CGPoint(x: px + plot.minX, y: py + plot.minY)
            let value = GlucoseChartModel.displayValue(p.mgdl, unit: unit)
            CrosshairRule(x: anchor.x, height: container.height)
            HighlightDot(color: color(for: p.mgdl)).position(anchor)
            PositionedTooltip(anchor: anchor, container: container, tooltip: ChartTooltip(
                value: GlucoseChartModel.isNumeric(p.mgdl) ? "\(value) \(unit.symbol)" : value,
                label: p.date.formatted(date: .omitted, time: .shortened), accent: color(for: p.mgdl)))
        } else {
            CrosshairRule(x: finger, height: container.height)
            PositionedTooltip(anchor: CGPoint(x: finger, y: plot.midY), container: container, tooltip: ChartTooltip(
                value: String(localized: "No data", table: "Fork"),
                label: date.formatted(date: .omitted, time: .shortened)))
        }
    }

    private func color(for mgdl: Int) -> Color {
        if mgdl < targets.lowerBound { return StrandPalette.statusCritical }
        if mgdl > targets.upperBound { return StrandPalette.statusWarning }
        return StrandPalette.textPrimary
    }
}

/// Hold, then drag, read through UIKit: a SwiftUI long-press-then-drag claims the touch and stops the page scrolling.
/// A finger that moves before the hold lands fails this recognizer and scrolls.
private struct HoldToScrub: UIViewRepresentable {
    let onChange: (CGFloat?) -> Void

    final class Coordinator: NSObject {
        var onChange: (CGFloat?) -> Void = { _ in }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began, .changed: onChange(g.location(in: g.view).x)
            default: onChange(nil)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.25
        hold.allowableMovement = 8
        view.addGestureRecognizer(hold)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.onChange = onChange }
}
#endif
