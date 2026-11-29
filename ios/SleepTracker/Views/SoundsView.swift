import SwiftUI
import UniformTypeIdentifiers

/// The Sounds tab: a small library of loops you fall asleep to.
///
/// The one rule the whole screen is built around: a sound is a *falling-asleep* feature.
/// It fades out after an hour by default, and a recording night always wins — the badge
/// says so instead of leaving the user to guess why the rain stopped.
struct SoundsView: View {
    @StateObject private var library = SoundLibrary.shared
    @ObservedObject private var player = SoundPlayer.shared
    @ObservedObject private var audioSession = AudioSessionController.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var showingImporter = false
    @State private var detail: SleepSound?
    @State private var importError: String?
    /// nil = "runs until I stop it". Default is the one-hour fade from the plan.
    @State private var timerMinutes: Int? = SoundPlayer.defaultTimerMinutes
    /// The pill bar's measured clearance. This list used to end with the literal
    /// `120`, and at AX sizes the bar's labels scale past it — the last block then ends
    /// under the pill, which is the failure `Theme.swift` warns about by name.
    @Environment(\.barClearance) private var barClearance

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    init() {
        // Diagnostic only, inert without the flag: `-ui.sound detail` opens the first
        // sound's sheet at launch, because a headless device has nobody to tap the
        // info circle — same reason the tabs and History's graph have flags.
        _detail = State(initialValue: UserDefaults.standard.string(forKey: "ui.sound") == "detail"
                        ? SoundLibrary.shared.sounds.first : nil)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        intro
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(library.sounds) { sound in
                                SoundCard(
                                    sound: sound,
                                    isPlaying: isPlaying(sound),
                                    isCurrent: player.current?.id == sound.id,
                                    action: { Task { await toggle(sound) } },
                                    showDetail: { detail = sound }
                                )
                            }
                            addCard
                        }
                        storageFooter
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, barClearance + 8)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Sounds")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.indigo)
            .safeAreaInset(edge: .bottom) {
                if player.current != nil {
                    nowPlayingBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .sheet(item: $detail) { sound in
                SoundDetailSheet(sound: sound, library: library, player: player, timerMinutes: $timerMinutes)
            }
            .alert("Sound not added", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
        }
    }

    // MARK: - Pieces

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Fall asleep to something steady.")
                .font(.system(.headline, design: .rounded))
            Text(audioSession.mode == .recording
                 ? "A recording is running, so playback is muted. Sounds come back when the night ends."
                 : "Loops gaplessly, fades out after an hour unless you pick another time. A recording night always stops the sound first.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addCard: some View {
        Button {
            showingImporter = true
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.ink(.indigo, scheme))
                Text("Add sound")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 128)
            .background {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline(scheme), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a sound from Files")
    }

    private var storageFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(library.sounds.count) sound\(library.sounds.count == 1 ? "" : "s") · "
                 + ByteCountFormatter.string(fromByteCount: library.totalBytes, countStyle: .file))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Sounds are kept in the app's own storage and included in your device backup — unlike recordings, which are deleted after one night.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var nowPlayingBar: some View {
        if let sound = player.current {
            HStack(spacing: 12) {
                ZStack {
                    let paint = PillResolver.paint(.control(.icon(sound.category.tintRole)),
                                                   .app(scheme, contrast: contrast))
                    Circle().fill(paint.fill).frame(width: 38, height: 38)
                    Image(systemName: sound.category.symbol)
                        .font(.system(size: 16))
                        .foregroundStyle(paint.ink)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(sound.title)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .lineLimit(1)
                    Text(timerLine)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(player.isStopping ? Theme.ink(.coral, scheme) : .secondary)
                }

                Spacer(minLength: 6)

                Button {
                    Task { await toggle(sound) }
                } label: {
                    let paint = PillResolver.paint(.control(.icon(.brand)), .app(scheme, contrast: contrast))
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(paint.fill))
                        .foregroundStyle(paint.ink)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause \(sound.title)" : "Play \(sound.title)")

                Button {
                    player.stop(fadeOut: 3)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop the sound now")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
            }
        }
    }

    private var timerLine: String {
        if player.isStopping { return "fading out…" }
        if player.timer.isRunning {
            let left = player.timer.format(player.timer.remaining)
            return player.timer.isFading ? "fading out · \(left) left" : "stops in \(left)"
        }
        return "plays until you stop it"
    }

    // MARK: - Behaviour

    private func isPlaying(_ sound: SleepSound) -> Bool {
        player.current?.id == sound.id && player.isPlaying
    }

    private func toggle(_ sound: SleepSound) async {
        await player.toggle(sound, url: library.url(for: sound), minutes: timerMinutes)
        if player.isPlaying, player.current?.id == sound.id {
            library.markPlayed(sound)
        }
        if let message = player.errorMessage {
            importError = message
            player.setVolume(player.volume) // no-op, keeps the error from outliving the alert
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task {
                do {
                    let sound = try await library.importSound(from: url)
                    await MainActor.run { detail = sound }
                } catch {
                    importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        case .failure(let error):
            importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - Card

private struct SoundCard: View {
    let sound: SleepSound
    let isPlaying: Bool
    let isCurrent: Bool
    let action: () -> Void
    let showDetail: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        let paint = PillResolver.paint(.control(.icon(sound.category.tintRole)),
                                                       .app(scheme, contrast: contrast))
                        Circle().fill(paint.fill).frame(width: 40, height: 40)
                        Image(systemName: isPlaying ? "pause.fill" : sound.category.symbol)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(paint.ink)
                    }
                    Spacer()
                    if sound.favorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink(.coral, scheme))
                    }
                    Button(action: showDetail) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Details for \(sound.title)")
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(sound.title)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .fill(Theme.surface(scheme))
                    .shadow(color: Theme.shadow(scheme), radius: 10, y: 4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous)
                    .strokeBorder(
                        isCurrent ? Theme.indigo.opacity(0.5) : Theme.hairline(scheme),
                        lineWidth: isCurrent ? 1.5 : 1
                    )
            }
            .scaleEffect(isPlaying ? 0.985 : 1)
            .animation(Motion.animation(.press, reduceMotion: reduceMotion), value: isPlaying)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(sound.title), \(sound.category.label)")
        .accessibilityValue(isPlaying ? "playing" : "stopped")
        .accessibilityHint(isPlaying ? "Pauses the sound" : "Plays this sound")
    }
}

// MARK: - Detail

private struct SoundDetailSheet: View {
    let sound: SleepSound
    @ObservedObject var library: SoundLibrary
    @ObservedObject var player: SoundPlayer
    @Binding var timerMinutes: Int?
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var volume: Double
    @State private var soften: Bool

    init(sound: SleepSound, library: SoundLibrary, player: SoundPlayer, timerMinutes: Binding<Int?>) {
        self.sound = sound
        self.library = library
        self.player = player
        _timerMinutes = timerMinutes
        _title = State(initialValue: sound.title)
        _volume = State(initialValue: sound.volume)
        _soften = State(initialValue: sound.softenLoop)
    }

    private var stored: SleepSound {
        library.sounds.first { $0.id == sound.id } ?? sound
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $title)
                        .onSubmit { library.rename(stored, to: title) }
                    LabeledContent("Added", value: sound.addedAt.formatted(date: .abbreviated, time: .omitted))
                    LabeledContent("Size", value: ByteCountFormatter.string(
                        fromByteCount: (try? library.url(for: sound).resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0,
                        countStyle: .file
                    ))
                } header: {
                    // "Sound" twice under each other — the navigation title and this
                    // header said the same word on consecutive lines.
                    SectionLabel(text: "File")
                } footer: {
                    Text("The name is yours to change; the file keeps its own identifier so a rename never breaks the library.")
                }
                .formSurface()

                Section {
                    HStack {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary).font(.caption)
                        Slider(value: $volume, in: 0...1) { editing in
                            if !editing { library.setVolume(stored, to: volume) }
                        }
                        .onChange(of: volume) { _, value in
                            if player.current?.id == sound.id { player.setVolume(value) }
                        }
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).font(.caption)
                    }
                } header: {
                    SectionLabel(text: "Volume")
                } footer: {
                    Text("Remembered for this sound. New sounds start at 40 % — a waterfall at full volume at 3 a.m. is not a kindness.")
                }
                .formSurface()

                Section {
                    Picker("Stops after", selection: $timerMinutes) {
                        Text("Never").tag(Int?.none)
                        ForEach(SleepTimerController.presets, id: \.self) { minutes in
                            Text(minutes == 60 ? "1 hour (default)" : "\(minutes) min").tag(Int?.some(minutes))
                        }
                    }
                } footer: {
                    Text("The fade is the last 30 seconds, quiet enough to fall asleep inside it. A recording night stops the sound earlier regardless.")
                }
                .formSurface()

                Section {
                    Toggle("Soften the loop point", isOn: $soften)
                        .onChange(of: soften) { _, value in library.setSoftenLoop(stored, to: value) }
                } footer: {
                    Text("Crossfades the end into the beginning, so a rain recording that does not loop cleanly cannot click once per pass. Applies the next time you play it.")
                }
                .formSurface()

                Section {
                    Toggle("Favourite", isOn: Binding(
                        get: { stored.favorite },
                        set: { _ in library.toggleFavorite(stored) }
                    ))
                    Button("Delete sound", role: .destructive) {
                        if player.current?.id == sound.id { player.stop() }
                        library.delete(stored)
                        dismiss()
                    }
                } footer: {
                    if sound.isBundled {
                        Text("This one came with the app. Deleting removes it from this iPhone; it does not come back on relaunch.")
                    } else {
                        Text("Deleting removes the file from this iPhone. There is no copy anywhere else.")
                    }
                }
                .formSurface()
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .tint(Theme.indigo)
            .navigationTitle("Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        library.rename(stored, to: title)
                        library.setVolume(stored, to: volume)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Category styling

extension SoundCategory {
    var symbol: String {
        switch self {
        case .rain: return "cloud.rain.fill"
        case .water: return "drop.fill"
        case .waves: return "water.waves"
        case .fan: return "wind"
        case .other: return "waveform"
        }
    }

    /// The category's hue, named by meaning. The circle's fill and its glyph are one
    /// resolved pair (2.59:1 when the glyph was the same tint at 15 %); the view never
    /// picks a colour.
    var tintRole: RoleHue {
        switch self {
        case .rain: return .brand
        case .water: return .mint
        case .waves: return .violet
        case .fan: return .gold
        case .other: return .gold
        }
    }
}
