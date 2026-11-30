import Foundation
import Observation

/// A stable native window target; playback commands remain transient.
struct PlayerWindowRef: Hashable, Codable {
    let itemID: String?
    let mediaSourceID: String?
    let playlistID: UUID?
    let serverID: String?
    let userID: String?
    let localOnly: Bool

    init(_ request: ItemRef) {
        itemID = request.item.id
        mediaSourceID = request.playbackRequest?.streamSelection.mediaSourceID
        playlistID = request.playlistID
        serverID = request.serverID
        userID = request.userID
        localOnly = request.localOnly == true
    }

    private enum CodingKeys: String, CodingKey {
        case itemID, mediaSourceID, playlistID, serverID, userID, localOnly
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case fallback
    }

    init(from decoder: Decoder) throws {
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        if let fallback = try legacy.decodeIfPresent(ItemRef.self, forKey: .fallback) {
            self.init(fallback)
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(
                itemID: values.decodeIfPresent(String.self, forKey: .itemID),
                mediaSourceID: values.decodeIfPresent(String.self, forKey: .mediaSourceID),
                playlistID: values.decodeIfPresent(UUID.self, forKey: .playlistID),
                serverID: values.decodeIfPresent(String.self, forKey: .serverID),
                userID: values.decodeIfPresent(String.self, forKey: .userID),
                localOnly: values.decode(Bool.self, forKey: .localOnly)
            )
        }
    }

    private init(itemID: String?, mediaSourceID: String?, playlistID: UUID?, serverID: String?, userID: String?, localOnly: Bool) {
        self.itemID = itemID
        self.mediaSourceID = mediaSourceID
        self.playlistID = playlistID
        self.serverID = serverID
        self.userID = userID
        self.localOnly = localOnly
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.playlistID == rhs.playlistID && (lhs.playlistID != nil || lhs.itemID == rhs.itemID)
            && lhs.serverID == rhs.serverID && lhs.userID == rhs.userID && lhs.localOnly == rhs.localOnly
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(playlistID)
        if playlistID == nil {
            hasher.combine(itemID)
        }
        hasher.combine(serverID)
        hasher.combine(userID)
        hasher.combine(localOnly)
    }
}

struct PlayerWindowRequest {
    let id = UUID()
    let ref: ItemRef
    let lease: SessionLease
}

/// Repeated restart commands replace the player inside its existing native window.
@MainActor @Observable final class PlayerWindowRequests {
    private(set) var requests: [PlayerWindowRef: PlayerWindowRequest] = [:]
    @ObservationIgnored private var active: Set<PlayerWindowRef> = []

    func request(_ ref: ItemRef, lease: SessionLease) -> PlayerWindowRef {
        let window = PlayerWindowRef(ref)
        let previous = matchingRequest(for: window, lease: lease)
        let restart = ref.resolvedPlaybackRequest.start == .fromBeginning || ref.playlistFromBeginning == true
        let explicitChange = ref.playbackRequest.map { request in
            request != PlaybackRequest(item: request.item) && request != previous?.ref.playbackRequest
        } ?? false
        if !active.contains(window) || previous == nil || restart || explicitChange {
            requests[window] = PlayerWindowRequest(ref: ref, lease: lease)
        }
        return window
    }

    func matchingRequest(for window: PlayerWindowRef, lease: SessionLease) -> PlayerWindowRequest? {
        guard let request = requests[window], request.lease == lease else { return nil }
        return request
    }

    func discardStaleRequest(for window: PlayerWindowRef, retaining lease: SessionLease?) {
        if let request = requests[window], request.lease != lease {
            requests[window] = nil
        }
    }

    func activate(_ window: PlayerWindowRef) {
        active.insert(window)
    }

    func deactivate(_ window: PlayerWindowRef) {
        active.remove(window)
        requests[window] = nil
    }
}
