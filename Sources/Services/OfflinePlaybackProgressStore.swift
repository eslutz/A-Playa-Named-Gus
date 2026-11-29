import Foundation
import Observation
import os
import OSLog

/// Keeps local checkpoints per account/item/source. Only the latest played
/// source uploads item-level progress because Jellyfin has one resume position per item. A successful upload clears
/// only that version's pending flag, so playback during an upload cannot lose progress.
@MainActor
@Observable
final class OfflinePlaybackProgressStore {
    static let shared = OfflinePlaybackProgressStore()

    struct Checkpoint: Codable, Equatable, Sendable {
        let serverID: String
        let userID: String
        let itemID: String
        let positionTicks: Int
        var mediaSourceID: String? = nil
        var version: UUID
        var needsSync: Bool
        var reference: MediaReference? = nil
        var replacement: MediaItem? = nil
        var blockedReason: String? = nil
        var recordedAt: Date? = nil
    }

    struct ReadingStatusChange: Codable, Equatable, Sendable {
        let id: UUID
        let itemID: String
        let scope: AccountScope
        let watched: Bool
        let previousWatched: Bool
        var resetAccepted = false
        var statusSubmitted: Bool?
        var statusAccepted = false
    }

    private struct Snapshot: Codable, Sendable {
        var checkpoints: [String: Checkpoint]
        var readingStatusChanges: [String: ReadingStatusChange]
    }

    /// One serial writer orders regular checkpoints, acknowledgments and purges.
    private final class SnapshotWriter: Sendable {
        static let shared = SnapshotWriter()
        private let queue = DispatchQueue(label: "dev.ericslutz.gus.playback-progress")
        private struct State: Sendable {
            var snapshots: [URL: Snapshot] = [:]
            var scheduled: Set<URL> = []
        }

        private let pending = OSAllocatedUnfairLock(initialState: State())
        private let logger = Logger(category: .playback)

        func enqueue(_ snapshot: Snapshot, at url: URL) {
            let wasEmpty = pending.withLock {
                $0.snapshots[url] = snapshot
                return $0.scheduled.insert(url).inserted
            }
            if wasEmpty {
                queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [self] in
                    flushPending(to: url)
                }
            }
        }

        func barrier(to url: URL) throws {
            try queue.sync { try writePending(to: url) }
        }

        func flush(to url: URL) {
            queue.async { [self] in flushPending(to: url) }
        }

        private func flushPending(to url: URL) {
            do {
                try writePending(to: url)
            } catch {
                logger.error("Could not save offline playback progress: \(error.localizedDescription, privacy: .private)")
            }
        }

        private func writePending(to url: URL) throws {
            let snapshot = pending.withLock {
                $0.scheduled.remove(url)
                return $0.snapshots.removeValue(forKey: url)
            }
            guard let snapshot else { return }
            do {
                try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            } catch {
                pending.withLock {
                    if $0.snapshots[url] == nil {
                        $0.snapshots[url] = snapshot
                    }
                }
                throw error
            }
        }
    }

    private(set) var revision = 0
    private var checkpoints: [String: Checkpoint] = [:]
    private var readingStatusChanges: [String: ReadingStatusChange] = [:]
    private var itemWriterTokens: [String: UUID] = [:]
    private var syncingScopes: Set<AccountScope> = []
    private var activeUploads: Set<String> = []
    private var statusUpdates: Set<String> = []
    private var uploadWaiters: [String: CheckedContinuation<Void, Never>] = [:]
    private var writerTokens: [AccountScope: UUID] = [:]
    // Ephemeral receipts distinguish actual player checkpoints from sync/reference edits.
    // They share the writer-token purge lifetime and never enter the persisted format.
    private var playbackGenerations: [String: UUID] = [:]
    private let fileURL: URL
    private let logger = Logger(category: .playback)

    init(directory: URL = AppStorageLocation.appDirectory()) {
        fileURL = directory.appendingPathComponent("offline-playback-progress.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = self.fileURL
        try? SnapshotWriter.shared.barrier(to: fileURL)
        if let data = try? Data(contentsOf: fileURL) {
            if let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
                checkpoints = saved.checkpoints
                readingStatusChanges = saved.readingStatusChanges
            } else if let saved = try? JSONDecoder().decode([String: Checkpoint].self, from: data) {
                checkpoints = saved
            }
        }
    }

    func positionTicks(forItemID itemID: String, scope: AccountScope, mediaSourceID: String? = nil) -> Int? {
        checkpoints[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)]?.positionTicks
    }

    func recordedAt(forItemID itemID: String, scope: AccountScope, mediaSourceID: String?) -> Date? {
        checkpoints[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)]?.recordedAt
    }

    func playbackGeneration(forItemID itemID: String, scope: AccountScope, mediaSourceID: String?) -> UUID? {
        playbackGenerations[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)]
    }

    /// A player captures this token when it opens. Purging an account rotates it so
    /// teardown from a dismissed old player cannot recreate that account's progress.
    func writerToken(for scope: AccountScope) -> UUID {
        if let token = writerTokens[scope] {
            return token
        }
        let token = UUID()
        writerTokens[scope] = token
        return token
    }

    func itemWriterToken(for itemID: String, scope: AccountScope) -> UUID {
        let itemKey = key(itemID: itemID, scope: scope)
        if let token = itemWriterTokens[itemKey] {
            return token
        }
        let token = UUID()
        itemWriterTokens[itemKey] = token
        return token
    }

    func acceptsWriter(itemID: String, scope: AccountScope, accountToken: UUID?, itemToken: UUID?) -> Bool {
        if let accountToken, accountToken != writerToken(for: scope) {
            return false
        }
        if let itemToken, itemToken != itemWriterToken(for: itemID, scope: scope) {
            return false
        }
        return acceptsCheckpoint(itemID: itemID, scope: scope)
    }

    func checkpoint(itemID: String, positionTicks: Int, scope: AccountScope, writerToken token: UUID? = nil, itemToken: UUID? = nil, item: MediaItem? = nil, mediaSourceID: String? = nil) {
        guard acceptsWriter(itemID: itemID, scope: scope, accountToken: token, itemToken: itemToken) else { return }
        // Never replay an older cut's checkpoint after a newer cut has played.
        // Historical source positions stay local and remain available for that source.
        for (id, saved) in checkpoints where saved.serverID == scope.serverID && saved.userID == scope.userID && saved.itemID == itemID {
            checkpoints[id]?.needsSync = false
        }
        checkpoints[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)] = Checkpoint(
            serverID: scope.serverID, userID: scope.userID, itemID: itemID,
            positionTicks: max(0, positionTicks), mediaSourceID: mediaSourceID, version: UUID(), needsSync: true,
            reference: item.map { MediaReference(item: $0, scope: scope) }, recordedAt: Date()
        )
        playbackGenerations[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)] = UUID()
        persist()
        revision += 1
    }

    func acceptsCheckpoint(itemID: String, scope: AccountScope) -> Bool {
        let itemKey = key(itemID: itemID, scope: scope)
        return !statusUpdates.contains(itemKey) && readingStatusChanges[itemKey] == nil
    }

    func hasResetCheckpoint(itemID: String, scope: AccountScope, mediaSourceID: String? = nil) -> Bool {
        let checkpoint = checkpoints[key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)]
        return checkpoint?.positionTicks == 0 && checkpoint?.recordedAt == nil
    }

    /// Prevent a queued upload from following a status write. If a request has
    /// already started, let it finish before sending the new position.
    func beginStatusUpdate(itemID: String, scope: AccountScope) async -> Bool {
        let itemKey = key(itemID: itemID, scope: scope)
        guard statusUpdates.insert(itemKey).inserted else { return false }
        if activeUploads.contains(itemKey) {
            await withCheckedContinuation { uploadWaiters[itemKey] = $0 }
        }
        return true
    }

    func endStatusUpdate(itemID: String, scope: AccountScope) {
        statusUpdates.remove(key(itemID: itemID, scope: scope))
    }

    func pendingReadingStatus(itemID: String, scope: AccountScope) -> ReadingStatusChange? {
        _ = revision
        return readingStatusChanges[key(itemID: itemID, scope: scope)]
    }

    func prepareReadingStatus(itemID: String, scope: AccountScope, watched: Bool, previousWatched: Bool) throws -> ReadingStatusChange {
        let itemKey = key(itemID: itemID, scope: scope)
        guard readingStatusChanges[itemKey] == nil else { throw GusError.cancelled }
        let change = ReadingStatusChange(id: UUID(), itemID: itemID, scope: scope, watched: watched, previousWatched: previousWatched)
        readingStatusChanges[itemKey] = change
        itemWriterTokens[itemKey] = UUID()
        do {
            try persistStatus()
            return change
        } catch {
            readingStatusChanges.removeValue(forKey: itemKey)
            persist()
            throw error
        }
    }

    func acknowledgeReadingReset(_ change: ReadingStatusChange) throws {
        let itemKey = key(itemID: change.itemID, scope: change.scope)
        guard readingStatusChanges[itemKey]?.id == change.id else { throw GusError.cancelled }
        readingStatusChanges[itemKey]?.resetAccepted = true
        resetCheckpoint(itemID: change.itemID, scope: change.scope)
        try SnapshotWriter.shared.barrier(to: fileURL)
    }

    func submitReadingStatus(_ change: ReadingStatusChange) throws {
        let itemKey = key(itemID: change.itemID, scope: change.scope)
        guard readingStatusChanges[itemKey]?.id == change.id else { throw GusError.cancelled }
        readingStatusChanges[itemKey]?.statusSubmitted = true
        try persistStatus()
    }

    func acknowledgeReadingStatus(_ change: ReadingStatusChange) throws {
        let itemKey = key(itemID: change.itemID, scope: change.scope)
        guard readingStatusChanges[itemKey]?.id == change.id else { throw GusError.cancelled }
        readingStatusChanges[itemKey]?.statusAccepted = true
        try persistStatus()
    }

    func finishReadingStatus(_ change: ReadingStatusChange, useServerPosition: Bool = false) throws {
        let itemKey = key(itemID: change.itemID, scope: change.scope)
        guard let pending = readingStatusChanges[itemKey], pending.id == change.id else { return }
        let previousCheckpoints = checkpoints
        if useServerPosition {
            checkpoints = checkpoints.filter { _, entry in
                entry.serverID != change.scope.serverID || entry.userID != change.scope.userID || entry.itemID != change.itemID
            }
        }
        readingStatusChanges.removeValue(forKey: itemKey)
        do {
            try persistStatus()
        } catch {
            readingStatusChanges[itemKey] = pending
            checkpoints = previousCheckpoints
            persist()
            throw error
        }
    }

    private func persistStatus() throws {
        persist()
        revision += 1
        try SnapshotWriter.shared.barrier(to: fileURL)
    }

    func pendingCheckpoints(scope: AccountScope) -> [Checkpoint] {
        checkpoints.values.filter {
            $0.serverID == scope.serverID && $0.userID == scope.userID && $0.needsSync
        }.sorted { $0.itemID < $1.itemID }
    }

    /// Recheck the active account before and after every upload. Failures remain pending
    /// and never sign out the account or disturb local playback.
    func sync(session: SessionStore, isCurrentScope: @escaping () -> Bool) async {
        let scope = AccountScope(serverID: session.server.id, userID: session.user.id)
        await sync(scope: scope, isCurrentScope: isCurrentScope) { entry in
            let reference = entry.reference ?? MediaReference(item: MediaItem(id: entry.itemID), scope: scope)
            let result = try await session.references.resolve(reference, forceRefresh: true)
            try Task.checkCancellation()
            guard isCurrentScope(), session.references.isActive,
                  self.checkpoints[self.key(itemID: entry.itemID, scope: scope, mediaSourceID: entry.mediaSourceID)]?.version == entry.version else { throw GusError.cancelled }
            guard case let .resolved(current) = result, let currentID = current.id else { throw GusError.notFound }
            guard currentID == entry.itemID else {
                self.offerTransfer(from: entry.itemID, to: current, scope: scope, mediaSourceID: entry.mediaSourceID)
                throw GusError.notFound
            }
            try await session.mediaProvider.updatePlaybackPosition(itemID: currentID, positionTicks: entry.positionTicks)
        }
    }

    /// Injectable upload operation keeps replacement races and account changes testable.
    func sync(
        scope: AccountScope,
        isCurrentScope: () -> Bool,
        upload: (Checkpoint) async throws -> Void
    ) async {
        guard isCurrentScope(), !syncingScopes.contains(scope) else { return }
        syncingScopes.insert(scope)
        defer { syncingScopes.remove(scope) }
        for snapshot in pendingCheckpoints(scope: scope) {
            guard !Task.isCancelled, isCurrentScope() else { return }
            let checkpointKey = key(itemID: snapshot.itemID, scope: scope, mediaSourceID: snapshot.mediaSourceID)
            // A checkpoint may have changed while another item was being uploaded.
            guard let entry = checkpoints[checkpointKey], entry.needsSync, entry.blockedReason == nil else { continue }
            let itemKey = key(itemID: entry.itemID, scope: scope)
            guard !statusUpdates.contains(itemKey), readingStatusChanges[itemKey] == nil else { continue }
            activeUploads.insert(itemKey)
            defer {
                activeUploads.remove(itemKey)
                uploadWaiters.removeValue(forKey: itemKey)?.resume()
            }
            do {
                try await upload(entry)
                guard !Task.isCancelled, isCurrentScope() else { return }
                guard checkpoints[checkpointKey]?.version == entry.version else { continue }
                checkpoints[checkpointKey]?.needsSync = false
                persist()
                revision += 1
            } catch {
                if GusError(from: error) == .notFound {
                    guard checkpoints[checkpointKey]?.version == entry.version else { continue }
                    checkpoints[checkpointKey]?.blockedReason = "unavailable"
                    persist()
                    revision += 1
                    continue
                }
                logger.debug("Saved offline progress remains pending")
                // An offline server would otherwise cost one timeout per item.
                return
            }
        }
    }

    func offerTransfer(from itemID: String?, to replacement: MediaItem, scope: AccountScope, mediaSourceID: String? = nil) {
        guard let itemID, replacement.id != itemID else { return }
        let sourceKey = key(itemID: itemID, scope: scope, mediaSourceID: mediaSourceID)
        guard var checkpoint = checkpoints[sourceKey], checkpoint.needsSync else { return }
        if checkpoint.replacement?.id == replacement.id {
            return
        }
        checkpoint.version = UUID()
        checkpoint.replacement = replacement
        checkpoint.blockedReason = "confirmation"
        checkpoints[sourceKey] = checkpoint
        persist()
        revision += 1
    }

    func unavailableCheckpoints(scope: AccountScope) -> [Checkpoint] {
        pendingCheckpoints(scope: scope).filter { $0.blockedReason == "unavailable" && $0.replacement == nil }
    }

    func selectReplacement(_ snapshot: Checkpoint, candidate: MediaItem, session: SessionStore) async -> Bool {
        let scope = session.references.scope
        guard snapshot.serverID == scope.serverID, snapshot.userID == scope.userID else { return false }
        do {
            let current = try await session.references.selectedReplacement(candidate)
            guard checkpoints[key(itemID: snapshot.itemID, scope: scope, mediaSourceID: snapshot.mediaSourceID)]?.version == snapshot.version else { return false }
            offerTransfer(from: snapshot.itemID, to: current, scope: scope, mediaSourceID: snapshot.mediaSourceID)
            return true
        } catch { return false }
    }

    func retry(_ snapshot: Checkpoint, scope: AccountScope) {
        guard snapshot.serverID == scope.serverID, snapshot.userID == scope.userID else { return }
        let sourceKey = key(itemID: snapshot.itemID, scope: scope, mediaSourceID: snapshot.mediaSourceID)
        guard checkpoints[sourceKey]?.version == snapshot.version else { return }
        checkpoints[sourceKey]?.blockedReason = nil
        persist()
        revision += 1
    }

    func transfers(scope: AccountScope) -> [Checkpoint] {
        checkpoints.values.filter { $0.serverID == scope.serverID && $0.userID == scope.userID && $0.replacement != nil && $0.needsSync }
            .sorted { $0.itemID < $1.itemID }
    }

    /// Retain original local positions and file-specific book locators. Only a
    /// confirmed transfer creates a checkpoint for the current remote identity.
    func confirmTransfer(_ snapshot: Checkpoint, session: SessionStore) async throws {
        let scope = session.references.scope
        guard snapshot.serverID == scope.serverID, snapshot.userID == scope.userID,
              let replacement = snapshot.replacement else { throw GusError.notFound }
        let current = try await session.references.currentItem(replacement)
        try Task.checkCancellation()
        let sourceKey = key(itemID: snapshot.itemID, scope: scope, mediaSourceID: snapshot.mediaSourceID)
        guard var source = checkpoints[sourceKey], source.version == snapshot.version,
              let currentID = current.id, currentID == replacement.id else { throw GusError.notFound }
        let destinationKey = key(itemID: currentID, scope: scope)
        // Never replace newer locally recorded destination progress.
        guard !checkpoints.values.contains(where: { $0.serverID == scope.serverID && $0.userID == scope.userID && $0.itemID == currentID }) else { throw GusError.server(String(localized: "This item already has local progress.", comment: "Progress transfer conflict")) }
        var ticks = source.positionTicks
        if let runtime = current.runTimeTicks, runtime > 0 {
            ticks = min(ticks, max(0, runtime - 1))
        }
        checkpoints[destinationKey] = Checkpoint(
            serverID: scope.serverID,
            userID: scope.userID,
            itemID: currentID,
            positionTicks: ticks,
            version: UUID(),
            needsSync: true,
            reference: MediaReference(item: current, scope: scope)
        )
        source.needsSync = false
        source.replacement = nil
        source.blockedReason = "keptLocal"
        checkpoints[sourceKey] = source
        persist()
        revision += 1
    }

    func keepTransferLocal(_ snapshot: Checkpoint, scope: AccountScope) {
        guard snapshot.serverID == scope.serverID, snapshot.userID == scope.userID else { return }
        let sourceKey = key(itemID: snapshot.itemID, scope: scope, mediaSourceID: snapshot.mediaSourceID)
        guard var source = checkpoints[sourceKey], source.version == snapshot.version else { return }
        source.needsSync = false
        source.replacement = nil
        source.blockedReason = "keptLocal"
        checkpoints[sourceKey] = source
        persist()
        revision += 1
    }

    func retryUnavailable(scope: AccountScope) {
        for (key, entry) in checkpoints where entry.serverID == scope.serverID && entry.userID == scope.userID && entry.blockedReason == "unavailable" && entry.replacement == nil {
            checkpoints[key]?.blockedReason = nil
        }
    }

    /// Keep an acknowledged zero position so an older downloaded metadata snapshot
    /// cannot become the fallback resume position after a watched-status action.
    func resetCheckpoint(itemID: String, scope: AccountScope) {
        itemWriterTokens[key(itemID: itemID, scope: scope)] = UUID()
        for (id, existing) in checkpoints where existing.serverID == scope.serverID && existing.userID == scope.userID && existing.itemID == itemID {
            checkpoints[id] = Checkpoint(
                serverID: scope.serverID,
                userID: scope.userID,
                itemID: itemID,
                positionTicks: 0,
                mediaSourceID: existing.mediaSourceID,
                version: UUID(),
                needsSync: false,
                reference: existing.reference
            )
        }
        let checkpointKey = key(itemID: itemID, scope: scope)
        let reference = checkpoints[checkpointKey]?.reference
        checkpoints[checkpointKey] = Checkpoint(
            serverID: scope.serverID, userID: scope.userID, itemID: itemID,
            positionTicks: 0, version: UUID(), needsSync: false, reference: reference
        )
        persist()
        revision += 1
    }

    func deleteCheckpoints(scope: AccountScope) {
        writerTokens[scope] = UUID()
        readingStatusChanges = readingStatusChanges.filter { $0.value.scope != scope }
        for (id, entry) in checkpoints where entry.serverID == scope.serverID && entry.userID == scope.userID {
            playbackGenerations.removeValue(forKey: id)
        }
        checkpoints = checkpoints.filter { _, value in
            value.serverID != scope.serverID || value.userID != scope.userID
        }
        persist()
        flush()
        revision += 1
    }

    /// Length-prefixed raw identities prevent aliases from filesystem sanitization.
    private func key(itemID: String, scope: AccountScope, mediaSourceID: String? = nil) -> String {
        var components = [scope.serverID, scope.userID, itemID]
        if let mediaSourceID {
            components.append(mediaSourceID)
        }
        return components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    func flush() {
        SnapshotWriter.shared.flush(to: fileURL)
    }

    private func persist() {
        SnapshotWriter.shared.enqueue(
            Snapshot(checkpoints: checkpoints, readingStatusChanges: readingStatusChanges),
            at: fileURL
        )
    }
}
