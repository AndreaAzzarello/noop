import SwiftUI
import StrandAnalytics
import StrandDesign

/// fork: "your normal range" on a metric's detail screen. Typical is the same baseline the chart's line uses; the
/// two ends are the band `VitalBands` already calls in range (±`sigmaK` sigma), kept inside the metric's
/// physiological bounds. A computed band, not recorded extremes, and the card says so.
enum ForkNormalRange {

    enum State: Equatable {
        case ready(typical: Double, low: Double, high: Double)
        case needs(nights: Int)
    }

    /// Only the night signals with a single scale: skin temperature mixes two, SpO2 is judged on a fixed range.
    static func cfg(for key: String) -> MetricCfg? {
        switch key {
        case "hrv": return Baselines.hrvCfg
        case "rhr": return Baselines.restingHRCfg
        case "resp_rate": return Baselines.respCfg
        default: return nil
        }
    }

    static func state(values: [Double], cfg: MetricCfg) -> State {
        let s = Baselines.foldHistory(values.map { $0 }, cfg: cfg)
        guard s.trusted else { return .needs(nights: max(1, Baselines.minNightsTrust - s.nValid)) }
        let half = VitalBands.sigmaK * Baselines.sigma(s)
        return .ready(typical: s.baseline,
                      low: max(cfg.minVal, s.baseline - half),
                      high: min(cfg.maxVal, s.baseline + half))
    }
}

struct ForkNormalRangeCard: View {
    let state: ForkNormalRange.State
    let format: (Double) -> String

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                Text("Your normal range", tableName: "Fork")
                    .strandOverline()
                    .accessibilityAddTraits(.isHeader)
                switch state {
                case let .ready(typical, low, high):
                    Text("Typical \(format(typical)), usually between \(format(low)) and \(format(high))", tableName: "Fork")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("A band computed from your own baseline, not your recorded extremes.", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                case let .needs(nights):
                    Text("Nights still needed to work out your range: \(nights)", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
