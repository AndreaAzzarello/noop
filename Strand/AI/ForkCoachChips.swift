import Foundation

/// fork: Italian for the Coach's suggestion chips. The English strings stay the source (they are pinned by the
/// `StrandAnalytics` tests and shared with Android); the localized text is what the chip shows AND what is sent,
/// as `CoachPrompts` already does. Nothing matches on the English wording.
enum ForkCoachChips {
    static func localized(_ chip: String, bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: chip, value: chip, table: "Fork")
    }
}
