import Foundation

/// fork: whole localized sentences from the `Fork` table, for text upstream glues together in English word order.
/// `bundle` is a parameter so tests can read the Italian entries.
enum ForkText {

    static func sleepNeedMet(nights: Int, bundle: Bundle = .main) -> String {
        nights == 1
            ? String(localized: "You've effectively met your current sleep need across the last night.",
                     table: "Fork", bundle: bundle)
            : String(localized: "You've effectively met your current sleep need across the last \(nights) nights.",
                     table: "Fork", bundle: bundle)
    }
}
