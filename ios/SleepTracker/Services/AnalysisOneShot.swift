import Foundation

/// One analysis per night — the rule, in one place.
///
/// Two answers used to live in two places. The *retired* Sleep-tab card offered itself
/// to every finished night, so an analysed night came back after a relaunch with an
/// "Analyze again" button; and `analyzeSession` only refused a second run while *any*
/// run was in flight, which blocked a different night and left the same night free to
/// run again a second later. Both are facts about one night, so both are decided here:
///
///   * **analysed** is the stored analysis file, keyed by the session id — the same
///     artefact History reads, durable across a re-render, a navigation and a relaunch;
///   * **in flight** is a per-night set, so a rapid second tap on the same night is
///     refused while a different night stays eligible.
///
/// The graph row has one legitimate repeat: a stored analysis older than the night's
/// latest evidence. `runForced` replaces that file inside the same guard, so the delete
/// and the write cannot interleave with another tap.
///
/// A failed run writes nothing, so the night stays eligible and the existing retry
/// keeps working. Nothing here talks to a provider: `runOnce` takes the run as a
/// closure, which is what lets `scripts/verify-analysis-one-shot.swift` drive this real
/// rule against a temporary tree with a spy standing in for the model call.
@MainActor
final class AnalysisOneShot {
    enum Outcome: Equatable {
        /// Inference ran for this call.
        case ran(SessionAnalysis)
        /// The night already had a stored analysis; nothing was enriched, built or sent.
        case alreadyStored(SessionAnalysis)
    }

    /// Where the analysis files live — `AppPaths.analysis` in the app, a temporary tree
    /// in the harness. Passed in rather than read from `AppPaths` so the harness can
    /// exercise this rule without touching the app's container.
    let directory: URL
    /// Nights with a run in flight right now. The manager mirrors this for its progress
    /// row; this set is the guard.
    private(set) var nightsInFlight: Set<UUID> = []

    init(directory: URL = AppPaths.analysis) {
        self.directory = directory
    }

    /// The one durable answer to "has this night been analysed?".
    ///
    /// A file that exists but cannot be decoded is `unknown`, not analysed: an
    /// unreadable result is not a result, and that night keeps its retry. This decodes
    /// the file, so a render path must read the manager's memo
    /// (`SleepSessionManager.isAnalyzed`) rather than call it per redraw.
    func isAnalyzed(_ sessionID: UUID) -> Bool {
        AnalysisStore.presence(in: directory, for: sessionID) == .analyzed
    }

    /// The stored analysis for a night, when there is a readable one.
    func storedAnalysis(for sessionID: UUID) -> SessionAnalysis? {
        AnalysisStore.load(for: sessionID, in: directory)?.analysis
    }

    /// The guarded entry point: at most one successful run per night.
    ///
    /// - Parameter inference: the real run (enrich → payload → one provider call).
    ///   Not called for a night that already has a stored analysis, and not called a
    ///   second time for the same night while its first run is in flight.
    func runOnce(
        sessionID: UUID,
        inference: () async throws -> SessionAnalysis
    ) async throws -> Outcome {
        // The file can vanish between the two reads (a delete landing mid-call); then the
        // night is simply not analysed and the run proceeds — no invented result.
        if let stored = isAnalyzed(sessionID) ? storedAnalysis(for: sessionID) : nil {
            return .alreadyStored(stored)
        }
        guard !nightsInFlight.contains(sessionID) else {
            throw AnalysisError.provider("An analysis is already running for this night.")
        }
        nightsInFlight.insert(sessionID)
        // A thrown run must release the guard: a failure is not a completed analysis.
        defer { nightsInFlight.remove(sessionID) }
        return .ran(try await inference())
    }

    /// Replaces the stored analysis for a night, for the one case `runOnce` must not
    /// answer from the file: an analysis older than the night's latest evidence.
    ///
    /// `replace` runs inside the in-flight guard, so a double tap cannot delete the file
    /// the first run is about to write, and a second trigger is refused before anything
    /// is removed.
    func runForced(
        sessionID: UUID,
        replace: () -> Void,
        inference: () async throws -> SessionAnalysis
    ) async throws -> SessionAnalysis {
        guard !nightsInFlight.contains(sessionID) else {
            throw AnalysisError.provider("An analysis is already running for this night.")
        }
        nightsInFlight.insert(sessionID)
        defer { nightsInFlight.remove(sessionID) }
        replace()
        return try await inference()
    }
}
