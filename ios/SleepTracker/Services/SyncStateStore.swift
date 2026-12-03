import Foundation

struct SessionSyncState: Codable, Equatable {
    var localHash: String
    var serverUpdatedAt: Date
    var status: String
}

/// Per-session sync bookkeeping in UserDefaults. No tokens, no session payloads.
@MainActor
final class SyncStateStore {
    static let shared = SyncStateStore()

    private static let statesKey = "sync.sessionStates"
    private static let deletionsKey = "sync.pendingDeletions"
    private static let lastSyncKey = "sync.lastSyncAt"

    private let defaults: UserDefaults
    private var states: [String: SessionSyncState]
    private var deletions: Set<UUID>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.statesKey),
           let decoded = try? JSONDecoder().decode([String: SessionSyncState].self, from: data) {
            states = decoded
        } else {
            states = [:]
        }
        let deletionStrings = defaults.stringArray(forKey: Self.deletionsKey) ?? []
        deletions = Set(deletionStrings.compactMap(UUID.init(uuidString:)))
    }

    func state(for id: UUID) -> SessionSyncState? {
        states[id.uuidString]
    }

    func setSynced(
        id: UUID,
        localHash: String,
        serverUpdatedAt: Date,
        status: String
    ) {
        states[id.uuidString] = SessionSyncState(
            localHash: localHash,
            serverUpdatedAt: serverUpdatedAt,
            status: status
        )
        persistStates()
    }

    func removeState(for id: UUID) {
        guard states.removeValue(forKey: id.uuidString) != nil else { return }
        persistStates()
    }

    func recordDeletion(_ id: UUID) {
        states.removeValue(forKey: id.uuidString)
        deletions.insert(id)
        persistStates()
        persistDeletions()
    }

    func clearDeletion(_ id: UUID) {
        guard deletions.remove(id) != nil else { return }
        persistDeletions()
    }

    var pendingDeletions: Set<UUID> { deletions }

    var lastSyncAt: Date? {
        get { defaults.object(forKey: Self.lastSyncKey) as? Date }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.lastSyncKey)
            } else {
                defaults.removeObject(forKey: Self.lastSyncKey)
            }
        }
    }

    func reset() {
        states.removeAll()
        deletions.removeAll()
        defaults.removeObject(forKey: Self.statesKey)
        defaults.removeObject(forKey: Self.deletionsKey)
        defaults.removeObject(forKey: Self.lastSyncKey)
    }

    private func persistStates() {
        if let data = try? JSONEncoder().encode(states) {
            defaults.set(data, forKey: Self.statesKey)
        }
    }

    private func persistDeletions() {
        defaults.set(deletions.map(\.uuidString).sorted(), forKey: Self.deletionsKey)
    }
}
