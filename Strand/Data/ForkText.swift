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
        if let days {
            return String(localized: "Sessions like this usually lift about \(points) the next morning and take about \(days) to bounce back (n=\(c.n)).",
                          table: "Fork", bundle: bundle)
        }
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

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
