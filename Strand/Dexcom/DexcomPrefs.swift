import Foundation

/// How glucose is displayed. Readings stay in mg/dL; mmol/L is a display conversion only.
enum GlucoseUnit: String, CaseIterable, Sendable {
    case mgdl, mmol

    /// mg/dL per mmol/L. 18.0, the factor `MarkerEditorView` already uses, so the app converts glucose one way.
    static let mgdlPerMmol = 18.0

    func value(_ mgdl: Int) -> Double {
        self == .mgdl ? Double(mgdl) : Double(mgdl) / Self.mgdlPerMmol
    }

    /// The number as shown: whole mg/dL, or mmol/L with one decimal in the user's locale.
    func format(_ mgdl: Int, locale: Locale = .current) -> String {
        switch self {
        case .mgdl: return mgdl.formatted(.number.locale(locale))
        case .mmol: return value(mgdl).formatted(.number.precision(.fractionLength(1)).locale(locale))
        }
    }

    var symbol: String { self == .mgdl ? "mg/dL" : "mmol/L" }
}

/// Dexcom settings in `UserDefaults`. Nothing secret lives here (the account is in the Keychain) and none of these
/// keys is in the `.noopbak` whitelist: a restored backup never re-enables a cloud link on another device.
enum DexcomPrefs {
    static let enabledKey = "dexcom.enabled"
    static let regionKey = "dexcom.region"
    static let unitKey = "dexcom.unit"
    static let targetLowKey = "dexcom.targetLow"
    static let targetHighKey = "dexcom.targetHigh"
    static let chartHoursKey = "dexcom.chartHours"
    /// Set when Share refused the account (wrong credentials or locked). Survives a relaunch, so no automatic
    /// attempt is made again until the user acts in Settings.
    static let authBlockedKey = "dexcom.authBlocked"
    /// Whether the Night card on Today carries the "Glucose last night" section. Only matters while the glucose card is
    /// shown. Like every Dexcom key it stays out of the `.noopbak` whitelist.
    static let nightCardKey = "dexcom.nightCard"

    static let defaultTargetLow = 70
    static let defaultTargetHigh = 180
    static let targetLowRange = 60...100
    static let targetHighRange = 120...250
    static let targetStep = 5
    static let chartHoursOptions = [3, 6, 12, 24]
    static let defaultChartHours = 6

    /// The one answer to "does the glucose card show": used by the Today feature stack AND by the card, so the
    /// two cannot disagree. `linked` is evaluated only when `enabled`, so the off state never reads the Keychain.
    static func showsCard(enabled: Bool, linked: @autoclosure () -> Bool) -> Bool { enabled && linked() }

    static func enabled(_ d: UserDefaults = .standard) -> Bool { d.bool(forKey: enabledKey) }

    static func region(_ d: UserDefaults = .standard, locale: Locale = .current) -> DexcomRegion {
        d.string(forKey: regionKey).flatMap(DexcomRegion.init(rawValue:)) ?? .default(for: locale)
    }

    static func unit(_ d: UserDefaults = .standard) -> GlucoseUnit {
        d.string(forKey: unitKey).flatMap(GlucoseUnit.init(rawValue:)) ?? .mgdl
    }

    static func chartHours(_ d: UserDefaults = .standard) -> Int {
        let h = d.integer(forKey: chartHoursKey)
        return chartHoursOptions.contains(h) ? h : defaultChartHours
    }

    /// The target range, always valid: each bound inside its range and low strictly below high.
    static func targets(_ d: UserDefaults = .standard) -> ClosedRange<Int> {
        let low = d.object(forKey: targetLowKey) as? Int ?? defaultTargetLow
        let high = d.object(forKey: targetHighKey) as? Int ?? defaultTargetHigh
        return clampedTargets(low: low, high: high)
    }

    static func clampedTargets(low: Int, high: Int) -> ClosedRange<Int> {
        let l = min(max(low, targetLowRange.lowerBound), targetLowRange.upperBound)
        let h = min(max(high, targetHighRange.lowerBound), targetHighRange.upperBound)
        // The two ranges do not overlap today; the guard keeps the invariant if they ever do.
        return l < h ? l...h : defaultTargetLow...defaultTargetHigh
    }

    static func authBlocked(_ d: UserDefaults = .standard) -> Bool { d.bool(forKey: authBlockedKey) }

    /// On unless the user turned it off.
    static func nightCard(_ d: UserDefaults = .standard) -> Bool { d.object(forKey: nightCardKey) as? Bool ?? true }
}
