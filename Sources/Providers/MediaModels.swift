import Foundation

enum MediaItemType: String, Codable, Hashable, Sendable {
    case genre
    case movie
    case episode
    case series
    case season
    case boxSet
    case collectionFolder
    case folder
    case trailer
    case video
    case audio
    case musicArtist
    case musicAlbum
    case playlist
    case book
    case audioBook
    case photo
    case photoAlbum
    case liveChannel
    case liveProgram
    case recording
    case unknown
}

enum MediaCollectionType: String, Codable, Hashable, Sendable {
    case boxsets
    case movies
    case tvshows
    case music
    case books
    case photos
    case livetv
    case homevideos
    case unknown
}

enum MediaImageKind: String, Codable, Hashable, Sendable {
    case primary = "Primary"
    case backdrop = "Backdrop"
}

enum MediaStreamKind: String, Codable, Hashable, Sendable {
    case audio
    case subtitle
    case video
    case unknown
}

enum MediaVideoType: String, Codable, Hashable, Sendable {
    case videoFile
    case unknown
}

enum Media3DFormat: String, Codable, Hashable, Sendable {
    case halfSideBySide
    case fullSideBySide
    case halfTopAndBottom
    case fullTopAndBottom
    case mvc
}

enum MediaItemSort: String, Codable, Hashable, Sendable {
    case name
    case recentlyAdded
    case releaseDate
    case rating
    case random
    /// Disc then track order — for songs inside an album.
    case trackOrder
}

enum MediaItemStatusFilter: String, Codable, Hashable, Sendable {
    case all
    case unplayed
    case played
    case resumable
}

enum MediaPlaybackMethod: String, Codable, Hashable, Sendable {
    case directPlay
    case directStream
    case transcode
}

struct MediaUserData: Codable, Hashable, Sendable {
    var playbackPositionTicks: Int?
    var playedPercentage: Double?
    /// Whether the user has fully watched/played this item on the server.
    var isWatched: Bool?
    /// Whether the user has marked this item as a favourite on the server.
    var isFavorite: Bool?
    /// Genuine server playback activity; absent for older or unplayed records.
    var lastPlayedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case playbackPositionTicks
        case playedPercentage
        case isWatched
        case isFavorite
        case lastPlayedAt
    }

    init(playbackPositionTicks: Int? = nil, playedPercentage: Double? = nil, isWatched: Bool? = nil, isFavorite: Bool? = nil, lastPlayedAt: Date? = nil) {
        self.playbackPositionTicks = playbackPositionTicks
        self.playedPercentage = playedPercentage
        self.isWatched = isWatched
        self.isFavorite = isFavorite
        self.lastPlayedAt = lastPlayedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        playbackPositionTicks = try container.decodeIfPresent(Int.self, forKey: .playbackPositionTicks)
        playedPercentage = try container.decodeIfPresent(Double.self, forKey: .playedPercentage)
        isWatched = try container.decodeIfPresent(Bool.self, forKey: .isWatched)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite)
        lastPlayedAt = try container.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
    }
}

struct RelatedSearch: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case genre, studio, person

        var title: String {
            switch self {
            case .genre: String(localized: "Genre")
            case .studio: String(localized: "Studio")
            case .person: String(localized: "Person")
            }
        }

        var systemImage: String {
            switch self {
            case .genre: "tag"
            case .studio: "building.2"
            case .person: "person"
            }
        }
    }

    let kind: Kind
    let id: String?
    let name: String

    init(kind: Kind, id: String? = nil, name: String) {
        self.kind = kind
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = trimmed?.isEmpty == false ? trimmed : nil
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var identityKey: String {
        kind.rawValue + (id.map { ":id:" + $0 } ?? ":name:" + Self.normalizedName(name))
    }

    static func normalizedName(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}

typealias MediaStudio = MediaNamedItem

struct MediaNamedItem: Codable, Hashable, Identifiable, Sendable {
    var id: String?
    var name: String?

    init(id: String? = nil, name: String? = nil) {
        self.id = id
        self.name = name
    }
}

struct MediaPerson: Codable, Hashable, Identifiable, Sendable {
    var id: String?
    var name: String?
    var primaryImageTag: String?
    var role: String?
    var creditType: String?

    init(id: String? = nil, name: String? = nil, primaryImageTag: String? = nil, role: String? = nil, creditType: String? = nil) {
        self.id = id
        self.name = name
        self.primaryImageTag = primaryImageTag
        self.role = role
        self.creditType = creditType
    }
}

struct MediaStreamInfo: Codable, Hashable, Sendable {
    var bitDepth: Int?
    var channels: Int?
    var codecTag: String?
    var codec: String?
    var displayTitle: String?
    var index: Int?
    var isDefault: Bool?
    var language: String?
    var profile: String?
    var title: String?
    var type: MediaStreamKind?
    var width: Int?
    var height: Int?
    var videoRange: String?
    var isForced: Bool?
    var usesHLSSubtitles: Bool?
    var isHearingImpaired: Bool?
    var isExternal: Bool?

    init(
        codec: String? = nil,
        codecTag: String? = nil,
        displayTitle: String? = nil,
        index: Int? = nil,
        isDefault: Bool? = nil,
        language: String? = nil,
        profile: String? = nil,
        title: String? = nil,
        type: MediaStreamKind? = nil,
        bitDepth: Int? = nil,
        channels: Int? = nil,
        width: Int? = nil,
        height: Int? = nil,
        videoRange: String? = nil,
        isForced: Bool? = nil,
        isHearingImpaired: Bool? = nil,
        isExternal: Bool? = nil,
        usesHLSSubtitles: Bool? = nil
    ) {
        self.codecTag = codecTag
        self.codec = codec
        self.displayTitle = displayTitle
        self.index = index
        self.isDefault = isDefault
        self.language = language
        self.profile = profile
        self.title = title
        self.type = type
        self.bitDepth = bitDepth
        self.channels = channels
        self.width = width
        self.height = height
        self.videoRange = videoRange
        self.isForced = isForced
        self.isHearingImpaired = isHearingImpaired
        self.usesHLSSubtitles = usesHLSSubtitles
        self.isExternal = isExternal
    }
}

struct MediaSource: Codable, Hashable, Identifiable, Sendable {
    var container: String?
    var id: String?
    var mediaStreams: [MediaStreamInfo]
    var supportsDirectPlay: Bool?
    var transcodingURL: String?
    var video3DFormat: Media3DFormat?
    var videoType: MediaVideoType?
    var name: String?
    var liveStreamID: String?
    var defaultAudioStreamIndex: Int?
    var defaultSubtitleStreamIndex: Int?
    var runTimeTicks: Int?
    var sizeBytes: Int64?

    init(
        container: String? = nil,
        id: String? = nil,
        mediaStreams: [MediaStreamInfo] = [],
        supportsDirectPlay: Bool? = nil,
        transcodingURL: String? = nil,
        video3DFormat: Media3DFormat? = nil,
        videoType: MediaVideoType? = nil,
        name: String? = nil,
        liveStreamID: String? = nil,
        defaultAudioStreamIndex: Int? = nil,
        defaultSubtitleStreamIndex: Int? = nil,
        runTimeTicks: Int? = nil,
        sizeBytes: Int64? = nil
    ) {
        self.container = container
        self.id = id
        self.mediaStreams = mediaStreams
        self.supportsDirectPlay = supportsDirectPlay
        self.transcodingURL = transcodingURL
        self.video3DFormat = video3DFormat
        self.videoType = videoType
        self.name = name
        self.liveStreamID = liveStreamID
        self.defaultAudioStreamIndex = defaultAudioStreamIndex
        self.defaultSubtitleStreamIndex = defaultSubtitleStreamIndex
        self.runTimeTicks = runTimeTicks
        self.sizeBytes = sizeBytes
    }
}

struct MediaChapterInfo: Codable, Hashable, Sendable {
    var name: String?
    var startPositionTicks: Int?
    var imageTag: String?

    init(name: String? = nil, startPositionTicks: Int? = nil, imageTag: String? = nil) {
        self.name = name
        self.startPositionTicks = startPositionTicks
        self.imageTag = imageTag
    }
}

struct MediaItem: Codable, Hashable, Identifiable, Sendable {
    var providerKind: MediaProviderKind
    var album: String?
    var albumArtist: String?
    var albumID: String?
    var albumPrimaryImageTag: String?
    var artists: [String]
    var artistCredits: [MediaNamedItem]?
    var backdropImageTags: [String]
    var canDownload: Bool?
    var chapters: [MediaChapterInfo]
    var collectionType: MediaCollectionType?
    var communityRating: Double?
    var container: String?
    var criticRating: Double?
    /// Live TV: the program currently airing on this channel.
    var channelNumber: String?
    var currentProgramName: String?
    var genres: [String]
    var genreItems: [MediaNamedItem]
    var id: String?
    var imageTags: [String: String]
    var indexNumber: Int?
    var mediaSources: [MediaSource]
    var name: String?
    var officialRating: String?
    var overview: String?
    /// Basename for sharing managed offline books whose on-disk name is an item ID.
    var originalBookFilename: String?
    var parentBackdropImageTags: [String]
    var parentBackdropItemID: String?
    var parentID: String?
    var externalIDs: [String: String] = [:]
    var parentIndexNumber: Int?
    var people: [MediaPerson]
    var primaryImageAspectRatio: Double?
    var premiereDate: Date?
    var productionYear: Int?
    var runTimeTicks: Int?
    var seriesID: String?
    var seriesName: String?
    var seriesPrimaryImageTag: String?
    var studios: [MediaStudio]
    var taglines: [String]
    var tags: [String]
    var type: MediaItemType?
    var userData: MediaUserData?
    var video3DFormat: Media3DFormat?

    private enum CodingKeys: String, CodingKey {
        case providerKind
        case album
        case albumArtist
        case albumID
        case albumPrimaryImageTag
        case artists
        case artistCredits
        case backdropImageTags
        case canDownload
        case chapters
        case collectionType
        case communityRating
        case container
        case criticRating
        case channelNumber
        case currentProgramName
        case genres
        case genreItems
        case id
        case imageTags
        case indexNumber
        case mediaSources
        case name
        case officialRating
        case overview
        case originalBookFilename
        case parentBackdropImageTags
        case parentBackdropItemID
        case externalIDs
        case parentID
        case parentIndexNumber
        case people
        case primaryImageAspectRatio
        case premiereDate
        case productionYear
        case runTimeTicks
        case seriesID
        case seriesName
        case seriesPrimaryImageTag
        case studios
        case taglines
        case tags
        case type
        case userData
        case video3DFormat
    }

    init(
        providerKind: MediaProviderKind = .jellyfin,
        album: String? = nil,
        albumArtist: String? = nil,
        albumID: String? = nil,
        albumPrimaryImageTag: String? = nil,
        artists: [String] = [],
        backdropImageTags: [String] = [],
        canDownload: Bool? = nil,
        chapters: [MediaChapterInfo] = [],
        collectionType: MediaCollectionType? = nil,
        communityRating: Double? = nil,
        container: String? = nil,
        criticRating: Double? = nil,
        channelNumber: String? = nil,
        currentProgramName: String? = nil,
        genres: [String] = [],
        genreItems: [MediaNamedItem] = [],
        id: String? = nil,
        imageTags: [String: String] = [:],
        indexNumber: Int? = nil,
        mediaSources: [MediaSource] = [],
        name: String? = nil,
        officialRating: String? = nil,
        overview: String? = nil,
        parentBackdropImageTags: [String] = [],
        parentBackdropItemID: String? = nil,
        parentID: String? = nil,
        parentIndexNumber: Int? = nil,
        people: [MediaPerson] = [],
        primaryImageAspectRatio: Double? = nil,
        premiereDate: Date? = nil,
        productionYear: Int? = nil,
        runTimeTicks: Int? = nil,
        seriesID: String? = nil,
        seriesName: String? = nil,
        seriesPrimaryImageTag: String? = nil,
        studios: [MediaStudio] = [],
        taglines: [String] = [],
        tags: [String] = [],
        type: MediaItemType? = nil,
        userData: MediaUserData? = nil,
        video3DFormat: Media3DFormat? = nil
    ) {
        self.providerKind = providerKind
        self.album = album
        self.albumArtist = albumArtist
        self.albumID = albumID
        self.albumPrimaryImageTag = albumPrimaryImageTag
        self.artists = artists
        self.backdropImageTags = backdropImageTags
        self.canDownload = canDownload
        self.chapters = chapters
        self.collectionType = collectionType
        self.communityRating = communityRating
        self.container = container
        self.criticRating = criticRating
        self.channelNumber = channelNumber
        self.currentProgramName = currentProgramName
        self.genres = genres
        self.genreItems = genreItems
        self.id = id
        self.imageTags = imageTags
        self.indexNumber = indexNumber
        self.mediaSources = mediaSources
        self.name = name
        self.officialRating = officialRating
        self.overview = overview
        self.parentBackdropImageTags = parentBackdropImageTags
        self.parentBackdropItemID = parentBackdropItemID
        self.parentID = parentID
        self.parentIndexNumber = parentIndexNumber
        self.people = people
        self.primaryImageAspectRatio = primaryImageAspectRatio
        self.premiereDate = premiereDate
        self.productionYear = productionYear
        self.runTimeTicks = runTimeTicks
        self.seriesID = seriesID
        self.seriesName = seriesName
        self.seriesPrimaryImageTag = seriesPrimaryImageTag
        self.studios = studios
        self.taglines = taglines
        self.tags = tags
        self.type = type
        self.userData = userData
        self.video3DFormat = video3DFormat
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)

        providerKind = try values.decode(MediaProviderKind.self, forKey: .providerKind)
        album = try values.decodeIfPresent(String.self, forKey: .album)
        albumArtist = try values.decodeIfPresent(String.self, forKey: .albumArtist)
        albumID = try values.decodeIfPresent(String.self, forKey: .albumID)
        albumPrimaryImageTag = try values.decodeIfPresent(String.self, forKey: .albumPrimaryImageTag)
        artists = try values.decodeIfPresent([String].self, forKey: .artists) ?? []
        artistCredits = try values.decodeIfPresent([MediaNamedItem].self, forKey: .artistCredits)
        backdropImageTags = try values.decodeIfPresent([String].self, forKey: .backdropImageTags) ?? []
        canDownload = try values.decodeIfPresent(Bool.self, forKey: .canDownload)
        chapters = try values.decodeIfPresent([MediaChapterInfo].self, forKey: .chapters) ?? []
        collectionType = try values.decodeIfPresent(MediaCollectionType.self, forKey: .collectionType)
        communityRating = try values.decodeIfPresent(Double.self, forKey: .communityRating)
        container = try values.decodeIfPresent(String.self, forKey: .container)
        criticRating = try values.decodeIfPresent(Double.self, forKey: .criticRating)
        channelNumber = try values.decodeIfPresent(String.self, forKey: .channelNumber)
        currentProgramName = try values.decodeIfPresent(String.self, forKey: .currentProgramName)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        genreItems = try values.decodeIfPresent([MediaNamedItem].self, forKey: .genreItems) ?? []
        id = try values.decodeIfPresent(String.self, forKey: .id)
        imageTags = try values.decodeIfPresent([String: String].self, forKey: .imageTags) ?? [:]
        indexNumber = try values.decodeIfPresent(Int.self, forKey: .indexNumber)
        mediaSources = try values.decodeIfPresent([MediaSource].self, forKey: .mediaSources) ?? []
        name = try values.decodeIfPresent(String.self, forKey: .name)
        officialRating = try values.decodeIfPresent(String.self, forKey: .officialRating)
        overview = try values.decodeIfPresent(String.self, forKey: .overview)
        originalBookFilename = try values.decodeIfPresent(String.self, forKey: .originalBookFilename)
        parentBackdropImageTags = try values.decodeIfPresent([String].self, forKey: .parentBackdropImageTags) ?? []
        parentBackdropItemID = try values.decodeIfPresent(String.self, forKey: .parentBackdropItemID)
        externalIDs = try values.decodeIfPresent([String: String].self, forKey: .externalIDs) ?? [:]
        parentID = try values.decodeIfPresent(String.self, forKey: .parentID)
        parentIndexNumber = try values.decodeIfPresent(Int.self, forKey: .parentIndexNumber)
        people = try values.decodeIfPresent([MediaPerson].self, forKey: .people) ?? []
        primaryImageAspectRatio = try values.decodeIfPresent(Double.self, forKey: .primaryImageAspectRatio)
        premiereDate = try values.decodeIfPresent(Date.self, forKey: .premiereDate)
        productionYear = try values.decodeIfPresent(Int.self, forKey: .productionYear)
        runTimeTicks = try values.decodeIfPresent(Int.self, forKey: .runTimeTicks)
        seriesID = try values.decodeIfPresent(String.self, forKey: .seriesID)
        seriesName = try values.decodeIfPresent(String.self, forKey: .seriesName)
        seriesPrimaryImageTag = try values.decodeIfPresent(String.self, forKey: .seriesPrimaryImageTag)
        studios = try values.decodeIfPresent([MediaStudio].self, forKey: .studios) ?? []
        taglines = try values.decodeIfPresent([String].self, forKey: .taglines) ?? []
        tags = try values.decodeIfPresent([String].self, forKey: .tags) ?? []
        type = try values.decodeIfPresent(MediaItemType.self, forKey: .type)
        userData = try values.decodeIfPresent(MediaUserData.self, forKey: .userData)
        video3DFormat = try values.decodeIfPresent(Media3DFormat.self, forKey: .video3DFormat)
    }
}

/// Feature gates a provider exposes to the UI. Only flags that gate real behavior
/// belong here — speculative capabilities accumulate as unread dead weight, and the
/// `true` defaults describe Jellyfin (a new provider must opt out explicitly).
struct ProviderCapabilities: Codable, Equatable, Sendable {
    var supportsSearch = true
    var supportsDownloads = true
    /// Whether the server round-trips EPUB reading position (Jellyfin stores it on
    /// `UserData.PlaybackPositionTicks`; see `JellyfinBookProgress`).
    var supportsBookProgressSync = true

    init(
        supportsSearch: Bool = true,
        supportsDownloads: Bool = true,
        supportsBookProgressSync: Bool = true
    ) {
        self.supportsSearch = supportsSearch
        self.supportsDownloads = supportsDownloads
        self.supportsBookProgressSync = supportsBookProgressSync
    }
}

extension MediaItem {
    /// Items that play through the audio player rather than the video player.
    var isAudioPlayable: Bool {
        type == .audio || type == .audioBook
    }
}
