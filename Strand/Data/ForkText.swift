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

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
