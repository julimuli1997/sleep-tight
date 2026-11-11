import AVFoundation
import CryptoKit
import Foundation
import OSLog

private let soundLog = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "sounds")

/// Category of a sound. Only used for the icon tint and for seeding the bundled
/// samples one-per-category; it never decides behaviour.
enum SoundCategory: String, Codable, CaseIterable {
    case rain
    case water
    case waves
    case fan
    case other

    var label: String {
        switch self {
        case .rain: return "Rain"
        case .water: return "Water"
        case .waves: return "Waves"
        case .fan: return "Noise"
        case .other: return "Other"
        }
    }

    /// Guessed from the file name so a fresh import lands in a sensible section.
    /// Deliberately crude: a wrong guess costs a colour, nothing else.
    static func guess(from name: String) -> SoundCategory {
        let lower = name.lowercased()
        if lower.contains("rain") || lower.contains("regen") { return .rain }
        if lower.contains("water") || lower.contains("stream") || lower.contains("bach")
            || lower.contains("river") || lower.contains("waterfall") { return .water }
        if lower.contains("wave") || lower.contains("ocean") || lower.contains("sea")
            || lower.contains("meer") { return .waves }
        if lower.contains("fan") || lower.contains("noise") || lower.contains("white")
            || lower.contains("pink") || lower.contains("brown") || lower.contains("lüfter") {
            return .fan
        }
        return .other
    }
}

/// One sound in the library. The audio file lives beside this record, never inside it.
struct SleepSound: Codable, Identifiable, Equatable {
    var id: UUID
    /// File name inside the sounds directory — not a URL: the app's container UUID
    /// changes on reinstall, an absolute path would go stale (see `ClipLocator`).
    var filename: String
    var title: String
    var category: SoundCategory
    var addedAt: Date
    var lastPlayedAt: Date?
    /// Remembered per sound, 0…1. New sounds start at 0.4 — a 3 a.m. waterfall at
    /// full volume is how you delete an app.
    var volume: Double
    var softenLoop: Bool
    var favorite: Bool
    /// Came with the app; deleting it only deletes this device's copy.
    var isBundled: Bool

    static let defaultVolume = 0.4
}

/// Where sounds live, how they get in, and what the library knows about them.
///
/// **Separate root from the clips, on purpose.** `AudioClipStore.enforceRetention()`
/// deletes audio to stay inside 500 MB / 30 days; clips are evidence for one night and
/// are meant to disappear. Sounds are user content. Two directories, two lifetimes, no
/// shared budget — a retention pass has no way to reach `Sounds/` because it never
/// looks outside its own directory.
///
/// In the opposite direction from clips, the sounds directory is **included in the
/// iCloud backup**: a curated library must survive a reinstall.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    /// Import limits. Generous enough for a real ambient track, tight enough to keep
    /// a mis-tap on a 3-hour podcast from becoming an "all night" sound.
    static let minimumDuration: TimeInterval = 1
    static let maximumDuration: TimeInterval = 12 * 60 * 60
    static let acceptedExtensions = ["m4a", "mp3", "wav", "aac", "caf", "aiff"]

    enum ImportError: LocalizedError {
        case unsupportedType(String)
        case unreadable(String)
        case tooShort
        case tooLong
        case notADirectory
        case duplicate(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedType(let ext):
                return "\(ext.isEmpty ? "This file" : ".\(ext)") is not an audio format this app can play. Try m4a, mp3, wav, aac or caf."
            case .unreadable(let name):
                return "\(name) could not be read as audio. It may be corrupt or use a codec iOS does not decode."
            case .tooShort:
                return "That file is shorter than a second — too short to loop."
            case .tooLong:
                return "That file is longer than 12 hours. Add a loop instead of an entire audiobook."
            case .notADirectory:
                return "The sound storage is not available."
            case .duplicate(let title):
                return "\"\(title)\" is already in your library."
            }
        }
    }

    @Published private(set) var sounds: [SleepSound] = []
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var lastError: String?

    private let fileManager = FileManager.default
    private let rootOverride: URL?
    /// Marked once the bundled samples were copied in, so a deleted sample does not
    /// reappear on the next launch.
    private static let seededKey = "sounds.seededSamples.v1"

    init(rootDirectory: URL? = nil) {
        rootOverride = rootDirectory
        load()
    }

    // MARK: - Location

    var directory: URL {
        if let rootOverride { return rootOverride }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SleepTracker/Sounds", isDirectory: true)
    }

    func url(for sound: SleepSound) -> URL {
        directory.appendingPathComponent(sound.filename)
    }

    private var indexURL: URL { directory.appendingPathComponent("sounds.json") }

    private func ensureDirectory() throws {
        guard !fileManager.fileExists(atPath: directory.path) else { return }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Included in the backup, unlike Clips/ — a library the user built by hand.
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        var mutable = directory
        try? mutable.setResourceValues(values)
    }

    // MARK: - Reading

    private func load() {
        do {
            try ensureDirectory()
        } catch {
            lastError = ImportError.notADirectory.errorDescription
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? decoder.decode([SleepSound].self, from: data) {
            // A record whose file vanished is not a sound; drop it instead of offering
            // a card that cannot play.
            sounds = decoded.filter { fileManager.fileExists(atPath: url(for: $0).path) }
        }
        seedBundledSamplesIfNeeded()
        refreshTotalBytes()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(sounds)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            soundLog.error("sounds.json could not be written: \(error.localizedDescription, privacy: .public)")
            lastError = "The sound library could not be saved."
        }
    }

    func refreshTotalBytes() {
        var total: Int64 = 0
        for sound in sounds {
            if let size = try? url(for: sound).resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        totalBytes = total
    }

    // MARK: - Bundled samples

    /// Four synthesised loops, one per category, copied into the library on first
    /// launch. They are generated by `scripts/make-sound-samples.py`, so they are
    /// reproducible and carry no licence.
    private func seedBundledSamplesIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.seededKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: Self.seededKey) }

        // xcodegen copies `Resources/Sounds/*.m4a` as loose resources into the bundle
        // root, so the lookup is by extension and then filtered by category name — an
        // unrelated audio file in the bundle can never become a library entry.
        let candidates = Bundle.main.urls(forResourcesWithExtension: "m4a", subdirectory: nil) ?? []
        let bundled = candidates.filter {
            SoundCategory(rawValue: $0.deletingPathExtension().lastPathComponent) != nil
        }
        guard !bundled.isEmpty else {
            soundLog.notice("no bundled samples found — library starts empty")
            return
        }
        for source in bundled.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let category = SoundCategory(rawValue: source.deletingPathExtension().lastPathComponent) ?? .other
            let filename = "bundled_\(source.lastPathComponent)"
            let destination = directory.appendingPathComponent(filename)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            do {
                try fileManager.copyItem(at: source, to: destination)
                sounds.append(SleepSound(
                    id: UUID(),
                    filename: filename,
                    title: category.label,
                    category: category,
                    addedAt: Date(),
                    lastPlayedAt: nil,
                    volume: SleepSound.defaultVolume,
                    softenLoop: true,
                    favorite: false,
                    isBundled: true
                ))
            } catch {
                soundLog.error("bundled sample \(filename, privacy: .public) could not be copied: \(error.localizedDescription, privacy: .public)")
            }
        }
        save()
    }

    // MARK: - Import

    /// Copies a picked file into the library. Caller passes the URL straight from
    /// `fileImporter`; the security scope is opened and closed here, because a
    /// bookmark to a file outside the sandbox must never outlive the import.
    @discardableResult
    func importSound(from source: URL) async throws -> SleepSound {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let ext = source.pathExtension.lowercased()
        guard Self.acceptedExtensions.contains(ext) else { throw ImportError.unsupportedType(ext) }

        let title = Self.cleanTitle(from: source.deletingPathExtension().lastPathComponent)
        if let existing = sounds.first(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
            throw ImportError.duplicate(existing.title)
        }

        // Probe before copying: a corrupt file should fail here, not when the user is
        // half asleep and taps play.
        let asset = AVURLAsset(url: source)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw ImportError.unreadable(source.lastPathComponent)
        }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw ImportError.unreadable(source.lastPathComponent) }
        guard seconds >= Self.minimumDuration else { throw ImportError.tooShort }
        guard seconds <= Self.maximumDuration else { throw ImportError.tooLong }

        if let duplicate = try duplicateSound(for: source) { throw ImportError.duplicate(duplicate.title) }

        try ensureDirectory()
        // Keep the extension (the decoder needs it) but not the name: the name is
        // user text, the file is ours.
        let filename = "sound_\(UUID().uuidString).\(ext.isEmpty ? "m4a" : ext)"
        let destination = directory.appendingPathComponent(filename)
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw ImportError.unreadable(source.lastPathComponent)
        }

        let sound = SleepSound(
            id: UUID(),
            filename: filename,
            title: title,
            category: SoundCategory.guess(from: title),
            addedAt: Date(),
            lastPlayedAt: nil,
            volume: SleepSound.defaultVolume,
            softenLoop: true,
            favorite: false,
            isBundled: false
        )
        sounds.append(sound)
        sort()
        save()
        refreshTotalBytes()
        soundLog.notice("imported sound \(sound.id.uuidString.prefix(8), privacy: .public), \(Int(seconds), privacy: .public)s")
        return sound
    }

    /// Same size and same first megabyte → same file. Cheap, and it catches the
    /// "Rain FINAL 2.m4a" case without hashing an entire album.
    private func duplicateSound(for source: URL) throws -> SleepSound? {
        let fingerprint = Self.fingerprint(of: source)
        guard let fingerprint else { return nil }
        for sound in sounds {
            guard let existing = Self.fingerprint(of: url(for: sound)) else { continue }
            if existing == fingerprint { return sound }
        }
        return nil
    }

    private static func fingerprint(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1_048_576)) ?? Data()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var hasher = SHA256()
        hasher.update(data: head)
        hasher.update(data: Data("\(size)".utf8))
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Mutating

    func rename(_ sound: SleepSound, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
        sounds[index].title = String(trimmed.prefix(80))
        save()
    }

    func setVolume(_ sound: SleepSound, to volume: Double) {
        guard let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
        sounds[index].volume = min(1, max(0, volume))
        save()
    }

    func setSoftenLoop(_ sound: SleepSound, to soften: Bool) {
        guard let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
        sounds[index].softenLoop = soften
        save()
    }

    func toggleFavorite(_ sound: SleepSound) {
        guard let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
        sounds[index].favorite.toggle()
        sort()
        save()
    }

    func markPlayed(_ sound: SleepSound) {
        guard let index = sounds.firstIndex(where: { $0.id == sound.id }) else { return }
        sounds[index].lastPlayedAt = Date()
        sort()
        save()
    }

    /// Removes the record and the file. Bundled samples go too — the user asked for it;
    /// the seed flag keeps them from coming back.
    func delete(_ sound: SleepSound) {
        try? fileManager.removeItem(at: url(for: sound))
        sounds.removeAll { $0.id == sound.id }
        save()
        refreshTotalBytes()
    }

    /// Favourites first, then most recently played, then title. Deterministic, so the
    /// grid does not reshuffle for no reason.
    private func sort() {
        sounds.sort { lhs, rhs in
            if lhs.favorite != rhs.favorite { return lhs.favorite }
            let left = lhs.lastPlayedAt ?? lhs.addedAt
            let right = rhs.lastPlayedAt ?? rhs.addedAt
            if left != right { return left > right }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: - Helpers

    /// "Rain_FINAL 2" → "Rain", so a library does not read like a file browser.
    static func cleanTitle(from filename: String) -> String {
        var title = filename
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        for noise in ["final", "copy", "kopie", "master", "export"] {
            title = title.replacingOccurrences(of: noise, with: "", options: .caseInsensitive)
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = title.range(of: #"\s*\(?\d+\)?$"#, options: .regularExpression) {
            title.removeSubrange(range)
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled sound" : String(title.prefix(80))
    }
}
