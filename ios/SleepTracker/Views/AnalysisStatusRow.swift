import SwiftUI
import UIKit

/// The one place analysis is offered: a single line under the night's chart.
///
/// Every state is a sentence, not a gauge. Progress comes from real checkpoints in
/// `SleepSessionManager` (`analysisStage`), never from a timer, a percentage or a
/// spinner — the 60-second slow-reading line is an elapsed threshold, not invented
/// progress. The row never decides whether a night may be analysed: `analyzeSession`
/// and `AnalysisOneShot` own that rule.
struct AnalysisStatusRow: View {
    let session: SleepSession
    /// The stored analysis for this night, loaded by the host. Nil while the file is
    /// absent or unreadable — the weaker claim.
    let stored: StoredAnalysis?
    /// The manager's cached answer, so this row never decodes JSON while it draws.
    let presence: AnalysisStore.Presence
    /// Re-read the night's stored analysis after a run, so the row can show its count.
    var onFinished: () -> Void = {}
    /// The no-key state is the one row that is tappable: it leads to the screen that
    /// fixes it.
    var onOpenSettings: () -> Void = {}

    @EnvironmentObject private var sessionManager: SleepSessionManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    /// A run's failure, kept local: the host's stored analysis is unchanged by it, and
    /// the message must not outlive the retry that replaces it.
    @State private var errorMessage: String?
    /// Read once on appear instead of on every render: the key lives in the Keychain.
    /// Refreshed when settings change or the app comes forward, never per redraw.
    @State private var hasKey = LocalSettings.config().hasKey
    /// True from the tap until the manager has taken the run. Without it a rapid double
    /// tap could reach `AnalysisOneShot` twice before `analyzingSessionID` published.
    @State private var isStarting = false
    /// "Sending" or "Reading" has lasted past a minute. Cleared the moment the stage
    /// moves or the run ends.
    @State private var runIsSlow = false
    /// Drives the row's reveal. Set in `onAppear` inside the `.reveal` transaction, so a
    /// night switch fades the new line in instead of popping it under the chart.
    @State private var isVisible = false

    private enum RowState: Equatable {
        case live
        case notAnalyzed
        case sending
        case reading
        case complete(findings: Int)
        case noKey
        case unreadable
        case failed
        case automaticFailed
        case stale
    }

    private var isRunning: Bool { isStarting || sessionManager.analyzingSessionID == session.id }

    /// The newest moment this night has evidence for. An analysis older than this is out
    /// of date: the night changed after the model read it.
    private var newestEvidence: Date {
        var newest = session.events.map(\.occurredAt).max() ?? session.startedAt
        if let ended = session.endedAt { newest = max(newest, ended) }
        // A transcript written after the analysis read the night makes it out of date
        // too: the stored summary described a night whose transcript has since changed,
        // and the payload the next run would send is different.
        if let changed = session.transcriptChangedAt { newest = max(newest, changed) }
        return newest
    }

    private var state: RowState {
        // A live night has no evidence yet: offering a run would analyse half a night and
        // the next stop would immediately make it stale again.
        if session.endedAt == nil { return .live }
        if isRunning {
            if !isStarting, sessionManager.analysisStage == .reading { return .reading }
            return .sending
        }
        // The attempt that just ended is evaluated before `.stale`: a failed retry must
        // not come back as "out of date".
        if errorMessage != nil { return .failed }
        if presence == .unknown { return hasKey ? .unreadable : .noKey }
        if presence == .analyzed, let stored {
            if newestEvidence > stored.analysis.createdAt {
                return hasKey ? .stale : .noKey
            }
            return .complete(findings: stored.analysis.findings.count)
        }
        if sessionManager.automaticAnalysisFailures.contains(session.id) {
            return .automaticFailed
        }
        if !hasKey { return .noKey }
        return .notAnalyzed
    }

    private var text: String {
        switch state {
        case .live:
            return "Available after the night ends."
        case .notAnalyzed:
            return "Not analyzed yet."
        case .sending:
            return runIsSlow
                ? "Still sending. This can take a minute."
                : "Sending this night…"
        case .reading:
            return runIsSlow
                ? "Still reading. This can take a minute."
                : "Reading this night…"
        case .complete(let findings):
            return "Analyzed — \(findings) \(findings == 1 ? "finding" : "findings")."
        case .noKey:
            return "No key yet. Add one in Settings › AI."
        case .unreadable:
            return "An analysis is on file but couldn't be read."
        case .failed:
            return "Analysis didn't finish. Night saved."
        case .automaticFailed:
            // Neutral on purpose: an unattended run never shows the provider's own text.
            return "Automatic analysis failed. Night saved."
        case .stale:
            return "This night changed since this analysis."
        }
    }

    private var actionTitle: String? {
        switch state {
        case .notAnalyzed, .unreadable: return "Analyze this night"
        case .stale: return "Analyze again"
        case .failed, .automaticFailed: return "Try again"
        case .live, .complete, .sending, .reading, .noKey: return nil
        }
    }

    private var textColor: Color {
        if case .failed = state { return Theme.ink(.coralText, scheme) }
        return .secondary
    }

    private var isNoKeyRow: Bool {
        if case .noKey = state { return true }
        return false
    }

    /// Restarts the one-minute threshold whenever the stage or the night changes, so a
    /// slow line from a previous run cannot leak into this one.
    private var slowKey: String {
        var key = session.id.uuidString
        if case .sending = state { key += "-sending" }
        if case .reading = state { key += "-reading" }
        return key
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.s) {
                    statusText
                    actionButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Space.s) {
                    statusText
                    Spacer(minLength: 0)
                    actionButton
                }
            }
        }
        .frame(minHeight: 44)
        .card(padding: Space.m)
        .contentShape(Rectangle())
        .onTapGesture {
            if isNoKeyRow { onOpenSettings() }
        }
        // The row enters and leaves with the chart's night; the words inside it swap.
        .animation(Motion.animation(.reveal, reduceMotion: reduceMotion), value: state)
        .opacity(isVisible ? 1 : 0)
        .transition(.opacity)
        .task(id: slowKey) {
            switch state {
            case .sending, .reading:
                runIsSlow = false
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                runIsSlow = true
            default:
                runIsSlow = false
            }
        }
        .onAppear {
            hasKey = LocalSettings.config().hasKey
            withAnimation(Motion.animation(.reveal, reduceMotion: reduceMotion)) {
                isVisible = true
            }
        }
        .onDisappear { isVisible = false }
        // A key added (or removed) in the sheet, or a provider switch, changes whether
        // this night can be analysed. The row lives across the sheet, so re-read instead
        // of trusting the value from `onAppear`.
        .onReceive(NotificationCenter.default.publisher(for: LocalSettings.providerConfigDidChange)) { _ in
            hasKey = LocalSettings.config().hasKey
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            hasKey = LocalSettings.config().hasKey
        }
        // VoiceOver hears the checkpoints and the end state, not every redraw: `state`
        // is Equatable and only changes when the sentence would.
        .onChange(of: state) { _, _ in
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private var statusText: some View {
        Text(text)
            .font(TypeScale.caption.font)
            .foregroundStyle(textColor)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
            .accessibilityAddTraits(isNoKeyRow ? [.isStaticText, .isButton] : .isStaticText)
            .accessibilityHint(isNoKeyRow ? "Opens AI settings" : "")
            // VoiceOver activates the Text element, not the card's tap gesture, so the
            // no-key row gets an explicit action.
            .accessibilityAction {
                if isNoKeyRow { onOpenSettings() }
            }
    }

    @ViewBuilder
    private var actionButton: some View {
        if let actionTitle {
            Button(actionTitle) {
                Task { await run() }
            }
            .buttonStyle(SoftButtonStyle())
            // A control that is only the height of a caption is a control a moving
            // finger misses; 44 pt is the floor, not a target.
            .frame(minHeight: 44)
        }
    }

    private func run() async {
        // Set before the first await: two taps in the same frame both reached
        // `AnalysisOneShot`, and the second one spent the quota for a run it then threw
        // away. The manager's slot refuses it too; this stops the tap earlier.
        guard !isStarting else { return }
        let isStale: Bool
        if case .stale = state { isStale = true } else { isStale = false }
        isStarting = true
        errorMessage = nil
        sessionManager.clearAutomaticAnalysisFailure(session.id)
        defer { isStarting = false }
        do {
            if isStale {
                _ = try await sessionManager.reanalyzeSession(session)
            } else {
                _ = try await sessionManager.analyzeSession(session)
            }
            onFinished()
        } catch {
            // A removed key is the one failure this screen can explain better than the
            // error text: re-read it, so the row offers the fix instead of a dead retry.
            hasKey = LocalSettings.config().hasKey
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
