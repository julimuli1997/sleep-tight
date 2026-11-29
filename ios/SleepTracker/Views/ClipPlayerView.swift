import SwiftUI

/// Inline player for one clip, with the sleep timer attached to it.
///
/// Deliberately not a separate screen: replay happens while reading the night's
/// findings, so the clip has to be playable from the session detail view.
struct ClipPlayerView: View {
    @ObservedObject var player: ClipPlayer
    @ObservedObject var timer: SleepTimerController
    @EnvironmentObject private var sessionManager: SleepSessionManager
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    let eventID: UUID
    let title: String
    let subtitle: String
    /// False once the host has dismissed the player. Only then — and on an `eventID`
    /// change — is an in-flight transcription cancelled. Scrolling the row out of view
    /// must not cancel a run the user already paid for.
    var isPlayerVisible: Bool = true

    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    /// The countdown ring and its label grow together: the label's point size is
    /// derived from `ringDiameter`, so a larger ring always carries larger digits.
    /// The ring itself is clamped so the header still fits the sheet width.
    @ScaledMetric(relativeTo: .caption) private var ringBaseDiameter: CGFloat = 52

    // Manual speech-to-text. One tap per clip, never automatic and never bulk.
    @State private var transcription: TranscriptionState = .idle
    @State private var transcriptionTask: Task<Void, Never>?
    @State private var runID = UUID()
    @State private var estimate: SpeechTranscriptionService.Estimate?
    @State private var lastPartCount: Int?
    @State private var showsConsent = false
    @State private var showsSpeechSettings = false
    /// Read on appear and when the speech settings change, never from `body`:
    /// `LocalSettings.hasSpeechKey` decrypts a Keychain item, and this view redraws with
    /// the scrubber during playback. Starts false so the initializer does not read it
    /// either; `onAppear` fills it before the control can be used.
    @State private var hasSpeechKey = false

    private var ringDiameter: CGFloat { min(max(ringBaseDiameter, 52), 72) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            scrubber
            transport
            transcribeButton
            transcribeStatus
        }
        .padding(.vertical, 4)
        .onAppear { hasSpeechKey = LocalSettings.hasSpeechKey }
        .onChange(of: eventID) { _, _ in
            // A different clip owns the status now. The old run is cancelled even if
            // its last reply is already on the way; nothing from it may be stored.
            stopTranscription(markCancelled: false)
            transcription = .idle
            estimate = nil
            lastPartCount = nil
        }
        // Dismissing the player is the user ending the work; a run that is still going
        // stops here. `isPlayerVisible` never changes on a scroll, only on dismissal.
        .onChange(of: isPlayerVisible) { _, visible in
            guard !visible else { return }
            stopTranscription(markCancelled: false)
            transcription = .idle
            estimate = nil
        }
        // A removed key must disable Transcribe without waiting for a redraw or a
        // relaunch; settings saves post this.
        .onReceive(NotificationCenter.default.publisher(for: LocalSettings.speechConfigDidChange)) { _ in
            hasSpeechKey = LocalSettings.hasSpeechKey
        }
        // One announcement per state change, not per redraw: the state is Equatable and
        // only changes when the sentence would.
        .onChange(of: transcription) { _, state in
            if let spoken = state.announcement {
                AccessibilityNotification.Announcement(spoken).post()
            }
        }
        .navigationDestination(isPresented: $showsSpeechSettings) {
            AISettingsView()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if timer.isRunning {
                countdownRing
            }
        }
    }

    private var countdownRing: some View {
        ZStack {
            Circle().stroke(Theme.ink(.indigo, scheme).opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: timer.progress)
                .stroke(Theme.ink(.indigo, scheme), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(timer.format(timer.remaining))
                // Capped at 15 pt so "120:00" still fits one line inside the 72 pt ring.
                .font(.system(size: min(ringDiameter * 0.21, 15), weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(timer.isFading ? Theme.ink(.coralText, scheme) : .primary)
        }
        .frame(width: ringDiameter, height: ringDiameter)
        .accessibilityLabel("Sleep timer, \(timer.format(timer.remaining)) remaining")
    }

    // MARK: - Scrubber

    private var scrubber: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubPosition : player.position },
                    set: { scrubPosition = $0 }
                ),
                in: 0...max(player.duration, 0.1),
                onEditingChanged: { editing in
                    if editing {
                        isScrubbing = true
                        scrubPosition = player.position
                    } else {
                        player.seek(to: scrubPosition)
                        isScrubbing = false
                    }
                }
            )
            .disabled(player.duration == 0)

            HStack {
                Text(player.format(isScrubbing ? scrubPosition : player.position))
                Spacer()
                Text(player.duration > 0 ? player.format(player.duration) : "—")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Transport

    private var transport: some View {
        HStack(spacing: 18) {
            Button {
                player.skip(by: -10)
            } label: {
                Image(systemName: "gobackward.10")
            }
            .disabled(player.duration == 0)

            Button {
                Task { await player.toggle() }
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(Theme.ink(.indigo, scheme))
            }
            .disabled(player.duration == 0)

            Button {
                player.skip(by: 10)
            } label: {
                Image(systemName: "goforward.10")
            }
            .disabled(player.duration == 0)

            Spacer()

            speedMenu
            timerMenu
        }
        .buttonStyle(.plain)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { rate in
                Button {
                    player.speed = Float(rate)
                } label: {
                    if player.speed == Float(rate) {
                        Label(rateLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(rateLabel(rate))
                    }
                }
            }
        } label: {
            Label(rateLabel(Double(player.speed)), systemImage: "speedometer")
                .font(.caption.weight(.medium))
        }
    }

    private var timerMenu: some View {
        Menu {
            ForEach(SleepTimerController.presets, id: \.self) { minutes in
                Button("\(minutes) min") { timer.start(minutes: minutes) }
            }
            if timer.isRunning {
                Divider()
                Button("Stop timer", role: .destructive) { timer.cancel() }
            }
        } label: {
            Label(timer.isRunning ? timer.format(timer.remaining) : "Timer", systemImage: "moon.zzz")
                .font(.caption.weight(.medium))
        }
    }

    private func rateLabel(_ rate: Double) -> String {
        rate == 1.0 ? "1×" : "\(rate.formatted(.number.precision(.fractionLength(0...1))))×"
    }

    // MARK: - Manual transcription

    private enum TranscriptionState: Equatable {
        case idle
        case estimating
        case estimate
        /// Conversion runs locally before the first part exists. "Sending part 1"
        /// while the WAV is still being written claimed a request that was not made.
        case preparing
        case sending(part: Int, of: Int)
        case complete
        case empty
        case error(String)
        case cancelled

        var isBusy: Bool {
            switch self {
            case .estimating, .preparing, .sending:
                return true
            default:
                return false
            }
        }

        /// What VoiceOver hears when this state begins. `.idle` and `.estimate` are
        /// silent: the estimate row carries its own composed label.
        var announcement: String? {
            switch self {
            case .idle, .estimate:
                return nil
            case .estimating:
                return "Estimating the cost."
            case .preparing:
                return "Preparing audio."
            case .sending(let part, let total):
                return "Sending part \(part) of \(total)."
            case .complete:
                return "Transcription complete."
            case .empty:
                return "No speech in this clip."
            case .error(let detail):
                return detail.isEmpty
                    ? "Couldn't transcribe. Clip unchanged."
                    : "Couldn't transcribe. Clip unchanged. \(detail)"
            case .cancelled:
                return "Stopped. Nothing else was sent."
            }
        }
    }

    private var speechEndpoint: URL? {
        SpeechTranscriptionService.endpoint(for: LocalSettings.speechBaseURL())
    }

    /// The host the consent line names, without a path that could carry a secret.
    private var speechHost: String {
        guard let speechEndpoint else { return "" }
        return TransportPolicy.hostDescription(speechEndpoint)
    }

    /// The consent key: `host:port`, because two services on one host are two
    /// destinations. Same helper the provider's model cache uses.
    private var speechIdentity: String {
        guard let speechEndpoint else { return "" }
        return ProviderClient.hostIdentity(speechEndpoint)
    }

    /// Both halves of "may this run start": a stored speech key, and an address the
    /// transport policy accepts. A cleartext non-loopback address is refused here, so
    /// the key and the clip cannot leave in the clear.
    private var isSpeechConfigured: Bool {
        guard hasSpeechKey, let speechEndpoint else { return false }
        return TransportPolicy.mayAttachCredentials(to: speechEndpoint)
    }

    private var currentEvent: AudioEvent? {
        if let event = sessionManager.savedSessions
            .first(where: { $0.id == sessionID })?
            .events.first(where: { $0.id == eventID }) {
            return event
        }
        guard sessionManager.currentSession?.id == sessionID else { return nil }
        return sessionManager.currentSession?.events.first { $0.id == eventID }
    }

    private var currentTranscript: String? {
        guard let transcript = currentEvent?.transcript?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !transcript.isEmpty
        else { return nil }
        return transcript
    }

    private var audioURL: URL? {
        ClipLocator.resolve(currentEvent?.clipURL)
    }

    private var transcribeButton: some View {
        Button {
            beginEstimate()
        } label: {
            Label("Transcribe this clip", systemImage: "text.bubble")
                // The 44 pt floor lives *inside* the label: `SoftButtonStyle` draws about
                // 40 pt, and a frame applied outside it grows the layout box without
                // growing the tap target.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
        .disabled(!isSpeechConfigured || transcription.isBusy)
        .accessibilityHint("Estimates the cost, then sends this clip's audio to the speech address in AI settings.")
    }

    @ViewBuilder
    private var transcribeStatus: some View {
        if !isSpeechConfigured, !transcription.isBusy {
            unconfiguredRow
        } else if showsConsent {
            consentRow
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                if let transcript = currentTranscript, !transcription.isBusy {
                    transcriptBlock(transcript)
                }
                switch transcription {
                case .idle:
                    EmptyView()
                case .estimating:
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack(spacing: Space.s) {
                            ProgressView()
                            Text("Estimating…")
                                .font(TypeScale.caption.font)
                                .foregroundStyle(.secondary)
                        }
                        // One element, one composed label: the spinner carries nothing
                        // for VoiceOver, and the words are the state.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Estimating the cost.")
                        .accessibilityAddTraits(.updatesFrequently)
                        stopButton
                    }
                    .transition(.opacity)
                case .estimate:
                    estimateRow
                        .transition(.opacity)
                case .preparing:
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack(spacing: Space.s) {
                            ProgressView()
                            Text("Preparing audio…")
                                .font(TypeScale.caption.font)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Preparing audio.")
                        .accessibilityAddTraits(.updatesFrequently)
                        stopButton
                    }
                    .transition(.opacity)
                case .sending(let part, let total):
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("Sending part \(part) of \(total)…")
                            .font(TypeScale.caption.font)
                            .foregroundStyle(.secondary)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Sending part \(part) of \(total).")
                            .accessibilityAddTraits(.updatesFrequently)
                        stopButton
                    }
                    .transition(.opacity)
                case .complete:
                    EmptyView()
                case .empty:
                    Text("No speech in this clip.")
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("No speech in this clip.")
                        .transition(.opacity)
                case .error(let detail):
                    errorRow(detail)
                        .transition(.opacity)
                case .cancelled:
                    Text("Stopped. Nothing else was sent.")
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Stopped. Nothing else was sent.")
                        .transition(.opacity)
                }
            }
            .animation(Motion.animation(.swap, reduceMotion: reduceMotion), value: transcription)
            .animation(Motion.animation(.reveal, reduceMotion: reduceMotion), value: currentTranscript)
        }
    }

    /// No key, or an address the transport policy refuses. The row is the way into
    /// settings; the Transcribe button above stays disabled.
    private var unconfiguredRow: some View {
        Button {
            showsSpeechSettings = true
        } label: {
            HStack(spacing: Space.xs) {
                Text("Add a speech key in AI settings.")
                    .font(TypeScale.caption.font)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
            }
            .foregroundStyle(Theme.ink(.indigo, scheme))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens speech settings.")
    }

    private var estimateRow: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(estimate?.summary ?? "The cost is estimated from this clip's length.")
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(estimate?.summary ?? "The cost is estimated from this clip's length.")
            HStack(spacing: Space.s) {
                softAction("Send", disabled: transcription.isBusy) { requestSend() }
                softAction("Cancel") {
                    estimate = nil
                    transcription = .idle
                }
            }
        }
    }

    private var consentRow: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("This clip's audio goes to \(speechHost), not your model provider.")
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                softAction("Send", disabled: transcription.isBusy) {
                    SpeechTranscriptionConsent.record(sessionID: sessionID, hostIdentity: speechIdentity)
                    startTranscription()
                }
                softAction("Cancel") {
                    showsConsent = false
                    transcription = .estimate
                }
            }
        }
    }

    private func transcriptBlock(_ transcript: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(transcript)
                .font(TypeScale.body.font)
                .tracking(TypeScale.body.tracking)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let lastPartCount, transcription == .complete {
                Text(lastPartCount == 1 ? "1 part" : "\(lastPartCount) parts")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }
        }
        .transition(.opacity)
    }

    private func errorRow(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // The sentence is one element with a composed label; Retry stays its own
            // control, so combining the row cannot swallow the way out.
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Couldn't transcribe. Clip unchanged.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail)
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(detail.isEmpty
                                ? "Couldn't transcribe. Clip unchanged."
                                : "Couldn't transcribe. Clip unchanged. \(detail)")
            softAction("Retry") { beginEstimate() }
        }
    }

    private var stopButton: some View {
        softAction("Stop") { stopTranscription(markCancelled: true) }
    }

    /// A secondary action with a 44 pt *tap target*, not just a 44 pt layout box.
    ///
    /// `SoftButtonStyle` draws a capsule about 40 pt tall. `.frame(minHeight:)` applied
    /// outside the button grows the space around it and leaves the target at 40; putting
    /// the minimum inside the label — and a rectangle content shape before the frame —
    /// makes the target itself reach 44 pt.
    private func softAction(
        _ title: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
        .disabled(disabled)
    }

    private func beginEstimate() {
        guard isSpeechConfigured else {
            showsSpeechSettings = true
            return
        }
        guard let audioURL else {
            transcription = .error(SpeechTranscriptionService.SpeechTranscriptionError.noAudio.errorDescription ?? "")
            return
        }
        // A new transcribe always wins over the previous one, and the old task's
        // cleanup removes its own part files when it unwinds.
        stopTranscription(markCancelled: false)
        showsConsent = false
        estimate = nil
        lastPartCount = nil
        transcription = .estimating
        let run = UUID()
        runID = run

        transcriptionTask = Task { @MainActor in
            let guess = await SpeechTranscriptionService.shared.estimate(for: audioURL)
            guard !Task.isCancelled, runID == run else { return }
            estimate = guess
            transcription = .estimate
        }
    }

    private func requestSend() {
        // A double-tapped Send must not start a second run: the first part would be
        // uploaded and billed twice. The state is set synchronously below, so the
        // second tap in the same frame sees it.
        guard !transcription.isBusy else { return }
        guard isSpeechConfigured else {
            showsSpeechSettings = true
            return
        }
        if SpeechTranscriptionConsent.hasConsented(sessionID: sessionID, hostIdentity: speechIdentity) {
            startTranscription()
        } else {
            showsConsent = true
        }
    }

    private func startTranscription() {
        guard !transcription.isBusy else { return }
        guard let speechEndpoint,
              let key = LocalSettings.speechKey(),
              let audioURL,
              estimate != nil
        else {
            showsConsent = false
            transcription = .error(SpeechTranscriptionService.SpeechTranscriptionError.noKey.errorDescription ?? "")
            return
        }
        stopTranscription(markCancelled: false)
        showsConsent = false
        // Conversion runs first and locally. Saying "Sending part 1 of 3" while the WAV
        // is still being written claimed a request that had not been made; the first
        // `progress` callback, which fires right before the upload, moves to sending.
        transcription = .preparing
        let run = UUID()
        runID = run

        let reduceMotion = reduceMotion
        transcriptionTask = Task { @MainActor in
            do {
                let result = try await SpeechTranscriptionService.shared.transcribe(
                    clipURL: audioURL,
                    endpoint: speechEndpoint,
                    key: key,
                    progress: { part, total in
                        Task { @MainActor in
                            guard runID == run, transcription.isBusy else { return }
                            withAnimation(Motion.animation(.swap, reduceMotion: reduceMotion)) {
                                transcription = .sending(part: part, of: total)
                            }
                        }
                    }
                )
                // The user closed the player or changed the clip while the last reply
                // was in flight: a cancelled run writes nothing.
                guard !Task.isCancelled, runID == run else { return }
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard sessionManager.setTranscript(
                    text.isEmpty ? nil : text,
                    for: eventID,
                    in: sessionID
                ) else {
                    transcription = .error("The transcript could not be saved on this device.")
                    return
                }
                lastPartCount = result.partCount
                withAnimation(Motion.animation(.reveal, reduceMotion: reduceMotion)) {
                    transcription = text.isEmpty ? .empty : .complete
                }
            } catch {
                // First thing: a run that is no longer the current one must not write
                // .cancelled or .error into another clip's state.
                guard runID == run else { return }
                let cancelled = (error as? SpeechTranscriptionService.SpeechTranscriptionError) == .cancelled
                if Task.isCancelled || cancelled {
                    transcription = .cancelled
                    return
                }
                let detail = (error as? LocalizedError)?.errorDescription
                    ?? SpeechTranscriptionService.SpeechTranscriptionError.network.errorDescription
                    ?? ""
                transcription = .error(detail)
            }
        }
    }

    private func stopTranscription(markCancelled: Bool) {
        transcriptionTask?.cancel()
        transcriptionTask = nil
        // Invalidate any progress callback still queued on the main actor.
        runID = UUID()
        showsConsent = false
        if markCancelled, transcription.isBusy {
            transcription = .cancelled
        }
    }
}
