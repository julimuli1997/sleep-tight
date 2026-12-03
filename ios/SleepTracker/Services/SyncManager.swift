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
    /// Conflict ids are counted once per sync, even when both upload and list
    /// detect the same server-newer session.
    private var conflictIDs = Set<UUID>()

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

        // Premium feature gate: sync requires an active premium entitlement.
        guard EntitlementService.shared.isPremium else {
            errorMessage = "Session sync is a Premium feature. Upgrade to sync your nights across devices."
            return
        }

        isSyncing = true
        errorMessage = nil
        conflictCount = 0
        conflictIDs.removeAll()
        uploadedCount = 0
        downloadedCount = 0
        defer { isSyncing = false }

        do {
            try await uploadLocal(auth: auth, sessionManager: sessionManager)
            let deletionError = await applyPendingDeletions(auth: auth)
            try await downloadRemote(auth: auth, sessionManager: sessionManager)
            lastSyncAt = Date()
            store.lastSyncAt = lastSyncAt
            let deletionMessage = deletionError.map {
                "Some nights are still queued for deletion. \(message(for: $0))"
            }
            errorMessage = combine(deletionMessage)
        } catch {
            errorMessage = combine(message(for: error))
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
                recordConflict(session.id)
            }
        }
    }

    /// Best effort per id: one failed deletion keeps its tombstone and must not
    /// block the others or the download that follows. Returns the first error.
    private func applyPendingDeletions(auth: AuthStore) async -> Error? {
        var firstError: Error?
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
            } catch {
                if firstError == nil { firstError = error }
                continue
            }
        }
        return firstError
    }

    private func downloadRemote(auth: AuthStore, sessionManager: SleepSessionManager) async throws {
        let localIDs = Set(sessionManager.savedSessions.map(\.id))
        var downloaded: [(session: SleepSession, summary: ServerSessionSummary)] = []
        var downloadedIDs = Set<UUID>()
        var seen = Set<UUID>()
        var offset = 0
        let limit = 100
        var page = 0

        // Server pagination is offset-based. The cap only guards against a
        // misbehaving server; 50 pages is far above the expected library size.
        while page < 50 {
            let list = try await withAuthRetry(auth: auth) {
                try await api.list(since: nil, offset: offset, limit: limit, accessToken: $0)
            }
            page += 1
            if list.sessions.isEmpty { break }

            for summary in list.sessions {
                guard seen.insert(summary.id).inserted else { continue }
                if localIDs.contains(summary.id) {
                    // A local row whose stored server timestamp is older than the
                    // server's summary was changed by another device. Record a
                    // conflict and never overwrite the local copy.
                    if let state = store.state(for: summary.id),
                       summary.updatedAt > state.serverUpdatedAt {
                        recordConflict(summary.id)
                    }
                    continue
                }
                if store.pendingDeletions.contains(summary.id) { continue }
                let full = try await withAuthRetry(auth: auth) {
                    try await api.get(id: summary.id, accessToken: $0)
                }
                downloaded.append((full.asSleepSession(), summary))
                downloadedIDs.insert(summary.id)
            }

            offset += list.sessions.count
            if offset >= list.total { break }
        }

        guard !downloaded.isEmpty else { return }
        let inserted = sessionManager.mergeRemoteSessions(downloaded.map(\.session))
        // Seed the sync state for each newly downloaded night. Without this the next
        // sync sees a local row with no serverUpdatedAt and uploads it, which the
        // server answers with a conflict because the copy already exists there.
        if inserted == downloaded.count {
            for item in downloaded where downloadedIDs.contains(item.session.id) {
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

    private func recordConflict(_ id: UUID) {
        guard conflictIDs.insert(id).inserted else { return }
        conflictCount += 1
    }

    /// Conflict text is never dropped by a later deletion/network error.
    private func combine(_ base: String?) -> String? {
        let conflict = conflictCount == 0
            ? nil
            : "\(conflictCount) night\(conflictCount == 1 ? "" : "s") not synced: the server has a newer copy."
        switch (conflict, base) {
        case let (conflict?, base?):
            return base.isEmpty ? conflict : "\(conflict) \(base)"
        case let (conflict?, nil):
            return conflict
        case let (nil, base?):
            return base
        case (nil, nil):
            return nil
        }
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
