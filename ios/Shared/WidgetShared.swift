import Foundation
import Security
import OSLog

/// The whole contract between the app and its widget.
///
/// Compiled into **both** targets (`ios/Shared/` is listed in the app's and the widget's
/// sources), so the two processes cannot disagree about the channel, the item names or
/// the shape of a command. It is deliberately tiny: one snapshot of what the night is
/// doing, and one pending button press.
///
/// Nothing here is audio, a transcript or a key. The widget renders four facts and needs
/// nothing else — a wider bridge would be a second copy of the app's data model in a
/// channel that has none of its retention rules.
enum WidgetBridge {
    /// The App Group both entitlements files would like to use. Measured on this Mac
    /// (2026-11-18): the team's 7-day profile grants no `application-groups`, so Xcode
    /// signs the app without it and rewrites the entitlements file to `<dict/>`. The
    /// container is therefore `nil` today and the keychain is the live channel — see
    /// `WidgetChannel` and docs/widget.md §3.
    static let appGroup = "group.com.julimuli1997.SleepTracker"

    /// Keychain item addresses. Both targets declare the same `keychain-access-groups`
    /// entry, which is what makes one item visible to the app and to the widget.
    static let keychainService = "com.julimuli1997.SleepTracker.widget"
    static let keychainGroup = "MGUHXFAC67.com.julimuli1997.SleepTracker.shared"
    static let snapshotAccount = "snapshot"
    static let commandAccount = "command"

    /// Darwin notification: the app is asleep between reloads, this is what wakes its
    /// handler the moment a button is pressed instead of at the next poll.
    static let darwinNotification = "com.julimuli1997.SleepTracker.widgetCommand" as CFString

    /// The widget's `kind`. Lives here so the app can ask WidgetKit to reload it
    /// (`reloadTimelines(ofKind:)`) without importing the extension's types.
    static let widgetKind = "SleepTimeWidget"
    static let accessoryWidgetKind = "SleepAccessoryWidget"
    static let kinds = [widgetKind, accessoryWidgetKind]
    static let armedGrace: TimeInterval = 2 * 3600
    static let maximumRecordingSeconds = 8 * 3600
    static let recordingURL = url("sleeptight://recording")
    static let sleepURL = url("sleeptight://sleep")

    /// The URLs are compile-time literals; a failure here is a programming error, not a
    /// runtime condition. Guarded so a typo is named instead of crashing on `!`.
    private static func url(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            preconditionFailure("Invalid widget URL: \(string)")
        }
        return url
    }

    /// `nil` when the entitlement is missing or the process is not allowed to see the
    /// group — the one failure mode that has to be visible rather than silent.
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }
}

// MARK: - Snapshot

/// What the widget draws. Three states, exclusive — the same `idle / armed / recording`
/// split the app's own state machine uses, because a widget that invents a fourth
/// ("recording but stopped") is a bug the user cannot clear from the Home Screen.
struct WidgetSnapshot: Codable, Equatable {
    enum Phase: String, Codable {
        case idle
        case armed
        case recording
    }

    var phase: Phase
    /// When the current capture opened — the live timer counts up from here, so the
    /// widget does not need a timeline reload every second.
    var startedAt: Date?
    /// When an armed night is due to open; `nil` unless `phase == .armed`.
    var armedStartsAt: Date?
    /// Length of the most recent finished night, in seconds.
    var lastNightSeconds: Int?
    var lastNightEndedAt: Date?
    /// Frozen by the app, from the same finished session as the duration and end date.
    var lastNightScore: Int?
    var sessionID: UUID?
    var capability: WidgetCapability?
    var lastStartFailureAt: Date?
    var lastHeartbeatAt: Date?
    /// Only present for sessions with a hard deadline (not in-app full nights).
    var recordingDeadline: Date? = nil

    init(
        phase: Phase = .idle,
        startedAt: Date? = nil,
        armedStartsAt: Date? = nil,
        lastNightSeconds: Int? = nil,
        lastNightEndedAt: Date? = nil,
        lastNightScore: Int? = nil,
        sessionID: UUID? = nil,
        capability: WidgetCapability? = nil,
        lastStartFailureAt: Date? = nil,
        lastHeartbeatAt: Date? = nil
    ) {
        self.phase = phase
        self.startedAt = startedAt
        self.armedStartsAt = armedStartsAt
        self.lastNightSeconds = lastNightSeconds
        self.lastNightEndedAt = lastNightEndedAt
        self.lastNightScore = lastNightScore
        self.sessionID = sessionID
        self.capability = capability
        self.lastStartFailureAt = lastStartFailureAt
        self.lastHeartbeatAt = lastHeartbeatAt
    }

    static func sample(at date: Date, calendar: Calendar = .current) -> Self {
        Self(lastNightSeconds: 7 * 3600 + 13 * 60,
             lastNightEndedAt: calendar.startOfDay(for: date).addingTimeInterval(-1),
             lastNightScore: 92)
    }

    /// "7h 13m", "<1 min" — the app's own `SleepSession.durationLabel` wording, so the
    /// widget and History never describe the same night two different ways.
    static func durationLabel(seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 1 { return "<1 min" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }

    /// The frozen last-night fields `WidgetSync.applyRecentNight` writes. Extracted so a
    /// harness can exercise the arithmetic without a session manager.
    static func recentNightFields(startedAt: Date, endedAt: Date) -> (seconds: Int, endedAt: Date) {
        (max(0, Int(endedAt.timeIntervalSince(startedAt))), endedAt)
    }
}

struct WidgetCapability: Codable, Equatable {
    enum StartMode: String, Codable { case inApp, background }
    enum Microphone: String, Codable { case undetermined, granted, denied }

    var startMode: StartMode = .inApp
    var microphone: Microphone = .undetermined
    var liveActivities = false

    init(microphone: Microphone, startMode: StartMode = .inApp, liveActivities: Bool = false) {
        self.microphone = microphone
        self.startMode = startMode
        self.liveActivities = liveActivities
    }

    private enum CodingKeys: String, CodingKey { case startMode, microphone, liveActivities }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        startMode = try fields.decodeIfPresent(StartMode.self, forKey: .startMode) ?? .inApp
        microphone = try fields.decodeIfPresent(Microphone.self, forKey: .microphone) ?? .undetermined
        liveActivities = try fields.decodeIfPresent(Bool.self, forKey: .liveActivities) ?? false
    }
}

// MARK: - Commands

/// The one thing a widget button can ask for. A press writes the item and posts the
/// Darwin notification; the app reads it wherever it happens to be listening.
enum WidgetCommand: Codable, Equatable {
    case start, stop  // v1 wire compatibility only; neither can safely run later.
    case stopSession(UUID)

    private struct Scoped: Codable {
        let action: String
        let sessionID: UUID
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let raw = try? value.decode(String.self) {
            switch raw {
            case "start": self = .start
            case "stop": self = .stop
            default:
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown widget action")
            }
            return
        }
        let scoped = try value.decode(Scoped.self)
        guard scoped.action == "stop" else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown widget action")
        }
        self = .stopSession(scoped.sessionID)
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .start: try value.encode("start")
        case .stop: try value.encode("stop")
        case .stopSession(let id): try value.encode(Scoped(action: "stop", sessionID: id))
        }
    }

    func matchesRecording(_ id: UUID?) -> Bool {
        guard case .stopSession(let target) = self else { return false }
        return target == id
    }
}

// MARK: - Channel

/// Which channel a process is actually using. Logged by the app, because "the widget
/// shows stale data" is nearly always "the bridge fell back to a channel the extension
/// cannot read" — that has to be a value, not a theory.
enum WidgetChannel: String {
    /// Available with a paid team: a real shared container, the normal solution.
    case appGroup
    /// What this Mac's free Apple ID can provision: one keychain item per blob.
    case keychain
    case unavailable
}

/// Read/write for both processes, on whichever channel exists.
///
/// The choice is made at runtime from what is actually granted — not from a build flag —
/// so the day the team gains App Groups the widget moves to the container without a code
/// change. Every write is atomic (a keychain item is; a `.atomic` file write is): the
/// widget reads whenever the system reloads it, and a half-written snapshot would decode
/// as "no data", which looks exactly like "you never recorded a night".
enum WidgetStore {
    /// Probed once per process, except for a negative answer: `.unavailable` is what a
    /// pre-first-unlock keychain probe returns, and that can become usable later in the
    /// same process. A positive answer cannot change while the process lives.
    private static var probedChannel: WidgetChannel?

    static var activeChannel: WidgetChannel {
        if let probedChannel, probedChannel != .unavailable { return probedChannel }
        let resolved: WidgetChannel
        if WidgetBridge.container != nil {
            resolved = .appGroup
        } else {
            resolved = KeychainChannel.isUsable ? .keychain : .unavailable
        }
        probedChannel = resolved == .unavailable ? nil : resolved
        return resolved
    }

    private static let log = Logger(subsystem: "com.julimuli1997.SleepTracker", category: "widget")

    // MARK: Snapshot

    static func load() -> WidgetSnapshot? {
        guard let data = read(WidgetBridge.snapshotAccount) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(WidgetSnapshot.self, from: data)
        } catch {
            // Corrupt or legacy JSON is not "no night yet": say so, then keep the nil
            // fallback so a bad item never takes the tile down.
            log.error("widget snapshot decode failed — account \(WidgetBridge.snapshotAccount, privacy: .public), channel \(activeChannel.rawValue, privacy: .public): \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let data = encodeForStorage(snapshot) else { return false }
        return write(data, account: WidgetBridge.snapshotAccount)
    }

    static func encodeForStorage(_ snapshot: WidgetSnapshot) -> Data? {
        var snapshot = snapshot
        snapshot.lastNightScore = snapshot.lastNightScore.map { min(100, max(0, $0)) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(snapshot)
    }

    // MARK: Commands

    @discardableResult
    static func request(_ command: WidgetCommand) -> Bool {
        guard let data = try? JSONEncoder().encode(command),
              write(data, account: WidgetBridge.commandAccount) else { return false }
        // Best effort: if nobody is listening the item still holds the command, and the
        // app drains it on its next activation or while it is recording.
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(WidgetBridge.darwinNotification),
            nil,
            nil,
            true
        )
        return true
    }

    /// Reads and removes the pending command, so a press is performed exactly once.
    /// Decode first: a corrupt item is still removed (it can never run), but the failure
    /// is logged instead of being swallowed as "no command".
    static func takePendingCommand() -> WidgetCommand? {
        guard let data = read(WidgetBridge.commandAccount) else { return nil }
        do {
            let command = try JSONDecoder().decode(WidgetCommand.self, from: data)
            delete(WidgetBridge.commandAccount)
            return command
        } catch {
            log.error("widget command decode failed — account \(WidgetBridge.commandAccount, privacy: .public): \(error.localizedDescription, privacy: .private)")
            delete(WidgetBridge.commandAccount)
            return nil
        }
    }

    static func hasPendingCommand() -> Bool {
        read(WidgetBridge.commandAccount) != nil
    }

    // MARK: Plumbing

    private static func read(_ account: String) -> Data? {
        if let container = WidgetBridge.container {
            return try? Data(contentsOf: container.appendingPathComponent(fileName(account)))
        }
        return KeychainChannel.read(account)
    }

    @discardableResult
    private static func write(_ data: Data, account: String) -> Bool {
        if let container = WidgetBridge.container {
            let url = container.appendingPathComponent(fileName(account))
            return (try? data.write(to: url, options: .atomic)) != nil
        }
        return KeychainChannel.write(data, account: account)
    }

    private static func delete(_ account: String) {
        if let container = WidgetBridge.container {
            try? FileManager.default.removeItem(at: container.appendingPathComponent(fileName(account)))
            return
        }
        KeychainChannel.delete(account)
    }

    private static func fileName(_ account: String) -> String { "widget-\(account).json" }
}

// MARK: - Keychain channel

/// One generic-password item per blob, in the group both targets declare.
///
/// `kSecAttrAccessibleAfterFirstUnlock`: the Home Screen tile is drawn before the phone
/// is unlocked, but not before the first unlock after a reboot — and a night that began
/// before a reboot is over anyway. A locked-out read fails with
/// `errSecInteractionNotAllowed`, which surfaces as "no snapshot" rather than a wrong one.
enum KeychainChannel {
    /// A probe, not a guess: whether the entitlement survived signing is the only thing
    /// that decides this, and on this Mac it was silently dropped once already.
    static var isUsable: Bool {
        if read(WidgetBridge.snapshotAccount) != nil { return true }
        // A diagnostic must never become a second snapshot writer.
        let probe = "probe-\(UUID().uuidString)"
        guard write(Data([0]), account: probe) else { return false }
        delete(probe)
        return true
    }

    static func read(_ account: String) -> Data? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func write(_ data: Data, account: String) -> Bool {
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(base(account) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: WidgetBridge.keychainService,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: WidgetBridge.keychainGroup,
        ]
    }
}
