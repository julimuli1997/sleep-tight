import Combine
import Foundation

/// Glue between a session's events, the player and the sleep timer.
///
/// Owns the selection (which clip is loaded) and the reaction to interruptions. Both
/// features in one place on purpose: the sleep timer is only meaningful while this
/// player owns the audio session, and navigation between views must not drop it.
///
/// There is no download path any more. Every clip this player can reach was recorded
/// on this phone, so "load" means "find the file" — and when the file is gone (the
/// audio is deleted after one night), the error says that instead of pretending a
/// network fetch might help.
@MainActor
final class ClipPlaybackController: ObservableObject {
    let player = ClipPlayer()
    let timer = SleepTimerController()

    @Published private(set) var selectedEventID: UUID?
    @Published private(set) var preparingEventID: UUID?
    @Published private(set) var errorMessage: String?
    @Published private(set) var cachedBytes: Int64 = 0
    @Published private(set) var loadedTitle: String?
    @Published private(set) var loadedSubtitle: String?
    @Published private(set) var isPlayerVisible = false

    private let store = AudioClipStore.shared
    private let audioSession = AudioSessionController.shared
    private var cancellables = Set<AnyCancellable>()
    private var wasPlayingBeforeInterruption = false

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

    /// Whether tapping this event can play anything at all. The UI greys out the rest
    /// instead of offering a button that only produces "audio is gone".
    func isPlayable(_ event: AudioEvent) -> Bool {
        store.localURL(for: event) != nil
    }

    /// Tapping the clip that is already loaded toggles playback; tapping another one
    /// swaps the item (and keeps a running sleep timer counting).
    func toggle(event: AudioEvent, autoplay: Bool = true) async {
        if selectedEventID == event.id, player.loadedEventID == event.id {
            await player.toggle()
            return
        }
        await load(event: event, autoplay: autoplay)
    }

    private func load(event: AudioEvent, autoplay: Bool) async {
        preparingEventID = event.id
        errorMessage = nil
        defer { preparingEventID = nil }
        guard let url = store.localURL(for: event) else {
            errorMessage = "The audio for this night was deleted after the next one started. "
                + "Its transcript and metrics are still part of the analysis."
            return
        }
        await player.load(url: url, eventID: event.id, autoplay: autoplay)
        selectedEventID = event.id
        loadedTitle = event.eventType.capitalized
        loadedSubtitle = event.occurredAt.formatted(date: .omitted, time: .standard)
        isPlayerVisible = true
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
