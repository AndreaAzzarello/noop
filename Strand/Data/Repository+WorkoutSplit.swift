import Foundation
import WhoopProtocol
import WhoopStore

// Repository write for "Split workout" (see `WorkoutSplit`). Kept out of Repository.swift so the upstream file
// stays untouched.

extension Repository {

    /// Cuts `row` at `t` into two manual rows. The caller runs `analyzeRecent` (rescores each part from the strap's
    /// heart rate, the #598 pattern) and refreshes afterwards. Returns false, with the stored rows unchanged, when
    /// the cut is not allowed, the second part's key is already taken, or a write fails.
    ///
    /// Order of writes keeps the original intact on any failure: the SECOND part (a new natural key) goes first;
    /// if that write fails nothing has changed. Then the first part replaces the original on its own key; if that
    /// fails the second part is removed again. A legacy detected row is retired last, through the shared path that
    /// keeps its dismissal marker. The GPS route stays on the first part's key (the original's), so no route is
    /// copied or orphaned.
    func splitWorkout(_ row: WorkoutRow, at t: Int) async -> Bool {
        guard WorkoutSplit.cutRange(for: row)?.contains(t) == true, let store = await storeHandle() else { return false }
        let samples = await hrSamples(from: row.startTs, to: row.endTs, limit: 50_000)
        guard let parts = WorkoutSplit.split(row: row, at: t, samples: samples) else { return false }

        // Never overwrite a different workout that already sits on the second part's key.
        let taken = (try? await store.workouts(deviceId: deviceId, from: t, to: t, limit: 50)) ?? []
        guard !taken.contains(where: { $0.startTs == t && $0.sport == parts.second.sport }) else { return false }

        do { _ = try await store.upsertWorkouts([parts.second], deviceId: deviceId) }
        catch { return false }
        do { _ = try await store.upsertWorkouts([parts.first], deviceId: deviceId) }
        catch {
            _ = try? await store.deleteWorkouts(deviceId: deviceId, sport: parts.second.sport, from: t, to: t)
            return false
        }
        if WorkoutSource.classify(row.source) == .detected { await dismissDetected(row) }
        return true
    }
}
