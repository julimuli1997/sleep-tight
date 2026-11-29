import SwiftUI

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

    /// A run's failure, kept local: the host's stored analysis is unchanged by it, and
    /// the message must not outlive the retry that replaces it.
    @State private var errorMessage: String?
    /// Read once on appear instead of on every render: the key lives in the Keychain.
    @State private var hasKey = LocalSettings.config().hasKey
    /// "Reading" has lasted past a minute. Cleared the moment the stage moves.
    @State private var readingIsSlow = false
    /// Drives the row's reveal. Set in `onAppear` inside the `.reveal` transaction, so a
    /// night switch fades the new line in instead of popping it under the chart.
    @State private var isVisible = false

    private enum RowState: Equatable {
        case notAnalyzed
        case sending
        case reading
        case complete(findings: Int)
        case noKey
        case failed
        case stale
    }

    private var isRunning: Bool { sessionManager.analyzingSessionID == session.id }

    /// The newest moment this night has evidence for. An analysis older than this is out
    /// of date: the night changed after the model read it.
    private var newestEvidence: Date {
        var newest = session.events.map(\.occurredAt).max() ?? session.startedAt
        if let ended = session.endedAt { newest = max(newest, ended) }
        return newest
    }

    private var state: RowState {
        if isRunning {
            return sessionManager.analysisStage == .reading ? .reading : .sending
        }
        if presence == .analyzed, let stored {
            if newestEvidence > stored.analysis.createdAt {
                return hasKey ? .stale : .noKey
            }
            return .complete(findings: stored.analysis.findings.count)
        }
        if !hasKey { return .noKey }
        if errorMessage != nil { return .failed }
        return .notAnalyzed
    }

    private var text: String {
        switch state {
        case .notAnalyzed:
            return "Not analyzed yet."
        case .sending:
            return "Sending this night…"
        case .reading:
            return readingIsSlow
                ? "Still reading. This can take a minute."
                : "Reading this night…"
        case .complete(let findings):
            return "Analyzed — \(findings) \(findings == 1 ? "finding" : "findings")."
        case .noKey:
            return "No key yet. Add one in Settings › AI."
        case .failed:
            return "Analysis didn't finish. Night saved."
        case .stale:
            return "New events since this analysis."
        }
    }

    private var actionTitle: String? {
        switch state {
        case .notAnalyzed: return "Analyze this night"
        case .complete, .stale: return "Analyze again"
        case .failed: return "Try again"
        case .sending, .reading, .noKey: return nil
        }
    }

    private var textColor: Color {
        if case .failed = state { return Theme.coralText }
        return .secondary
    }

    private var isNoKeyRow: Bool {
        if case .noKey = state { return true }
        return false
    }

    /// Restarts the one-minute threshold whenever the stage or the night changes, so a
    /// slow line from a previous run cannot leak into this one.
    private var readingKey: String {
        var key = session.id.uuidString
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
        .task(id: readingKey) {
            guard case .reading = state else {
                readingIsSlow = false
                return
            }
            readingIsSlow = false
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            readingIsSlow = true
        }
        .onAppear {
            hasKey = LocalSettings.config().hasKey
            withAnimation(Motion.animation(.reveal, reduceMotion: reduceMotion)) {
                isVisible = true
            }
        }
        .onDisappear { isVisible = false }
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
        }
    }

    private func run() async {
        errorMessage = nil
        do {
            _ = try await sessionManager.analyzeSession(session)
            onFinished()
        } catch {
            // A removed key is the one failure this screen can explain better than the
            // error text: re-read it, so the row offers the fix instead of a dead retry.
            hasKey = LocalSettings.config().hasKey
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
