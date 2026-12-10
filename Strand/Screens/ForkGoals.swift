import Foundation

// fork: personal goals (G04). Pure helpers, no UI and no storage.

enum ForkGoals {

    /// The one steps precedence for every Today readout: the strap's own count, then Apple Health for the
    /// same day, then the on-device estimate. Each screen resolves its own tiers (they differ at the edges)
    /// and passes them in, so the order can only be defined here.
    static func steps(strap: Int?, imported: Int?, estimate: Double?) -> Double? {
        strap.map(Double.init) ?? imported.map(Double.init) ?? estimate
    }
}
