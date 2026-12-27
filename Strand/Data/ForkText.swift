import Foundation
import StrandAnalytics

/// fork: whole localized sentences from the `Fork` table, for text upstream glues together in English word order.
/// `bundle` is a parameter so tests can read the Italian entries.
enum ForkText {

    /// A catalog question in the app language, for DISPLAY only: the stored string is the join key and never changes.
    /// Anything outside the catalog (custom items, other import wordings) stays as written.
    static func journalQuestion(_ question: String, bundle: Bundle = .main) -> String {
        let key = JournalCatalogStore.norm(question)
        guard let starter = JournalCatalogStore.starterQuestions.first(where: { JournalCatalogStore.norm($0) == key })
        else { return question }
        let shown = bundle.localizedString(forKey: starter, value: starter, table: "Fork")
        return shown == starter ? question : shown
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
        let sign = e.delta > 0 ? "+" : "−"
        let amount = e.pctChange.map { "\(sign)\(Int(abs($0).rounded()))%" } ?? "\(sign)\(oneDecimal(abs(e.delta)))"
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
        (r >= 0 ? "+" : "−") + String(format: "%.2f", locale: AppLanguage.activeLocale, abs(r))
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
        let change = (r.perUnit <= 0 ? "−" : "+") + oneDecimal(abs(r.perUnit))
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

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
