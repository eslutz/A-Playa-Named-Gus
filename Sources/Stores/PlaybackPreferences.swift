import Foundation

/// User-tunable playback preferences: written by Settings (`@AppStorage`), read by
/// `PlaybackStore` when a session starts or ends.
enum PlaybackPreferences {
    static let autoPlayNextEpisodeKey = "autoPlayNextEpisode"
    static func promoKey(_ placement: PromoPlacement, scope: AccountScope) -> String {
        let identity = (try? JSONEncoder().encode([scope.serverID, scope.userID])) ?? Data()
        let kind = placement == .movieStart ? "movie" : "episode"
        return "playbackPromos.\(identity.base64EncodedString()).\(kind)"
    }

    static func allowsPromo(_ placement: PromoPlacement, scope: AccountScope, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: promoKey(placement, scope: scope))
    }

    /// Defaults on — matching the system video players' continue-watching behavior.
    static var autoPlaysNextEpisode: Bool {
        UserDefaults.standard.object(forKey: autoPlayNextEpisodeKey) as? Bool ?? true
    }
}

/// Maximum streaming bitrate the playback negotiation requests from the server.
/// "Maximum" effectively means original quality — the cap sits above any realistic
/// home-media bitrate, so compatible sources direct-play untouched.
enum PlaybackQuality: String, CaseIterable, Identifiable {
    case maximum
    case high
    case medium
    case low

    static let defaultsKey = "playbackQuality"

    var id: String {
        rawValue
    }

    var maxStreamingBitrate: Int {
        switch self {
        case .maximum:
            return 120_000_000
        case .high:
            return 20_000_000
        case .medium:
            return 8_000_000
        case .low:
            return 3_000_000
        }
    }

    var compactTitle: String {
        switch self {
        case .maximum: String(localized: "Original")
        case .high: String(localized: "High")
        case .medium: String(localized: "Medium")
        case .low: String(localized: "Low")
        }
    }

    var title: String {
        switch self {
        case .maximum:
            return String(localized: "Maximum (Original)", comment: "Streaming quality option: no practical bitrate cap")
        case .high:
            return String(localized: "High (20 Mbps)", comment: "Streaming quality option")
        case .medium:
            return String(localized: "Medium (8 Mbps)", comment: "Streaming quality option")
        case .low:
            return String(localized: "Low (3 Mbps)", comment: "Streaming quality option")
        }
    }

    static var stored: PlaybackQuality {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(PlaybackQuality.init) ?? .maximum
    }
}

struct PromoCandidate {
    let item: MediaItem
    let movie: String?

    func allowed(_ options: PromoOptions) -> Bool {
        guard ContentRatingGate.admitsStored(item) else { return false }
        if ContentRatingGate.rank(for: item.officialRating) != nil {
            return true
        }
        let policy = ContentRatingGate.storedPolicy()
        return options.unrated && policy.limit == .off && !policy.hideUnrated
    }
}

struct PromoOptions: Codable, Equatable {
    var library: String?
    var trailers = true
    var unrated = false
    var genres = true
    var movies = 2
    var episodes = 1
    var interval = 45
    var cooldown = 24

    static func load(_ key: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func select(
        _ candidates: [PromoCandidate],
        target: MediaItem,
        placement: PromoPlacement,
        history: [String: Double],
        now: Double
    ) -> [UUID] {
        if placement != .movieStart, let last = history["episode"], now - last < Double(interval * 60) {
            return []
        }
        let ceiling = ContentRatingGate.rank(for: target.officialRating)
        let targetID = target.id.flatMap(UUID.init(jellyfinItemID:))
        var seen = Set<UUID>()
        var matching = [UUID]()
        var others = [UUID]()
        for candidate in candidates.shuffled() {
            guard let id = candidate.item.id.flatMap(UUID.init(jellyfinItemID:)), id != targetID,
                  candidate.movie.flatMap(UUID.init(jellyfinItemID:)) != targetID,
                  candidate.allowed(self),
                  (ContentRatingGate.rank(for: candidate.item.officialRating) ?? 0) <= (ceiling ?? 0),
                  now - (history[id.jellyfinItemID] ?? 0) >= Double(cooldown * 3600),
                  seen.insert(id).inserted else { continue }
            if genres, !Set(target.genres).isDisjoint(with: candidate.item.genres) {
                matching.append(id)
            } else {
                others.append(id)
            }
        }
        return Array((matching + others).prefix(max(1, min(5, placement == .movieStart ? movies : episodes))))
    }
}
