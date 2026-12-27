import Foundation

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

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
