import Foundation
import StrandAnalytics

/// fork: a Lab Book value for the screen. `value` itself stays POSIX: its strings are shared with Android and
/// the Coach context.
extension LabBookFormat {
    static func shown(_ v: Double, key: String, locale: Locale = AppLanguage.activeLocale) -> String {
        ForkText.localizedDecimal(value(v, key: key), locale: locale)
    }
}

/// fork: whole localized sentences from the `Fork` table, for text upstream glues together in English word order.
/// `bundle` is a parameter so tests can read the Italian entries.
enum ForkText {

    /// A Lab Book catalog name in the app language, for DISPLAY only: the stored marker key never changes.
    static func markerName(_ english: String, bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: english, value: english, table: "Fork")
    }

    /// True when `query` is part of the marker's key, of its English name or of the one on screen.
    static func markerMatches(key: String, english: String, query: String, bundle: Bundle = .main) -> Bool {
        [key, english, markerName(english, bundle: bundle)]
            .contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Workouts hero headline: one whole sentence per range, so the Italian demonstrative agrees with its noun.
    /// `days` is the range's window length, nil for the whole log.
    static func effortHeadline(days: Int?, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch days {
        case 7: return t("Effort this week")
        case 30: return t("Effort this month")
        case 90: return t("Effort this quarter")
        case 365: return t("Effort this year")
        default: return t("Effort across your log")
        }
    }

    /// A catalog question in the app language, for DISPLAY only: the stored string is the join key and never changes.
    /// Anything outside the catalog (custom items, other import wordings) stays as written.
    static func journalQuestion(_ question: String, bundle: Bundle = .main) -> String {
        let key = JournalCatalogStore.norm(question)
        guard let starter = JournalCatalogStore.starterQuestions.first(where: { JournalCatalogStore.norm($0) == key })
        else { return question }
        let shown = bundle.localizedString(forKey: starter, value: starter, table: "Fork")
        return shown == starter ? question : shown
    }

    /// The HRV spot reading caveat in the app language; the package's English sentence is the key.
    static func hrvCaveat(_ source: SpotHrvReading.Source, bundle: Bundle = .main) -> String {
        let english = SpotHrvReading.caveatFor(source)
        return bundle.localizedString(forKey: english, value: english, table: "Fork")
    }

    /// The sign of a change, or nothing when the number on screen is zero ("0%", never "−0%"). `shown` is the
    /// formatted magnitude; only the part before the first space is read, so a unit like "/100" doesn't count.
    static func sign(_ delta: Double, shown: String) -> String {
        guard shown.prefix(while: { $0 != " " }).contains(where: { ("1"..."9").contains($0) }) else { return "" }
        return delta >= 0 ? "+" : "−"
    }

    /// A figure `MetricDescriptor` already formatted (C locale), with the language's separator, for the screen
    /// only. Its output is one number and a unit with no dot of its own.
    static func localizedDecimal(_ formatted: String, locale: Locale = AppLanguage.activeLocale) -> String {
        formatted.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    /// A loading line with no article before the metric name, so no name can get the wrong gender.
    static func loading(_ title: String, bundle: Bundle = .main) -> String {
        String(localized: "Loading data: \(title)…", table: "Fork", bundle: bundle)
    }

    /// A catalog unit for DISPLAY: the stored "yrs" and "steps" stay the identifiers the formatters switch on.
    static func unit(_ stored: String, shown: String = "", bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch stored {
        case "yrs": return shown == "1" ? t("yr") : t("yrs")
        case "steps": return shown == "1" ? t("step") : t("steps")
        default: return stored
        }
    }

    /// `ActivityCost.sentence()` in the app language. The package's English one stays for the Coach context.
    static func activityCost(_ c: ActivityCost, bundle: Bundle = .main) -> String {
        if abs(c.delta) < ActivityCostEngine.barelyMovesPoints {
            return String(localized: "Sessions like this barely move your next-day Charge (n=\(c.n)).",
                          table: "Fork", bundle: bundle)
        }
        let value = Int(abs(c.delta).rounded())
        let points = String(localized: "\(value) Charge points", table: "Fork", bundle: bundle)
        let days = c.daysToBaseline.map { String(localized: "\($0) days", bundle: bundle) }
        if c.delta >= 0 {
            if let days {
                return String(localized: "Sessions like this usually cost you about \(points) the next morning and take about \(days) to bounce back (n=\(c.n)).",
                              table: "Fork", bundle: bundle)
            }
            return String(localized: "Sessions like this usually cost you about \(points) the next morning (n=\(c.n)).",
                          table: "Fork", bundle: bundle)
        }
        // No recovery time for a lift: the next morning is already above the baseline.
        return String(localized: "Sessions like this usually lift about \(points) the next morning (n=\(c.n)).",
                      table: "Fork", bundle: bundle)
    }

    /// Strength and sign of a correlation as one phrase, so each language orders its own words.
    /// Same thresholds as upstream; under 0.1 there is no sign to speak of.
    static func relationshipPhrase(_ r: Double, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        let up = r >= 0
        switch abs(r) {
        case ..<0.1: return t("no clear relationship")
        case ..<0.3: return up ? t("weak positive relationship") : t("weak negative relationship")
        case ..<0.5: return up ? t("moderate positive relationship") : t("moderate negative relationship")
        case ..<0.7: return up ? t("strong positive relationship") : t("strong negative relationship")
        default:     return up ? t("very strong positive relationship") : t("very strong negative relationship")
        }
    }

    static func relationship(r: Double, n: Int, bundle: Bundle = .main) -> String {
        let value = String(format: "%.2f", locale: AppLanguage.activeLocale, r)
        if abs(r) < 0.1 {
            return String(localized: "No clear relationship (r = \(value), n = \(n)).", table: "Fork", bundle: bundle)
        }
        let phrase = relationshipPhrase(r, bundle: bundle)
        return String(localized: "A \(phrase) (r = \(value), n = \(n)).", table: "Fork", bundle: bundle)
    }

    /// One decimal with the language's separator; `String(format:)` without a locale always prints a dot.
    static func oneDecimal(_ v: Double, locale: Locale = AppLanguage.activeLocale) -> String {
        String(format: "%.1f", locale: locale, v)
    }

    /// `BehaviorInsights.sentence` in the app language, quoting the question as the journal shows it. "The value of X"
    /// and a signed amount keep the Italian free of gender agreement and of "del"/"dell'" before a number.
    static func behaviorEffect(_ e: BehaviorEffect, bundle: Bundle = .main) -> String {
        let name = journalQuestion(e.behavior, bundle: bundle)
        let with = Int(e.meanWith.rounded()), without = Int(e.meanWithout.rounded())
        if e.delta == 0 {
            return String(localized: "On days you logged ‘\(name)’, \(e.outcome) did not change (avg \(with) vs \(without), n=\(e.nWith) vs \(e.nWithout)).",
                          table: "Fork", bundle: bundle)
        }
        let shown = e.pctChange.map { "\(Int(abs($0).rounded()))%" } ?? oneDecimal(abs(e.delta))
        let amount = sign(e.delta, shown: shown) + shown
        return e.delta > 0
            ? String(localized: "On days you logged ‘\(name)’, \(e.outcome) was higher: \(amount) (avg \(with) vs \(without), n=\(e.nWith) vs \(e.nWithout)).",
                     table: "Fork", bundle: bundle)
            : String(localized: "On days you logged ‘\(name)’, \(e.outcome) was lower: \(amount) (avg \(with) vs \(without), n=\(e.nWith) vs \(e.nWithout)).",
                     table: "Fork", bundle: bundle)
    }

    /// `RankedEffect.leadLagText` in the app language.
    static func leadLag(_ lag: Int, bundle: Bundle = .main) -> String {
        switch lag {
        case 0: return String(localized: "same day", table: "Fork", bundle: bundle)
        case 1: return String(localized: "next morning", table: "Fork", bundle: bundle)
        default: return String(localized: "\(lag) mornings later", table: "Fork", bundle: bundle)
        }
    }

    /// `RankedEffect.sentence()` in the app language.
    static func rankedEffect(_ r: RankedEffect, bundle: Bundle = .main) -> String {
        let when = leadLag(r.lag, bundle: bundle)
        return behaviorEffect(r.effect, bundle: bundle) + " "
            + String(localized: "Seen \(when).", table: "Fork", bundle: bundle)
    }

    static func signed(_ r: Double) -> String {
        let shown = String(format: "%.2f", locale: AppLanguage.activeLocale, abs(r))
        return sign(r, shown: shown) + shown
    }

    /// Compare: the line naming a pair's correlation.
    static func pairHead(_ a: String, _ b: String, r: Double, n: Int, bundle: Bundle = .main) -> String {
        let value = signed(r), phrase = relationshipPhrase(r, bundle: bundle)
        return String(localized: "\(a) ↔ \(b): r = \(value) (\(phrase)) over \(n) shared days.",
                      table: "Fork", bundle: bundle)
    }

    /// Compare: the conclusion under the head, for |r| of at least 0.3.
    static func pairLink(head: String, _ a: String, _ b: String, r: Double, bundle: Bundle = .main) -> String {
        let phrase = relationshipPhrase(r, bundle: bundle)
        return r < 0
            ? String(localized: "\(head) When \(a) rises, \(b) tends to fall: a \(phrase).", table: "Fork", bundle: bundle)
            : String(localized: "\(head) When \(a) rises, \(b) tends to rise: a \(phrase).", table: "Fork", bundle: bundle)
    }

    /// `DoseResponse.sentence()` in the app language, with the score's on-screen name.
    static func doseResponse(_ r: DoseResponse, bundle: Bundle = .main) -> String {
        let outcome = r.outcome == "Charge" ? String(localized: "Charge", bundle: bundle) : r.outcome
        let shown = oneDecimal(abs(r.perUnit))
        let change = sign(r.perUnit, shown: shown) + shown
        if r.priorDominated {
            return String(localized: "Each extra unit typically changes \(outcome) by \(change): typical patterns, not yet yours (n=\(r.nUser)).",
                          table: "Fork", bundle: bundle)
        }
        if r.contradictsPrior {
            return String(localized: "In your data so far, this doesn't move your \(outcome) the way it typically does (n=\(r.nUser)).",
                          table: "Fork", bundle: bundle)
        }
        return String(localized: "Each extra unit tends to change your \(outcome) by \(change) (n=\(r.nUser)).",
                      table: "Fork", bundle: bundle)
    }

    /// Insights headings, one whole sentence per outcome (keyed by its metric key) so article and gender agree.
    static func whatMoves(_ outcomeKey: String, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch outcomeKey {
        case "hrv": return t("What moves your HRV")
        case "sleep_performance": return t("What moves your Rest")
        case "rhr": return t("What moves your resting HR")
        default: return t("What moves your Charge")
        }
    }

    /// Insights: the behaviour section's empty state.
    static func noEffectOverlap(_ outcomeKey: String, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch outcomeKey {
        case "hrv": return t("Not enough overlap between your journal answers and your HRV to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
        case "sleep_performance": return t("Not enough overlap between your journal answers and your Rest to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
        case "rhr": return t("Not enough overlap between your journal answers and your resting HR to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
        default: return t("Not enough overlap between your journal answers and your Charge to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
        }
    }

    /// The "What moves you" hub's empty state.
    static func noRankedOverlap(_ outcomeKey: String, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch outcomeKey {
        case "hrv": return t("Not enough overlap between your journal answers and your HRV yet. Keep logging. Each behaviour needs days both with and without it before NOOP can read its effect.")
        case "sleep_performance": return t("Not enough overlap between your journal answers and your Rest yet. Keep logging. Each behaviour needs days both with and without it before NOOP can read its effect.")
        case "rhr": return t("Not enough overlap between your journal answers and your resting HR yet. Keep logging. Each behaviour needs days both with and without it before NOOP can read its effect.")
        default: return t("Not enough overlap between your journal answers and your Charge yet. Keep logging. Each behaviour needs days both with and without it before NOOP can read its effect.")
        }
    }

    // The dose card only ever pairs alcohol with Charge and caffeine with HRV, so each behaviour has its own
    // whole sentences: the engine's English outcome name and unit noun never reach the screen.

    static func doseBanner(_ behavior: DosedBehavior, contradicts: Bool, bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch (behavior, contradicts) {
        case (.alcohol, false): return t("Based mostly on typical patterns, not yet yours. Log a few more days with a drink and this becomes yours.")
        case (.caffeine, false): return t("Based mostly on typical patterns, not yet yours. Log a few more days with late caffeine and this becomes yours.")
        case (.alcohol, true): return t("In your data so far, this doesn't move your Charge the way it typically does.")
        case (.caffeine, true): return t("In your data so far, this doesn't move your HRV the way it typically does.")
        }
    }

    static func dosePerUnit(_ behavior: DosedBehavior, bundle: Bundle = .main) -> String {
        behavior == .alcohol ? String(localized: "Per extra drink", table: "Fork", bundle: bundle)
            : String(localized: "Per later step", table: "Fork", bundle: bundle)
    }

    static func doseTomorrow(_ behavior: DosedBehavior, bundle: Bundle = .main) -> String {
        behavior == .alcohol ? String(localized: "Tomorrow's Charge", table: "Fork", bundle: bundle)
            : String(localized: "Tomorrow's HRV", table: "Fork", bundle: bundle)
    }

    static func doseNoExtra(_ behavior: DosedBehavior, bundle: Bundle = .main) -> String {
        behavior == .alcohol
            ? String(localized: "No extra tonight. Your Charge forecast stays where it is.", table: "Fork", bundle: bundle)
            : String(localized: "No extra tonight. Your HRV forecast stays where it is.", table: "Fork", bundle: bundle)
    }

    /// `step` is the drink count for alcohol and the time slot for caffeine; `days` is nil while the estimate is
    /// still the typical pattern.
    static func doseForecast(_ behavior: DosedBehavior, step: String, amount: String, lower: Bool, days: Int?,
                             bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch (behavior, lower) {
        case (.alcohol, true):
            if let days { return t("With \(step) tonight, tomorrow's Charge tends to be about \(amount) lower for you, based on \(days) of your days with a drink.") }
            return t("With \(step) tonight, tomorrow's Charge tends to be about \(amount) lower for you, based on typical patterns.")
        case (.alcohol, false):
            if let days { return t("With \(step) tonight, tomorrow's Charge tends to be about \(amount) higher for you, based on \(days) of your days with a drink.") }
            return t("With \(step) tonight, tomorrow's Charge tends to be about \(amount) higher for you, based on typical patterns.")
        case (.caffeine, true):
            if let days { return t("With caffeine in the “\(step)” slot, tomorrow's HRV tends to be about \(amount) lower for you, based on \(days) of your days with late caffeine.") }
            return t("With caffeine in the “\(step)” slot, tomorrow's HRV tends to be about \(amount) lower for you, based on typical patterns.")
        case (.caffeine, false):
            if let days { return t("With caffeine in the “\(step)” slot, tomorrow's HRV tends to be about \(amount) higher for you, based on \(days) of your days with late caffeine.") }
            return t("With caffeine in the “\(step)” slot, tomorrow's HRV tends to be about \(amount) higher for you, based on typical patterns.")
        }
    }

    static func doseCurveLabel(_ behavior: DosedBehavior, amount: String, typical: Bool,
                               bundle: Bundle = .main) -> String {
        func t(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Fork", bundle: bundle) }
        switch (behavior, typical) {
        case (.alcohol, true): return t("Dose-response curve. Each extra drink lines up with about \(amount) on your Charge, typical patterns.")
        case (.alcohol, false): return t("Dose-response curve. Each extra drink lines up with about \(amount) on your Charge, your own data.")
        case (.caffeine, true): return t("Dose-response curve. Each step later lines up with about \(amount) on your HRV, typical patterns.")
        case (.caffeine, false): return t("Dose-response curve. Each step later lines up with about \(amount) on your HRV, your own data.")
        }
    }

    /// VoiceOver for a journal group header.
    static func journalGroupLabel(_ title: String, items: Int, collapsed: Bool, bundle: Bundle = .main) -> String {
        let count = String(localized: "\(items) items", table: "Fork", bundle: bundle)
        return collapsed ? String(localized: "\(title), \(count), collapsed", table: "Fork", bundle: bundle)
            : String(localized: "\(title), \(count), expanded", table: "Fork", bundle: bundle)
    }

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
