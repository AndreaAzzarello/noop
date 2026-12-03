#if os(iOS)
import SwiftUI
import Charts
import StrandDesign

/// fork: the Today glucose chart. Fixed x window, target band behind the line, the line broken at real gaps and
/// never interpolated across them, and only the out-of-range readings marked.
struct GlucoseChart: View {

    let points: [GlucosePlotPoint]
    let hours: Int
    let now: Date
    let targets: ClosedRange<Int>
    let unit: GlucoseUnit

    /// Compact by default, grown with the axis labels' text size so a large Dynamic Type setting does not squeeze
    /// the plot area, and capped at the full chart height.
    @ScaledMetric(relativeTo: .caption) private var scaledHeight: CGFloat = NoopMetrics.compactChartHeight

    var body: some View {
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let domain = GlucoseChartModel.yDomain(points, targets: targets)
        Chart {
            RectangleMark(xStart: .value("Start", start), xEnd: .value("End", now),
                          yStart: .value("Target low", targets.lowerBound), yEnd: .value("Target high", targets.upperBound))
                .foregroundStyle(StrandPalette.statusPositive.opacity(0.12))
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
        .frame(height: min(scaledHeight, NoopMetrics.chartHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: GlucoseChartModel.chartAccessibilityLabel(points, hours: hours, targets: targets, unit: unit)))
    }

    private func color(for mgdl: Int) -> Color {
        if mgdl < targets.lowerBound { return StrandPalette.statusCritical }
        if mgdl > targets.upperBound { return StrandPalette.statusWarning }
        return StrandPalette.textPrimary
    }
}
#endif
