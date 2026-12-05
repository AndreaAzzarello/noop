import Foundation
import StrandAnalytics

// MARK: - The queue behind the "Looks like a workout" card
//
// A long day can offer several blocks. The card shows one at a time, oldest first; once it is saved,
// edited-and-saved or ignored the next one has to appear at once, without waiting for the next scan.
//
// Pure value type with no clock and no I/O. `handled` remembers what this session already dealt with so a scan that
// lands while a save is still being written cannot put the same window back on screen for a moment.

struct AutoWorkoutSuggestionQueue: Equatable {
    /// Pending windows, oldest first. `items.first` is what the card shows.
    private(set) var items: [DetectedWorkout] = []
    /// Windows already saved, edited or ignored in this session.
    private var handled: [DetectedWorkout] = []

    /// The window the card should show, nil when nothing is pending.
    var current: DetectedWorkout? { items.first }

    /// Takes the result of a fresh scan (oldest first), leaving out any window that overlaps one this session
    /// has already handled.
    mutating func replace(with fresh: [DetectedWorkout]) {
        items = fresh.filter { window in !isHandled(window) }
    }

    /// Records `window` as dealt with and drops it (and anything overlapping it) from the pending list, so
    /// `current` becomes the next one.
    mutating func markHandled(_ window: DetectedWorkout) {
        handled.append(window)
        items.removeAll { Self.overlaps($0, window) }
    }

    private func isHandled(_ window: DetectedWorkout) -> Bool {
        handled.contains { Self.overlaps(window, $0) }
    }

    private static func overlaps(_ a: DetectedWorkout, _ b: DetectedWorkout) -> Bool {
        AutoWorkoutBlocks.overlaps(a.startSec, a.endSec, b.startSec, b.endSec)
    }
}
