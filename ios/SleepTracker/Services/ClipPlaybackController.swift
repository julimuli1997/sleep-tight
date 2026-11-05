import Combine
import Foundation

/// Glue between a session's events, the player and the sleep timer.
///
/// Owns the selection (which clip is loaded), the download/prefetch policy, and
/// the reaction to interruptions. Both features in one place on purpose: the
/// sleep timer is only meaningful while this player owns the audio session, and
/// navigation between views must not drop it.
@MainActor
final class ClipPlaybackController: ObservableObject {
    let player = ClipPlayer()
    let timer = SleepTimerController()

    @Published private(set) var selectedEventID: UUID?
    @Published private(set) var preparingEventID: UUID?
    @Published private(set) var errorMessage: String?
    @Published private(set) var cachedBytes: Int64 = 0
    /// What the player is showing, so the view can render it without owning the
    /// event model (a finding may reference a clip that has no local event).
    @Published private(set) var loadedTitle: String?
    @Published private(set) var loadedSubtitle: String?
    @Published private(set) var isPlayerVisible = false

    private let store = AudioClipStore.shared
    private let audioSession = AudioSessionController.shared
    private var cancellables = Set<AnyCancellable>()
    private var wasPlayingBeforeInterruption = false
    /// Clips pre-loaded per session. Ten 30 s clips ≈ 800 KB, which is what makes
    /// a tap feel instant without turning the cache into a night's worth of audio.
    private let prefetchLimit = 10

    init() {
        timer.onFade = { [weak self] factor in
            self?.player.setVolume(Float(factor))
        }
        timer.onExpire = { [weak self] in
            guard let self else { return }
            // Fade already brought the volume to zero; stop, restore volume,
            // release the session so an alarm or music gets the route back.
            self.player.stop()
        }

        audioSession.$isInterrupted
            .removeDuplicates()
            .sink { [weak self] interrupted in
                guard let self else { return }
                if interrupted {
                    self.wasPlayingBeforeInterruption = self.player.isPlaying
                    if self.player.isPlaying { self.player.pauseForInterruption() }
                    self.timer.pause()
                } else if self.wasPlayingBeforeInterruption, self.audioSession.shouldResumeAfterInterruption {
                    Task { await self.player.play() }
                    self.timer.resume()
                }
            }
            .store(in: &cancellables)

        cachedBytes = store.totalBytes()
    }

    // MARK: - Selection

    func isSelected(_ event: AudioEvent) -> Bool {
        selectedEventID == event.id
    }

    /// Tapping the clip that is already loaded toggles playback; tapping another
    /// one swaps the item (and keeps a running sleep timer counting).
    func toggle(event: AudioEvent, session: SleepSession, apiClient: APIClient) async {
        if selectedEventID == event.id, player.loadedEventID == event.id {
            await player.toggle()
            return
        }
        await load(event: event, session: session, autoplay: true, apiClient: apiClient)
    }

    /// A finding cites a remote event id; it may have no local counterpart
    /// (session recorded on another device), so it is addressed directly.
    func playRemote(
        sessionID: Int,
        eventID: Int,
        title: String,
        subtitle: String,
        apiClient: APIClient,
        autoplay: Bool = true
    ) async {
        preparingEventID = nil
        errorMessage = nil
        do {
            let url = try await store.url(sessionID: sessionID, eventID: eventID, apiClient: apiClient)
            await player.load(url: url, eventID: UUID(), autoplay: autoplay)
            selectedEventID = nil
            loadedTitle = title
            loadedSubtitle = subtitle
            isPlayerVisible = true
            cachedBytes = store.totalBytes()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func load(event: AudioEvent, session: SleepSession, autoplay: Bool, apiClient: APIClient) async {
        preparingEventID = event.id
        errorMessage = nil
        defer { preparingEventID = nil }
        do {
            let url = try await store.url(
                for: event,
                sessionID: session.remoteID ?? 0,
                apiClient: apiClient
            )
            await player.load(url: url, eventID: event.id, autoplay: autoplay)
            selectedEventID = event.id
            loadedTitle = event.eventType.capitalized
            loadedSubtitle = event.occurredAt.formatted(date: .omitted, time: .standard)
            isPlayerVisible = true
            cachedBytes = store.totalBytes()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Prefetch

    /// Warms the cache for a session's clips so the first tap does not wait on TLS.
    /// Failures are ignored: this is an optimisation, not a requirement.
    func prefetch(session: SleepSession, apiClient: APIClient) async {
        guard let sessionID = session.remoteID else { return }
        let candidates = session.events.filter { $0.remoteID != nil }.prefix(prefetchLimit)
        for event in candidates {
            guard let eventID = event.remoteID else { continue }
            if store.localURL(for: event) != nil { continue }
            if FileManager.default.fileExists(atPath: store.cachedURL(sessionID: sessionID, eventID: eventID).path) { continue }
            _ = try? await store.url(sessionID: sessionID, eventID: eventID, apiClient: apiClient)
        }
        cachedBytes = store.totalBytes()
    }

    // MARK: - Sleep timer

    func startTimer(minutes: Int) {
        timer.start(minutes: minutes)
    }

    func cancelTimer() {
        timer.cancel()
        player.setVolume(1)
    }

    /// Called when leaving the detail view: keep audio alive if the user asked
    /// for it, otherwise release the session.
    func handleDisappear() {
        if !player.isPlaying {
            player.stop()
            isPlayerVisible = player.loadedEventID != nil
        }
    }

    func dismissPlayer() {
        player.teardown()
        isPlayerVisible = false
        loadedTitle = nil
        loadedSubtitle = nil
    }

    func refreshStorage() {
        cachedBytes = store.totalBytes()
    }
}
