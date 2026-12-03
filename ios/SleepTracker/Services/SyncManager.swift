import Combine
import Foundation

/// Foreground session sync: upload local finished nights, apply queued
/// deletions, then pull server sessions that are missing locally. Conflicts are
/// recorded and left untouched on both sides.
@MainActor
final class SyncManager: ObservableObject {
    static let shared = SyncManager()

    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var conflictCount = 0
    @Published private(set) var uploadedCount = 0
    @Published private(set) var downloadedCount = 0

    private let api: SyncAPI
    private let store: SyncStateStore

    init(api: SyncAPI = SyncAPI(), store: SyncStateStore = .shared) {
        self.api = api
        self.store = store
        self.lastSyncAt = store.lastSyncAt
    }

    func syncNow(auth: AuthStore, sessionManager: SleepSessionManager) async {
        guard auth.isAuthenticated, !auth.isOffline, !isSyncing else { return }
        guard KeychainHelper.loadAuthSession() != nil else {
            errorMessage = "Sign in again to sync sessions."
            return
        }

        isSyncing = true
        errorMessage = nil
        conflictCount = 0
        uploadedCount = 0
        downloadedCount = 0
        defer { isSyncing = false }

        do {
            try await uploadLocal(auth: auth, sessionManager: sessionManager)
            try await applyPendingDeletions(auth: auth)
            try await downloadRemote(auth: auth, sessionManager: sessionManager)
            lastSyncAt = Date()
            store.lastSyncAt = lastSyncAt
            if conflictCount > 0 {
                errorMessage = "\(conflictCount) night\(conflictCount == 1 ? "" : "s") not synced: the server has a newer copy."
            }
        } catch {
            errorMessage = message(for: error)
        }
    }

    /// Called before the local row is removed. The next sync deletes the server
    /// copy; a 404 still counts as success.
    func recordDeletion(_ sessionID: UUID) {
        store.recordDeletion(sessionID)
    }

    func reset() {
        store.reset()
        lastSyncAt = nil
        errorMessage = nil
        conflictCount = 0
        uploadedCount = 0
        downloadedCount = 0
    }

    // MARK: - Steps

    private func uploadLocal(auth: AuthStore, sessionManager: SleepSessionManager) async throws {
        for session in sessionManager.savedSessions where session.endedAt != nil {
            guard let hash = SyncAPI.localHash(for: session) else { continue }
            let state = store.state(for: session.id)
            if state?.localHash == hash, state?.serverUpdatedAt != nil { continue }

            do {
                let server: ServerSession = try await withAuthRetry(auth: auth) { token in
                    if let base = state?.serverUpdatedAt {
                        return try await api.update(
                            session: session,
                            baseUpdatedAt: base,
                            accessToken: token
                        )
                    }
                    return try await api.upload(session: session, accessToken: token)
                }
                store.setSynced(
                    id: session.id,
                    localHash: hash,
                    serverUpdatedAt: server.updatedAt,
                    status: server.status
                )
                uploadedCount += 1
            } catch let conflict as SyncConflictError {
                // Neither side is overwritten; the next sync tries again.
                _ = conflict
                conflictCount += 1
            }
        }
    }

    private func applyPendingDeletions(auth: AuthStore) async throws {
        for id in store.pendingDeletions {
            do {
                try await withAuthRetry(auth: auth) { token in
                    try await api.delete(id: id, accessToken: token)
                }
                store.clearDeletion(id)
                store.removeState(for: id)
            } catch let error as AuthAPIError where error.status == 404 {
                store.clearDeletion(id)
                store.removeState(for: id)
            }
        }
    }

    private func downloadRemote(auth: AuthStore, sessionManager: SleepSessionManager) async throws {
        let list = try await withAuthRetry(auth: auth) {
            try await api.list(since: nil, accessToken: $0)
        }
        let localIDs = Set(sessionManager.savedSessions.map(\.id))
        var downloaded: [(session: SleepSession, summary: ServerSessionSummary)] = []

        for summary in list.sessions {
            if localIDs.contains(summary.id) { continue }
            if store.pendingDeletions.contains(summary.id) { continue }
            let full = try await withAuthRetry(auth: auth) {
                try await api.get(id: summary.id, accessToken: $0)
            }
            downloaded.append((full.asSleepSession(), summary))
        }

        guard !downloaded.isEmpty else { return }
        let inserted = sessionManager.mergeRemoteSessions(downloaded.map(\.session))
        // Seed the sync state for each newly downloaded night. Without this the next
        // sync sees a local row with no serverUpdatedAt and uploads it, which the
        // server answers with a conflict because the copy already exists there.
        if inserted == downloaded.count {
            for item in downloaded {
                guard let hash = SyncAPI.localHash(for: item.session) else { continue }
                store.setSynced(
                    id: item.session.id,
                    localHash: hash,
                    serverUpdatedAt: item.summary.updatedAt,
                    status: item.summary.status
                )
            }
        }
        downloadedCount += inserted
    }

    // MARK: - Auth

    private func withAuthRetry<T>(
        auth: AuthStore,
        _ operation: (String) async throws -> T
    ) async throws -> T {
        var token = try accessToken()
        do {
            return try await operation(token)
        } catch let error as AuthAPIError where error.status == 401 {
            await auth.refreshIfNeeded()
            guard let refreshed = KeychainHelper.loadAuthSession() else { throw error }
            token = refreshed.accessToken
            return try await operation(token)
        }
    }

    private func accessToken() throws -> String {
        guard let session = KeychainHelper.loadAuthSession() else {
            throw AuthAPIError(status: 401, code: "unauthorized", message: "Sign in again to sync sessions.")
        }
        return session.accessToken
    }

    private func message(for error: Error) -> String {
        if let conflict = error as? SyncConflictError {
            return conflict.message
        }
        if let apiError = error as? AuthAPIError {
            return apiError.message
        }
        return "Session sync failed. Try again."
    }
}
