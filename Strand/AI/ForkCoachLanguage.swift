import Foundation

/// fork: the Coach's prompt and data are English, so an Italian reply kept the English score names. This adds the
/// glossary to the system prompt at send time only: the data sent, and the stored or default prompt, are unchanged.
enum ForkCoachLanguage {
    static func systemPrompt(_ base: String,
                             language: String = Bundle.main.preferredLocalizations.first ?? "en") -> String {
        guard language.hasPrefix("it") else { return base }
        return base + """


        The app is in Italian. When you write Italian, call the scores Carica (charge, 0-100), Sforzo (effort, \
        0-100) and Riposo (the 0-100 rest score), and never use the English words charge, effort or rest. A value \
        in hours labelled rest is sleep time: call it "sonno". Write decimals with a comma, never a point \
        ("9,9 ore"), even when the data uses a point.
        """
    }
}
