import AVFoundation
import Observation
import OSLog
import Synchronization

private extension PlaybackTrackMenuSelection {
    var streamIndex: Int? {
        switch self {
        case .automatic: nil
        case .off: -1
        case let .stream(index): index
        }
    }
}

/// Owns the `AVPlayer` for a playback session and tears it down on dismiss.
///
/// Pure AVKit: resolves a URL via `StreamURLBuilder` (server transcode), drives an
/// `AVPlayer`, configures the audio session for background audio (iOS/tvOS/visionOS),
/// and feeds the system Now Playing transport via `NowPlayingController`.
@MainActor
@Observable
final class PlaybackStore {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    private(set) var state: State = .idle
    /// Preparation alone must never replace saved progress.
    private(set) var hasStartedPlayback = false
    private(set) var player: AVPlayer?
    private(set) var nextUpItem: MediaItem?
    private(set) var availableSkipSegment: PlaybackSegment?
    private(set) var isNextUpPromptVisible = false
    private(set) var stereoPresentation: Stereo3DPresentation = .native2D
    private(set) var stereoFallbackNotice: String?
    var trackSelectionNotice: String?
    private(set) var viewingMode: Stereo3DViewingMode = .automatic
    /// Set when playback reaches its natural end with nothing left to auto-play;
    /// the player view observes it to dismiss itself.
    private(set) var didFinishPlayback = false
    private(set) var naturalCompletionRevision = 0
    var usesPlaylistOrder = false
    var positionTicks: Int {
        isPresentingPromotion ? 0 : currentPositionTicks()
    }

    private(set) var item: MediaItem
    private var playbackIntent: PlaybackRequest
    private let session: SessionStore
    private let playbackRefresh: PlaybackRefreshStore
    private let downloads: OfflineDownloadStore?
    private let localOnly: Bool
    private let contentPolicy: @MainActor () -> ContentRatingGate.Policy
    private let permitsPromotions: @MainActor (PromoPlacement, AccountScope) -> Bool
    private let localProgress: OfflinePlaybackProgressStore
    private let progressWriterToken: UUID
    private let loadMediaSelectionGroup: @MainActor (AVPlayerItem, AVMediaCharacteristic) async throws -> AVMediaSelectionGroup?
    private let initialSeek: @MainActor (AVPlayer, Int) async throws -> Void
    private let activateAudioSession: @MainActor (Bool) async throws -> Void
    private var isLocalPlayback = false
    private var playingDownload: OfflineDownloadRecord?
    private let nowPlaying = NowPlayingController()
    private let logger = Logger(category: .playback)
    private var reportContext: PlaybackReportContext?
    private var progressObserver: Any?
    private var endObserver: (any NSObjectProtocol)?
    private var stalledObserver: (any NSObjectProtocol)?
    private var failedEndObserver: (any NSObjectProtocol)?
    private var mediaSelectionObserver: (any NSObjectProtocol)?
    private var pauseStateObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var nativeNavigationTask: Task<Void, Never>?
    private var playbackSegments: [PlaybackSegment] = []
    private var segmentTask: Task<Void, Never>?
    private var segmentObserver: Any?
    private var isSkippingSegment = false
    private var promotionalPlayback: PromotionalPlayback?
    private var promoTask: Task<Void, Never>?
    private var isInPictureInPicture = false

    var isPresentingPromotion: Bool {
        promotionalPlayback != nil
    }

    var hasPrimaryPlayer: Bool {
        reportContext != nil && !isPresentingPromotion
    }

    var skipActions: [PlaybackSkipAction] {
        if let promotionalPlayback {
            return promotionalPlayback.actions
        }
        return availableSkipSegment.map { [.segment($0)] } ?? []
    }

    private var nextEpisodeTask: Task<Void, Never>?
    private var nextEpisodeLookupFinished = false
    private var playbackResource: PlaybackResource?
    private var playbackIsLive = false
    private var retryPositionTicks: Int?
    private var startupRequestedAt = ContinuousClock.now
    private var didObservePlaying = false
    private var didObserveFirstRender = false
    private var firstPlayingInterval: OSSignpostIntervalState?
    private var didReportPause = false
    private var didReportStopped = false
    private var isTranscodedPlayback = false
    private var streamSelection = PlaybackStreamSelection.none
    private var preparationGeneration = 0
    private var trackSelectionRequests: [MediaStreamKind: TrackSelectionRequest] = [:]
    private var presentationIsActive = true
    #if os(tvOS)
        private var liveChannelTask: Task<Void, Never>?
    #endif

    init(
        request: PlaybackRequest,
        session: SessionStore,
        playbackRefresh: PlaybackRefreshStore,
        downloads: OfflineDownloadStore? = nil,
        localOnly: Bool = false,
        localProgress: OfflinePlaybackProgressStore? = nil,
        contentPolicy: @escaping @MainActor () -> ContentRatingGate.Policy = { ContentRatingGate.storedPolicy() },
        permitsPromotions: @escaping @MainActor (PromoPlacement, AccountScope) -> Bool = {
            PlaybackPreferences.allowsPromo($0, scope: $1)
        },
        activateAudioSession: @escaping @MainActor (Bool) async throws -> Void = { try await PlaybackAudioSession.activate(video: $0) },
        loadMediaSelectionGroup: @escaping @MainActor (AVPlayerItem, AVMediaCharacteristic) async throws -> AVMediaSelectionGroup? = { try await $0.asset.loadMediaSelectionGroup(for: $1) },
        initialSeek: @escaping @MainActor (AVPlayer, Int) async throws -> Void = { player, ticks in
            let finished = await player.seek(to: CMTime(seconds: PlaybackTime.seconds(fromTicks: ticks), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            guard finished else { throw URLError(.cannotDecodeContentData) }
        }
    ) {
        self.item = request.item
        playbackIntent = request
        streamSelection = request.streamSelection
        viewingMode = request.presentation
        self.initialSeek = initialSeek
        self.loadMediaSelectionGroup = loadMediaSelectionGroup
        self.activateAudioSession = activateAudioSession
        self.session = session
        self.playbackRefresh = playbackRefresh
        self.downloads = downloads
        self.localOnly = localOnly
        self.contentPolicy = contentPolicy
        self.permitsPromotions = permitsPromotions
        let progress = localProgress ?? .shared
        self.localProgress = progress
        progressWriterToken = progress.writerToken(for: AccountScope(serverID: session.server.id, userID: session.user.id))
        session.onInvalidation(of: self) { owner in owner.teardown() }
    }

    var request: PlaybackRequest {
        var snapshot = playbackIntent
        snapshot.item = item
        snapshot.streamSelection.mediaSourceID = reportContext?.mediaSourceID ?? streamSelection.mediaSourceID
        if hasStartedPlayback {
            snapshot.startPositionTicks = currentPositionTicks()
        }
        return snapshot
    }

    private var accountScope: AccountScope {
        AccountScope(serverID: session.server.id, userID: session.user.id)
    }

    var audioOptions: [PlaybackStreamOption] {
        isPresentingPromotion ? [] : PlaybackStreamCatalog.audioOptions(for: item)
    }

    var subtitleOptions: [PlaybackStreamOption] {
        isPresentingPromotion ? [] : PlaybackStreamCatalog.subtitleOptions(for: item)
    }

    /// Selected source metadata does not establish actual display/audio output.
    var sourceVideoStream: MediaStreamInfo? {
        let source = item.mediaSources.first(where: { $0.id == reportContext?.mediaSourceID }) ?? item.mediaSources.first
        return source?.mediaStreams.first(where: { $0.type == .video })
    }

    /// Delivery is negotiated separately from the original source format.
    var playbackDeliveryTitle: String {
        if isLocalPlayback {
            return String(localized: "Downloaded")
        }
        switch reportContext?.playMethod {
        case .directPlay: return String(localized: "Direct Play")
        case .directStream: return String(localized: "Original file")
        case .transcode: return String(localized: "Server stream")
        case nil: return String(localized: "Preparing")
        }
    }

    var chapterTargets: [PlaybackChapter] {
        guard !isPresentingPromotion, state == .ready, player?.currentItem != nil else { return [] }
        return PlaybackChapter.seekTargets(for: item)
    }

    var selectedAudioStreamIndex: Int? {
        streamSelection.audioStreamIndex
    }

    var selectedSubtitleStreamIndex: Int? {
        streamSelection.subtitleStreamIndex.flatMap { $0 >= 0 ? $0 : nil }
    }

    private var menuMediaSource: MediaSource? {
        item.mediaSources.first(where: { $0.id == selectedMediaSourceID }) ?? item.mediaSources.first
    }

    var audioMenuSelection: PlaybackTrackMenuSelection? {
        PlaybackTrackMenuSelection.audio(for: playbackIntent, source: menuMediaSource)
    }

    var subtitleMenuSelection: PlaybackTrackMenuSelection? {
        PlaybackTrackMenuSelection.subtitle(for: playbackIntent, source: menuMediaSource)
    }

    var isSpatialPlaybackActive: Bool {
        stereoPresentation.showsSpatialBadge
    }

    var isFramePackedImmersivePlaybackActive: Bool {
        stereoPresentation.usesImmersiveFramePackedRenderer
    }

    func fallbackToWindowed2D(notice: String? = nil) {
        viewingMode = .twoD
        playbackIntent.presentation = .twoD
        stereoPresentation = .native2D
        if let notice {
            stereoFallbackNotice = notice
        }
    }

    /// TV presentation activity is separate from the user’s paused playback intent.
    func setPresentationActive(_ active: Bool) {
        presentationIsActive = active
        if !active {
            endPromotions()
            #if os(tvOS)
                liveChannelTask?.cancel()
                liveChannelTask = nil
            #endif
            player?.pause()
        }
        // Returning to the foreground does not override a user’s paused state.
    }

    func prepare(startTimeTicks: Int? = nil, startsPlaying: Bool = true) async {
        guard state != .loading else { return }
        await prepare(startTimeTicks: startTimeTicks, startsPlaying: startsPlaying, replacingCurrentItem: false)
    }

    private func prepare(
        startTimeTicks: Int? = nil, startsPlaying: Bool = true, replacingCurrentItem: Bool,
        isAutomaticEpisode: Bool = false, allowsPromotions: Bool = true
    ) async {
        guard session.isActive,
              !isPresentingPromotion, player == nil || replacingCurrentItem else { return }
        let isRetry: Bool
        if case .failed = state {
            isRetry = true
        } else {
            isRetry = retryPositionTicks != nil
        }
        didReportStopped = false
        didFinishPlayback = false
        let sourceID = streamSelection.mediaSourceID
        let hasLocalFile = downloads?.localFileURL(for: item, serverID: session.server.id, userID: session.user.id, mediaSourceID: sourceID) != nil
        let localRecord = hasLocalFile ? downloads?.record(for: item, serverID: session.server.id, userID: session.user.id, mediaSourceID: sourceID) : nil
        let checkpointSource = sourceID ?? localRecord?.mediaSourceID
        let localTicks = hasLocalFile || sourceID != nil ? item.id.flatMap { localProgress.positionTicks(forItemID: $0, scope: accountScope, mediaSourceID: checkpointSource) } : nil
        var positionItem = localRecord?.playbackItem ?? item
        if !hasLocalFile, let sourceID {
            positionItem.runTimeTicks = MediaPlaybackIdentity.runTimeTicks(for: item, mediaSourceID: sourceID)
        }
        let explicitTicks = startTimeTicks ?? playbackIntent.requestedStartTicks
        let initialTicks = retryPositionTicks ?? explicitTicks.map { max(0, $0) }
            ?? PlaybackActionPosition.ticks(for: positionItem, localTicks: localTicks ?? (hasLocalFile || sourceID != nil ? 0 : nil))
        await loadPlayback(
            startTimeTicks: initialTicks,
            replacingCurrentItem: replacingCurrentItem,
            resumeRate: startsPlaying ? 1 : 0,
            allowsPromotions: allowsPromotions && startsPlaying && !isRetry,
            isAutomaticEpisode: isAutomaticEpisode,
            refreshResumePosition: !isRetry && explicitTicks == nil && sourceID == nil
        )
    }

    func setPictureInPictureActive(_ active: Bool) {
        isInPictureInPicture = active
        if active {
            endPromotions()
        }
    }

    func skip(_ action: PlaybackSkipAction) async {
        switch action {
        case let .segment(segment):
            await skip(segment)
        case let .clip(attemptID):
            guard promotionalPlayback?.attemptID == attemptID else { return }
            promotionalPlayback?.skipClip()
        case let .promotions(attemptID):
            guard promotionalPlayback?.attemptID == attemptID else { return }
            endPromotions()
        }
    }

    func endPromotions() {
        promotionalPlayback?.retire()
        promoTask?.cancel()
    }

    private func playPromo(
        for target: MediaItem, placement: PromoPlacement, startTicks: Int, generation: Int
    ) async -> Bool {
        guard presentationIsActive, !isInPictureInPicture, permitsPromotions(placement, accountScope),
              let provider = session.mediaProvider as? any PromoProviding,
              let id = target.id.flatMap(UUID.init(jellyfinItemID:)), startTicks == 0 else { return true }
        #if !os(watchOS)
            guard !SharePlayCoordinator.shared.isSharing else { return true }
        #endif

        let promotion = PromotionalPlayback()
        promotionalPlayback = promotion
        let mediaProvider = session.mediaProvider
        let fromBeginning = playbackIntent.start == .fromBeginning
        let bitrate = playbackBitrate
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let result: PromoSelection? = try? await PlaybackDeadline.run(for: .seconds(5)) {
                try await provider.selectPromo(
                    for: id, placement: placement, attemptID: promotion.attemptID,
                    startPositionTicks: startTicks, fromBeginning: fromBeginning
                )
            }
            guard let result, result.version == 1, let selectionID = result.selectionId else { return }
            var seen = Set<UUID>()
            for clipID in result.items.prefix(5) {
                guard promotion.resumeFeature, ownsPromo(promotion, generation: generation) else { return }
                guard clipID != id, seen.insert(clipID).inserted else { continue }
                let startupDeadline = ContinuousClock.now + .seconds(5)
                guard let clip = try? await PlaybackDeadline.run(for: .seconds(3), operation: {
                          try await mediaProvider.item(id: clipID.jellyfinItemID)
                      }), clip.id.flatMap(UUID.init(jellyfinItemID:)) == clipID,
                      [.movie, .video, .trailer, .episode].contains(clip.type),
                      self.contentPolicy().admits(clip) else { continue }
                let clipDeadline = min(startupDeadline, ContinuousClock.now + .seconds(5))
                let ownerIsCurrent: @MainActor @Sendable () -> Bool = { [weak self] in
                    self?.ownsPromo(promotion, generation: generation) == true
                }
                guard let resolution = try? await PlaybackDeadline.run(
                    for: ContinuousClock.now.duration(to: clipDeadline), cancelOperation: false,
                    onDiscard: { (late: PlaybackSourceResolution) in
                        if let resource = late.resource {
                            await Self.release(resource, provider: mediaProvider)
                        }
                    },
                    operation: {
                        try await PlaybackResolutionBudget.withValue(deadline: clipDeadline, ownerIsCurrent: ownerIsCurrent) {
                            try await provider.resolvePromo(for: clipID, maxStreamingBitrate: bitrate)
                        }
                    }
                ) else { continue }
                defer {
                    if let resource = resolution.resource {
                        Task { await Self.release(resource, provider: mediaProvider) }
                    }
                }
                guard !resolution.isLive, ownsPromo(promotion, generation: generation),
                      ContinuousClock.now < clipDeadline else { continue }

                let clipPlayer = player ?? AVPlayer()
                #if os(iOS) || os(tvOS) || os(macOS)
                    clipPlayer.allowsExternalPlayback = false
                #endif
                await promotion.play(
                    AVPlayerItem(url: resolution.url), on: clipPlayer,
                    startupTime: ContinuousClock.now.duration(to: clipDeadline),
                    onAttached: {
                        player = clipPlayer
                        state = .ready
                    },
                    onStarted: {
                        Task {
                            _ = try? await PlaybackDeadline.run(for: .seconds(2)) {
                                try await provider.promoStarted(itemID: clipID, selectionID: selectionID)
                            }
                        }
                    }
                )
            }
        }
        promoTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if promotionalPlayback === promotion {
            state = .loading
            promotionalPlayback = nil
            promoTask = nil
        }
        return promotion.resumeFeature
    }

    private func ownsPromo(_ playback: PromotionalPlayback, generation: Int) -> Bool {
        !Task.isCancelled && session.isActive && presentationIsActive && !isInPictureInPicture
            && preparationGeneration == generation && promotionalPlayback === playback
    }

    private var playbackBitrate: Int {
        let requested = playbackIntent.maxStreamingBitrate ?? PlaybackQuality.stored.maxStreamingBitrate
        #if os(watchOS)
            return min(requested, 3_000_000)
        #else
            return requested
        #endif
    }

    func selectAudioStream(index: Int?) async {
        await selectTrack(index.map(PlaybackTrackMenuSelection.stream) ?? .automatic, kind: .audio)
    }

    func selectSubtitleStream(index: Int?) async {
        await selectTrack(index.map(PlaybackTrackMenuSelection.stream) ?? .off, kind: .subtitle)
    }

    private struct TrackSelectionRequest {
        let id = UUID()
        let selection: PlaybackTrackMenuSelection
        let cancellation = TrackSelectionCancellation()
    }

    private final nonisolated class TrackSelectionCancellation: Sendable {
        private let cancelled = Mutex(false)

        var isCancelled: Bool {
            cancelled.withLock { $0 }
        }

        func cancel() {
            cancelled.withLock { $0 = true }
        }
    }

    private enum TrackSelectionResult {
        case applied, requiresRebuild, superseded
    }

    private func selectTrack(_ choice: PlaybackTrackMenuSelection, kind: MediaStreamKind) async {
        guard !isPresentingPromotion, !Task.isCancelled, session.isActive, state != .loading else { return }
        // Choosing the committed option again still cancels a pending change of this kind.
        trackSelectionRequests[kind] = nil
        let currentChoice = kind == .audio ? audioMenuSelection : subtitleMenuSelection
        let currentIndex = kind == .audio ? streamSelection.audioStreamIndex : streamSelection.subtitleStreamIndex
        // Automatic may resolve to an explicit server default. Retain it when reselecting Automatic.
        guard currentChoice != choice || (choice != .automatic && currentIndex != choice.streamIndex) else { return }
        guard let nativeItem = player?.currentItem else {
            commitTrack(choice, kind: kind)
            return
        }

        let request = TrackSelectionRequest(selection: choice)
        trackSelectionRequests[kind] = request
        let generation = preparationGeneration
        let sourceID = selectedMediaSourceID
        let lease = session.lease
        let group = await withTaskCancellationHandler {
            await trackGroup(kind: kind, item: nativeItem)
        } onCancel: { [cancellation = request.cancellation] in
            cancellation.cancel()
        }
        guard trackSelectionRequests[kind]?.id == request.id else { return }
        let result: TrackSelectionResult
        if Task.isCancelled || !session.isActive || session.lease != lease
            || generation != preparationGeneration || sourceID != selectedMediaSourceID || player?.currentItem !== nativeItem
        {
            result = .superseded
        } else if let group {
            result = applyTrackInPlace(choice, kind: kind, item: nativeItem, group: group)
        } else {
            result = .requiresRebuild
        }
        switch result {
        case .superseded:
            trackSelectionRequests[kind] = nil
        case .applied:
            trackSelectionRequests[kind] = nil
            commitTrack(choice, kind: kind)
            refreshReportedStreamSelection()
        case .requiresRebuild:
            guard !isLocalPlayback else {
                trackSelectionRequests[kind] = nil
                return
            }
            // Include any other track choice made for the same item while lookup was suspended.
            let latest = trackSelectionRequests
            trackSelectionRequests.removeAll()
            for (pendingKind, pending) in latest where !pending.cancellation.isCancelled {
                commitTrack(pending.selection, kind: pendingKind)
            }
            await rebuildCurrentItemPreservingPosition()
        }
    }

    private func commitTrack(_ choice: PlaybackTrackMenuSelection, kind: MediaStreamKind) {
        if kind == .audio {
            streamSelection.audioStreamIndex = choice.streamIndex
        } else {
            streamSelection.subtitleStreamIndex = choice.streamIndex
        }
        rememberExplicitTracks(kind: kind)
    }

    /// AVKit owns native track selection; retain the matching server index for
    /// progress reporting and the playback-details panel without restarting playback.
    func recordNativeTrackSelection(option: AVMediaSelectionOption?, group: AVMediaSelectionGroup, remember: Bool = true) {
        guard !isPresentingPromotion else { return }
        let kind: MediaStreamKind = group.options.first?.hasMediaCharacteristic(.audible) == true ? .audio : .subtitle
        guard trackSelectionRequests[kind] == nil else { return }
        if option == nil, kind == .subtitle {
            let changed = streamSelection.subtitleStreamIndex != -1 || subtitleMenuSelection != .off
            streamSelection.subtitleStreamIndex = -1
            refreshReportedStreamSelection()
            if remember, changed {
                rememberExplicitTracks(kind: kind)
            }
            return
        }
        guard let option, let position = group.options.firstIndex(of: option) else { return }
        let streams = item.mediaSources.first?.mediaStreams ?? []
        let candidates = group.options.enumerated().map { offset, choice in
            MediaSelectionCandidate(position: offset, languageTag: choice.extendedLanguageTag)
        }
        guard let index = streams.filter({ $0.type == kind }).compactMap(\.index).first(where: {
            PlaybackMediaSelectionMatcher.candidatePosition(forStreamIndex: $0, kind: kind, streams: streams, candidates: candidates) == position
        }) else { return }
        let previous = streamSelection
        let previousMenuSelection = kind == .audio ? audioMenuSelection : subtitleMenuSelection
        if kind == .audio {
            streamSelection.audioStreamIndex = index
        } else {
            streamSelection.subtitleStreamIndex = index
        }
        refreshReportedStreamSelection()
        if remember, previous != streamSelection || previousMenuSelection != .stream(index) {
            rememberExplicitTracks(kind: kind)
        }
    }

    /// Jellyfin names HLS renditions after their stream display titles and marks
    /// the negotiated rendition DEFAULT. AVPlayer can still start with captions off.
    private func selectNegotiatedSubtitle(_ index: Int, on item: AVPlayerItem, generation: Int) async {
        let track = menuMediaSource?.mediaStreams.first { $0.type == .subtitle && $0.index == index }
        guard index < 0 || track?.usesHLSSubtitles != false else { return }
        let loadedGroup = try? await loadMediaSelectionGroup(item, .legible)
        guard !Task.isCancelled, generation == preparationGeneration, session.isActive, player?.currentItem === item else { return }
        guard let group = loadedGroup else {
            if index >= 0, track?.usesHLSSubtitles == true {
                trackSelectionNotice = String(localized: "A selected track is unavailable in this version. Using the player defaults.")
            }
            return
        }
        if index < 0 {
            if group.allowsEmptySelection {
                item.select(nil, in: group)
            }
            return
        }
        let named = group.options.filter { $0.displayName == track?.displayTitle }
        if let option = named.count == 1 ? named.first : group.defaultOption {
            item.select(option, in: group)
        } else {
            trackSelectionNotice = String(localized: "A selected track is unavailable in this version. Using the player defaults.")
        }
    }

    private func refreshNativeTrackSelection(for playerItem: AVPlayerItem, generation: Int) async {
        guard !isTranscodedPlayback else { return }
        for characteristic in [AVMediaCharacteristic.audible, .legible] {
            guard let group = try? await playerItem.asset.loadMediaSelectionGroup(for: characteristic),
                  !Task.isCancelled, session.isActive, generation == preparationGeneration, player?.currentItem === playerItem else { continue }
            recordNativeTrackSelection(option: playerItem.currentMediaSelection.selectedMediaOption(in: group), group: group, remember: false)
        }
    }

    /// Hide redundant server menus only when every server choice maps to an
    /// embedded native option. Transcoded and external tracks keep server controls.
    func hasNativeTrackSelection(kind: MediaStreamKind) async -> Bool {
        guard session.isActive, !isTranscodedPlayback, let playerItem = player?.currentItem else { return false }
        let characteristic: AVMediaCharacteristic = kind == .audio ? .audible : .legible
        guard let group = try? await playerItem.asset.loadMediaSelectionGroup(for: characteristic),
              !Task.isCancelled, session.isActive, player?.currentItem === playerItem else { return false }
        let streams = item.mediaSources.first?.mediaStreams ?? []
        let indexes = streams.filter { $0.type == kind }.compactMap(\.index)
        guard !indexes.isEmpty else { return false }
        let candidates = group.options.enumerated().map { offset, option in
            MediaSelectionCandidate(position: offset, languageTag: option.extendedLanguageTag)
        }
        let positions = indexes.compactMap {
            PlaybackMediaSelectionMatcher.candidatePosition(forStreamIndex: $0, kind: kind, streams: streams, candidates: candidates)
        }
        return Set(positions).count == indexes.count && (kind != .subtitle || group.allowsEmptySelection)
    }

    private func trackGroup(kind: MediaStreamKind, item: AVPlayerItem) async -> AVMediaSelectionGroup? {
        guard !isTranscodedPlayback else { return nil }
        let characteristic: AVMediaCharacteristic = kind == .audio ? .audible : .legible
        return try? await loadMediaSelectionGroup(item, characteristic)
    }

    /// Direct-played files expose embedded tracks. All mutations happen in the
    /// same main-actor turn as the caller's ownership check and intent update.
    private func applyTrackInPlace(
        _ choice: PlaybackTrackMenuSelection,
        kind: MediaStreamKind,
        item playerItem: AVPlayerItem,
        group: AVMediaSelectionGroup
    ) -> TrackSelectionResult {
        switch choice {
        case .automatic:
            playerItem.selectMediaOptionAutomatically(in: group)
        case .off:
            guard group.allowsEmptySelection else { return .requiresRebuild }
            playerItem.select(nil, in: group)
        case let .stream(index):
            let candidates = group.options.enumerated().map { offset, option in
                MediaSelectionCandidate(position: offset, languageTag: option.extendedLanguageTag)
            }
            guard let position = PlaybackMediaSelectionMatcher.candidatePosition(
                forStreamIndex: index,
                kind: kind,
                streams: item.mediaSources.first?.mediaStreams ?? [],
                candidates: candidates
            ), group.options.indices.contains(position) else { return .requiresRebuild }
            playerItem.select(group.options[position], in: group)
        }
        return .applied
    }

    /// Progress reports carry the stream selection; keep the context honest after an
    /// in-place switch that didn't restart the play session.
    private func refreshReportedStreamSelection() {
        reportContext?.streamSelection = streamSelection
    }

    struct SourceOption: Identifiable {
        let id: String
        let title: String
        let runTimeTicks: Int?
    }

    var mediaSourceOptions: [SourceOption] {
        guard !isPresentingPromotion, !isLocalPlayback, !playbackIsLive else { return [] }
        return item.mediaSources.enumerated().compactMap { offset, source in
            guard let id = source.id else { return nil }
            return SourceOption(id: id, title: source.name ?? String(localized: "Version \(offset + 1)"), runTimeTicks: source.runTimeTicks)
        }
    }

    var selectedMediaSourceID: String? {
        streamSelection.mediaSourceID ?? reportContext?.mediaSourceID
    }

    func selectMediaSource(id: String, fromBeginning: Bool) async {
        guard session.isActive, mediaSourceOptions.contains(where: { $0.id == id }), id != selectedMediaSourceID else { return }
        let ticks = fromBeginning ? 0 : currentPositionTicks()
        if !PlaybackActionPosition.canResume(at: ticks, durationTicks: mediaSourceOptions.first(where: { $0.id == id })?.runTimeTicks) {
            trackSelectionNotice = String(localized: "This timestamp is beyond this version. Choose Start Over.")
            return
        }
        let rate = player?.rate ?? 0
        let intent = request.selectingMediaSource(id, startPositionTicks: ticks)
        teardown(reportStopped: true)
        playbackIntent = intent
        streamSelection = intent.streamSelection
        await loadPlayback(startTimeTicks: ticks, replacingCurrentItem: false, resumeRate: rate)
    }

    private func rememberExplicitTracks(kind: MediaStreamKind, selection: PlaybackStreamSelection? = nil) {
        let selection = selection ?? streamSelection
        let source = menuMediaSource
        playbackIntent.streamSelection.mediaSourceID = selection.mediaSourceID
        if kind == .audio {
            playbackIntent.streamSelection.audioStreamIndex = selection.audioStreamIndex
            playbackIntent.audioTrack = source?.mediaStreams.first { $0.type == .audio && $0.index == selection.audioStreamIndex }
        }
        if kind == .subtitle {
            playbackIntent.streamSelection.subtitleStreamIndex = selection.subtitleStreamIndex
            playbackIntent.subtitleTrack = source?.mediaStreams.first { $0.type == .subtitle && $0.index == selection.subtitleStreamIndex }
            playbackIntent.subtitleIntent = selection.subtitleStreamIndex == nil ? .automatic : selection.subtitleStreamIndex == -1 ? .off : .explicit
        }
        guard let source else { return }
        PlaybackTrackMemory.shared.remember(
            item: item,
            source: source,
            selection: selection,
            scope: accountScope,
            audioExplicit: kind == .audio,
            subtitleExplicit: kind == .subtitle
        )
    }

    func selectAutomaticSubtitles() async {
        await selectTrack(.automatic, kind: .subtitle)
    }

    @discardableResult
    func seek(to chapter: PlaybackChapter) async -> Bool {
        guard chapterTargets.contains(chapter) else { return false }
        return await seek(to: chapter.startPositionTicks)
    }

    func skip(_ segment: PlaybackSegment) async {
        guard session.isActive, hasStartedPlayback, state == .ready, !isSkippingSegment,
              availableSkipSegment == segment, let player,
              let duration = segmentDuration(on: player),
              let destination = segment.destination(at: currentPositionTicks(), duration: duration)
        else { return }
        switch destination {
        case .complete:
            // Report a completed item even though the playhead is still in the credits.
            handlePlaybackEnded(completionPositionTicks: max(duration, item.runTimeTicks ?? 0))
        case let .seek(ticks):
            let generation = preparationGeneration
            isSkippingSegment = true
            availableSkipSegment = nil
            _ = await seek(to: ticks)
            guard generation == preparationGeneration else { return }
            isSkippingSegment = false
            updateSkipSegment(on: player)
        }
    }

    private func seek(to ticks: Int) async -> Bool {
        guard !isPresentingPromotion, session.isActive, let player, let item = player.currentItem else { return false }
        let generation = preparationGeneration
        let finished = await player.seek(
            to: CMTime(value: Int64(ticks), timescale: Int32(PlaybackTime.ticksPerSecond)),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        guard finished, !Task.isCancelled, session.isActive, generation == preparationGeneration, self.player === player, player.currentItem === item else { return false }
        reportPlaybackProgress(positionTicks: currentPositionTicks(), isPaused: player.timeControlStatus != .playing)
        return true
    }

    func selectViewingMode(_ mode: Stereo3DViewingMode) async {
        guard !isPresentingPromotion, session.isActive, !isLocalPlayback, viewingMode != mode else { return }
        viewingMode = mode
        playbackIntent.presentation = mode
        await rebuildCurrentItemPreservingPosition()
    }

    func playNextUp() async {
        guard session.isActive, let nextUpItem, contentPolicy().admits(nextUpItem) else { return }
        teardown(reportStopped: true)
        item = nextUpItem
        playbackIntent = PlaybackRequest(item: nextUpItem)
        self.nextUpItem = nil
        isNextUpPromptVisible = false
        streamSelection = .none
        await prepare(replacingCurrentItem: false)
    }

    #if os(tvOS)
        var canTuneAdjacentChannel: Bool {
            session.isActive && presentationIsActive && !usesPlaylistOrder && state == .ready
                && hasStartedPlayback && playbackIsLive && item.type == .liveChannel
                && item.id != nil && contentPolicy().admits(item)
        }

        func tuneAdjacentChannel(_ direction: TVPageDirection) {
            guard canTuneAdjacentChannel, liveChannelTask == nil, let currentID = item.id else { return }
            let generation = preparationGeneration
            let provider = session.mediaProvider
            let session = self.session
            liveChannelTask = Task { [weak self] in
                defer {
                    if self?.preparationGeneration == generation, !Task.isCancelled {
                        self?.liveChannelTask = nil
                    }
                }
                do {
                    let channels = try await MediaPageLoader.collect { start, count in
                        try await provider.liveTVChannels(startIndex: start, limit: count)
                    }
                    guard let self, !Task.isCancelled, preparationGeneration == generation,
                          canTuneAdjacentChannel, item.id == currentID,
                          let next = TVLiveChannelNavigation.adjacentChannel(
                              to: currentID, direction: direction, in: channels, provider: provider.providerKind,
                              policy: contentPolicy()
                          )
                    else { return }
                    let refreshed = try await session.references.currentItem(next)
                    guard !Task.isCancelled, preparationGeneration == generation, canTuneAdjacentChannel,
                          item.id == currentID, refreshed.id == next.id,
                          refreshed.type == .liveChannel, contentPolicy().admits(refreshed)
                    else { return }

                    // Release the outgoing live playback session before asking a
                    // server with a limited number of tuners for the next channel.
                    let startsPlaying = (player?.rate ?? 0) != 0
                    liveChannelTask = nil
                    teardown(reportStopped: true)
                    let tuneGeneration = preparationGeneration
                    item = refreshed
                    playbackIntent = PlaybackRequest(item: refreshed)
                    streamSelection = .none
                    retryPositionTicks = nil
                    state = .loading
                    await session.playbackReports.flush()
                    guard !Task.isCancelled, preparationGeneration == tuneGeneration, session.isActive else { return }
                    await prepare(startTimeTicks: 0, startsPlaying: startsPlaying && presentationIsActive, replacingCurrentItem: false)
                } catch {
                    let failure = GusError(from: error)
                    guard let self, !Task.isCancelled, !failure.isCancellation,
                          preparationGeneration == generation, canTuneAdjacentChannel else { return }
                    failure.handleIfUnauthorized(session: session)
                    if session.isActive {
                        trackSelectionNotice = String(localized: "Couldn't Change Channel")
                    }
                }
            }
        }
    #endif

    /// Explicit playlist order bypasses the server's normal next-episode choice.
    func playPlaylistItem(
        _ next: MediaItem, startTimeTicks: Int?, request: PlaybackRequest? = nil,
        startsPlaying: Bool = true, allowsPromotions: Bool = true
    ) async {
        teardown(reportStopped: true)
        item = next
        playbackIntent = request ?? PlaybackRequest(item: next)
        playbackIntent.item = next
        playbackIntent.startPositionTicks = startTimeTicks
        streamSelection = playbackIntent.streamSelection
        usesPlaylistOrder = true
        await prepare(
            startTimeTicks: startTimeTicks, startsPlaying: startsPlaying,
            replacingCurrentItem: false, allowsPromotions: allowsPromotions
        )
    }

    private func rebuildCurrentItemPreservingPosition() async {
        let ticks = currentPositionTicks()
        let rate = player?.rate ?? 0
        // Close the server-side play session for the outgoing stream before the rebuild
        // reports a fresh start, so stream switches don't leak stale sessions.
        if hasStartedPlayback, let context = reportContext {
            reportPlaybackStopped(context: context, positionTicks: ticks, resource: playbackResource)
        } else if let resource = playbackResource {
            let provider = session.mediaProvider
            Task { await Self.release(resource, provider: provider) }
        }
        playbackResource = nil
        nativeNavigationTask?.cancel()
        nativeNavigationTask = nil
        reportContext = nil
        await loadPlayback(startTimeTicks: ticks, replacingCurrentItem: true, resumeRate: rate)
    }

    private func loadPlayback(
        startTimeTicks: Int?, replacingCurrentItem: Bool, resumeRate: Float = 1,
        allowsPromotions: Bool = false, isAutomaticEpisode: Bool = false, refreshResumePosition: Bool = false
    ) async {
        preparationGeneration += 1
        clearPlaybackSegments()
        trackSelectionRequests.removeAll()
        #if os(tvOS)
            liveChannelTask?.cancel()
            liveChannelTask = nil
        #endif
        nextEpisodeTask?.cancel()
        nextEpisodeTask = nil
        nextEpisodeLookupFinished = false
        let generation = preparationGeneration
        guard session.isActive else { return }
        player?.pause()
        state = .loading
        startupRequestedAt = .now
        didObservePlaying = false
        didObserveFirstRender = false
        finishFirstPlayingInterval()
        firstPlayingInterval = DiagnosticsHub.shared.beginInterval("PlaybackFirstPlaying")
        hasStartedPlayback = false
        stereoFallbackNotice = nil
        let diagnostics = DiagnosticsHub.shared
        diagnostics.record(.playbackStartRequested)
        let startupInterval = diagnostics.beginInterval("PlaybackPreparation")
        defer { diagnostics.endInterval("PlaybackPreparation", startupInterval) }

        guard var itemID = item.id else {
            diagnostics.record(.playbackFailed)
            state = .failed(String(localized: "This item can't be played.", comment: "Playback error: item has no playable identifier"))
            return
        }

        var effectiveStartTicks = startTimeTicks
        var effectiveRate = resumeRate
        var reusePlayer = replacingCurrentItem
        var hasServerSegmentTimeline = false
        do {
            try await activateAudioSession(true)
            try Task.checkCancellation()
            guard session.isActive, generation == preparationGeneration else { return }
            playingDownload = downloads?.record(for: item, serverID: session.server.id, userID: session.user.id, mediaSourceID: streamSelection.mediaSourceID)
            let localURL = downloads?.localFileURL(for: item, serverID: session.server.id, userID: session.user.id, mediaSourceID: streamSelection.mediaSourceID)
            guard contentPolicy().admits(item) else {
                throw GusError.server(String(localized: "This item is restricted.", comment: "Restricted playback"))
            }
            if localURL == nil, localOnly || downloads?.record(for: item, serverID: session.server.id, userID: session.user.id, mediaSourceID: streamSelection.mediaSourceID)?.status.isComplete == true {
                throw GusError.server(String(localized: "The downloaded file is missing. Download it again to play it offline.", comment: "Missing offline file"))
            }
            isLocalPlayback = localURL != nil
            let resolution: PlaybackSourceResolution?
            let playbackURL: URL
            if let localURL {
                guard let downloaded = playingDownload else { throw GusError.notFound }
                item = downloaded.playbackItem; itemID = downloaded.item.id ?? itemID
                playbackIntent.item = item
                playbackIntent.streamSelection.mediaSourceID = downloaded.mediaSourceID
                let tracks = PlaybackTrackMemory.shared.resolve(
                    request: playbackIntent, item: item, source: item.mediaSources.first,
                    baseSelection: downloaded.playbackSelection(for: playbackIntent), scope: accountScope
                )
                streamSelection = tracks.selection
                trackSelectionNotice = tracks.hasUnavailableSelection ? String(localized: "A selected track is unavailable in this version. Using the player defaults.") : nil
                resolution = nil
                playbackIsLive = false
                playbackURL = localURL
                stereoPresentation = .native2D
            } else {
                let requestedItem = item
                let requestedSelection = streamSelection
                let requestedIntent = playbackIntent
                let requestedMode = viewingMode
                let originalID = itemID
                let provider = session.mediaProvider
                let activeSession = session
                let ownerIsCurrent: @MainActor @Sendable () -> Bool = { [weak self] in self?.preparationGeneration == generation && activeSession.isActive }
                let requestedScope = accountScope
                let primaryDeadline = ContinuousClock.now + .seconds(30)
                let current = try await PlaybackDeadline.run(for: .seconds(30)) {
                    try await activeSession.references.currentItem(requestedItem)
                }
                try Task.checkCancellation()
                guard ownerIsCurrent() else { return }
                guard let currentID = current.id, contentPolicy().admits(current) else { throw GusError.notFound }
                let source = current.mediaSources.first(where: { $0.id == requestedSelection.mediaSourceID }) ?? current.mediaSources.first
                let tracks = PlaybackTrackMemory.shared.resolve(
                    request: requestedIntent,
                    item: current,
                    source: source,
                    baseSelection: source.map { requestedIntent.selection(in: $0) } ?? requestedSelection,
                    scope: requestedScope
                )
                let selection = tracks.selection
                let ticks = if refreshResumePosition, current.userData != nil {
                    PlaybackActionPosition.ticks(for: current, localTicks: nil)
                } else {
                    MediaPlaybackIdentity.resumeTicks(requested: startTimeTicks, originalID: originalID, current: current)
                }
                let promoStart = ContinuousClock.now
                if allowsPromotions, let placement = PromoPlacement(itemType: current.type, isAutomaticEpisode: isAutomaticEpisode) {
                    if await !playPromo(for: current, placement: placement, startTicks: ticks ?? 0, generation: generation) {
                        effectiveRate = 0
                    }
                    try Task.checkCancellation()
                    guard ownerIsCurrent() else { return }
                    reusePlayer = player != nil
                }
                let negotiationPresentation = Media3DDetector.presentation(
                    for: current, mediaSourceID: selection.mediaSourceID, viewingMode: requestedMode
                )
                let bitrate = playbackBitrate
                let resolutionDeadline = primaryDeadline + promoStart.duration(to: .now)
                let remaining = ContinuousClock.now.duration(to: resolutionDeadline)
                guard remaining > .zero else { throw PlaybackDeadline.Timeout() }
                let resolved = try await PlaybackDeadline.run(for: remaining, cancelOperation: false, onDiscard: { (result: PlaybackSourceResolution) in
                    if let resource = result.resource {
                        await Self.release(resource, provider: provider)
                    }
                }) {
                    try await PlaybackResolutionBudget.withValue(deadline: resolutionDeadline, ownerIsCurrent: ownerIsCurrent) {
                        try PlaybackResolutionBudget.check()
                        return try await provider.resolvePlayback(
                            for: currentID,
                            maxStreamingBitrate: bitrate,
                            streamSelection: selection,
                            startTimeTicks: ticks,
                            stereoLayout: negotiationPresentation.resolutionStereoLayout
                        )
                    }
                }
                guard generation == preparationGeneration, session.isActive, !Task.isCancelled else {
                    if let resource = resolved.resource {
                        await Self.release(resource, provider: provider)
                    }
                    return
                }
                effectiveStartTicks = ticks
                item = MediaPlaybackIdentity.presentationItem(for: current, resolution: resolved, requestedSourceID: selection.mediaSourceID)
                itemID = current.id ?? itemID
                let negotiatedID = resolved.mediaSourceID ?? resolved.mediaSource?.id
                hasServerSegmentTimeline = MediaPlaybackIdentity.ownsItemTimeline(in: current, sourceID: negotiatedID)
                    && (resolved.mediaSource?.id ?? negotiatedID) == negotiatedID
                streamSelection = selection
                trackSelectionNotice = tracks.hasUnavailableSelection ? String(localized: "A selected track is unavailable in this version. Using the player defaults.") : nil
                if let source = resolved.mediaSource {
                    streamSelection.audioStreamIndex = streamSelection.audioStreamIndex ?? source.defaultAudioStreamIndex
                    streamSelection.subtitleStreamIndex = streamSelection.subtitleStreamIndex ?? source.defaultSubtitleStreamIndex
                }
                playbackResource = resolved.resource
                playbackIsLive = resolved.isLive || item.type == .liveChannel
                // Keep the canonical primary source when interpreting item-level
                // metadata; the presentation item above puts the chosen source first.
                let requestedPresentation = Media3DDetector.presentation(for: current, mediaSourceID: selection.mediaSourceID, resolvedSource: resolved.mediaSource, viewingMode: viewingMode)
                resolution = resolved
                playbackURL = resolved.url
                stereoPresentation = effectiveStereoPresentation(requested: requestedPresentation, resolution: resolved)
                stereoFallbackNotice = fallbackNotice(
                    requested: requestedPresentation,
                    resolution: resolved
                )
            }
            try Task.checkCancellation()
            guard session.isActive, generation == preparationGeneration else { return }
            logger.info("Playing \(self.item.name ?? "item", privacy: .private) (local: \(localURL != nil, privacy: .public), transcoding: \(resolution?.isTranscoding == true, privacy: .public))")

            let playerItem = AVPlayerItem(url: playbackURL)
            #if os(iOS) || os(tvOS) || os(visionOS)
                // System title/info chrome; AVPlayerItem has no externalMetadata on
                // macOS (AVPlayerView's floating controls don't present it).
                playerItem.externalMetadata = item.externalPlayerMetadata
            #endif
            let player: AVPlayer
            if let existing = self.player, reusePlayer {
                existing.replaceCurrentItem(with: playerItem)
                player = existing
            } else {
                player = NowPlayingController.makePlayer(item: playerItem)
            }
            #if os(iOS) || os(tvOS) || os(macOS)
                player.allowsExternalPlayback = true // AirPlay; not available on visionOS
            #endif
            player.automaticallyWaitsToMinimizeStalling = true
            self.player = player
            isTranscodedPlayback = localURL == nil && resolution?.isTranscoding == true
            installEndObserver(for: playerItem)
            installPauseObservation(on: player)
            let context = PlaybackReportContext(
                itemID: itemID,
                mediaSourceID: localURL != nil ? playingDownload?.mediaSourceID : resolution?.mediaSourceID,
                playSessionID: resolution?.playSessionID,
                playMethod: localURL != nil ? .directPlay : resolution?.playMethod ?? .directStream,
                streamSelection: streamSelection
            )
            reportContext = context
            reportContext?.liveStreamID = playbackResource?.liveStreamID
            reportContext?.canSeek = !playbackIsLive && (playerItem.duration.isNumeric || !playerItem.seekableTimeRanges.isEmpty)

            let requestedTracks = streamSelection
            try await NativePlaybackPreparation.prepare(
                player,
                item: playerItem,
                startTicks: playbackIsLive ? nil : effectiveStartTicks,
                finishing: {
                    if !self.isTranscodedPlayback {
                        for (kind, index) in [(MediaStreamKind.audio, requestedTracks.audioStreamIndex), (.subtitle, requestedTracks.subtitleStreamIndex)] {
                            guard let index, let group = await self.trackGroup(kind: kind, item: playerItem),
                                  !Task.isCancelled, self.session.isActive, self.preparationGeneration == generation,
                                  self.player?.currentItem === playerItem
                            else { continue }
                            _ = self.applyTrackInPlace(index >= 0 ? .stream(index) : .off, kind: kind, item: playerItem, group: group)
                        }
                    }
                    if self.isTranscodedPlayback, let index = requestedTracks.subtitleStreamIndex {
                        await self.selectNegotiatedSubtitle(index, on: playerItem, generation: generation)
                    } else if !self.playbackIsLive {
                        await self.refreshNativeTrackSelection(for: playerItem, generation: generation)
                    }
                },
                seek: initialSeek
            )

            try Task.checkCancellation()
            guard session.isActive, generation == preparationGeneration else { return }
            // AVPlayer can fail while the initial seek suspends this preparation.
            // Preserve an observer's error and check the item itself in case its
            // status callback has not reached the main actor yet.
            if case .failed = state {
                return
            }
            if playerItem.status == .failed {
                handlePlayerFailure(playerItem.error)
                return
            }
            if isLocalPlayback, item.runTimeTicks == nil, playerItem.duration.seconds.isFinite, playerItem.duration.seconds > 0 {
                item.runTimeTicks = PlaybackTime.ticks(fromSeconds: playerItem.duration.seconds)
            }
            nowPlaying.bindChapters(video: self, session: session)
            #if os(watchOS)
                nowPlaying.start(
                    player: player,
                    item: item,
                    isLive: playbackIsLive,
                    artworkURL: isLocalPlayback
                        ? downloads?.localArtworkURL(for: item, serverID: session.server.id, userID: session.user.id)
                        : session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 600)).first,
                    fallbackArtworkURLs: isLocalPlayback ? [] : Array(session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 600)).dropFirst()),
                    artworkSession: session.artworkTransport.session
                )
            #else
                nowPlaying.startVideo(
                    player: player,
                    item: item,
                    isLive: playbackIsLive,
                    artworkURL: isLocalPlayback
                        ? downloads?.localArtworkURL(for: item, serverID: session.server.id, userID: session.user.id)
                        : session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 600)).first,
                    fallbackArtworkURLs: isLocalPlayback ? [] : Array(session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 600)).dropFirst()),
                    artworkSession: session.artworkTransport.session
                )
            #endif
            if progressObserver == nil {
                addProgressObserver(player: player)
            }
            state = .ready
            if hasServerSegmentTimeline, !playbackIsLive {
                loadPlaybackSegments(itemID: itemID, player: player)
            }
            #if !os(watchOS)
                nativeNavigationTask?.cancel()
                let navigationItem = item
                let navigationSession = session
                nativeNavigationTask = Task { await NativePlayerNavigation.install(on: playerItem, item: navigationItem, session: navigationSession) }
            #endif
            diagnostics.record(.playbackPrepared(
                usingTranscoding: resolution?.isTranscoding == true,
                usingLocalFile: localURL != nil
            ))
            retryPositionTicks = nil
            player.rate = presentationIsActive ? effectiveRate : 0
            if usesPlaylistOrder {
                nextUpItem = nil
            } else if isLocalPlayback {
                nextUpItem = DownloadedLibrary.nextEpisode(after: item, records: downloads?.completedRecords(
                    serverID: session.server.id, userID: session.user.id
                ) ?? [])
            } else {
                prefetchNextEpisode()
            }
        } catch {
            guard generation == preparationGeneration else { return }
            let gusError = GusError(from: error)
            guard !gusError.isCancellation else { teardown(reportStopped: true); return }
            diagnostics.record(.playbackFailed)
            logger.error("Playback prepare failed: \(gusError.localizedDescription, privacy: .private)")
            handlePlayerFailure(error)
        }
    }

    func teardown() {
        teardown(reportStopped: true)
    }

    private func teardown(reportStopped: Bool, retainingPlayer: Bool = false, completionPositionTicks: Int? = nil) {
        // Automatic next-episode preparation is independent of the view's task.
        // Invalidate its pending results even when its caller was not canceled.
        preparationGeneration += 1
        endPromotions()
        promoTask = nil
        promotionalPlayback = nil
        clearPlaybackSegments()
        trackSelectionRequests.removeAll()
        #if os(tvOS)
            liveChannelTask?.cancel()
            liveChannelTask = nil
        #endif
        nextEpisodeTask?.cancel()
        nextEpisodeTask = nil
        let finalTicks = completionPositionTicks ?? currentPositionTicks()
        let context = hasStartedPlayback ? reportContext : nil
        let resource = playbackResource
        playbackResource = nil
        nativeNavigationTask?.cancel()
        nativeNavigationTask = nil
        finishFirstPlayingInterval()
        hasStartedPlayback = false
        removeProgressObserver()
        removeEndObserver()
        pauseStateObservation?.invalidate()
        pauseStateObservation = nil
        didReportPause = false
        isTranscodedPlayback = false
        #if !os(watchOS)
            if let player {
                SharePlayCoordinator.shared.detachPlayer(player)
            }
        #endif
        player?.pause()
        if !retainingPlayer {
            player?.replaceCurrentItem(with: nil)
        }
        nowPlaying.stop()
        if !retainingPlayer {
            player = nil
        }
        playingDownload = nil
        nextUpItem = nil
        isNextUpPromptVisible = false
        reportContext = nil
        state = retainingPlayer ? .loading : .idle
        stereoPresentation = .native2D
        stereoFallbackNotice = nil
        if !retainingPlayer {
            deactivateAudioSession()
        }

        if reportStopped, let context, !didReportStopped {
            NextUpActivityStore.shared.recordPlayback(item: item, scope: accountScope)
            didReportStopped = true
            reportPlaybackStopped(context: context, positionTicks: finalTicks, resource: resource)
        } else if let resource {
            let provider = session.mediaProvider
            Task { await Self.release(resource, provider: provider) }
        }
    }

    // MARK: - Natural end (auto-play next / dismiss)

    private func installEndObserver(for playerItem: AVPlayerItem) {
        removeEndObserver()
        let generation = preparationGeneration
        let itemIdentity = ObjectIdentifier(playerItem)
        // Startup failures do not necessarily post failedToPlayToEndTime. Observe
        // item status too, or an unsupported source leaves the loading player blank.
        itemStatusObservation = playerItem.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let currentItem = self.player?.currentItem,
                      self.preparationGeneration == generation,
                      ObjectIdentifier(currentItem) == itemIdentity,
                      currentItem.status == .failed else { return }
                self.handlePlayerFailure(currentItem.error)
            }
        }
        mediaSelectionObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: playerItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, state == .ready else { return }
                await refreshNativeTrackSelection(for: playerItem, generation: generation)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let currentItem = self.player?.currentItem,
                      self.preparationGeneration == generation,
                      ObjectIdentifier(currentItem) == itemIdentity else { return }
                self.handlePlaybackEnded()
            }
        }
        stalledObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: playerItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let currentItem = self.player?.currentItem,
                      self.preparationGeneration == generation,
                      ObjectIdentifier(currentItem) == itemIdentity else { return }
                DiagnosticsHub.shared.record(.playbackStalled(positionMilliseconds: self.currentPositionTicks() / 10000))
            }
        }
        failedEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self, let currentItem = self.player?.currentItem,
                      self.preparationGeneration == generation,
                      ObjectIdentifier(currentItem) == itemIdentity else { return }
                self.handlePlayerFailure(error)
            }
        }
    }

    private func handlePlayerFailure(_ error: Error?) {
        DiagnosticsHub.shared.record(.playbackFailed)
        let failure = (error as? PlaybackAudioSessionActivationError)?.underlyingError ?? (error as NSError?)
        let domain: Int
        switch failure?.domain {
        case NSURLErrorDomain: domain = 1
        case AVFoundationErrorDomain: domain = 2
        case NSOSStatusErrorDomain: domain = 3
        default: domain = 0
        }
        DiagnosticsHub.shared.record(.playbackItemFailed(errorCode: failure?.code ?? 0, errorDomain: domain))
        let message = error.map { GusError(from: $0).localizedDescription }
            ?? String(localized: "Playback stopped unexpectedly.", comment: "Generic playback failure message")
        retryPositionTicks = hasStartedPlayback ? currentPositionTicks() : retryPositionTicks
        if var context = reportContext, hasStartedPlayback {
            context.isFailed = true
            reportContext = context
        }
        teardown(reportStopped: true)
        state = .failed(message)
    }

    private func removeEndObserver() {
        if let mediaSelectionObserver {
            NotificationCenter.default.removeObserver(mediaSelectionObserver)
        }
        mediaSelectionObserver = nil
        if let stalledObserver {
            NotificationCenter.default.removeObserver(stalledObserver)
        }
        stalledObserver = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let failedEndObserver {
            NotificationCenter.default.removeObserver(failedEndObserver)
        }
        failedEndObserver = nil
    }

    private func handlePlaybackEnded(completionPositionTicks: Int? = nil) {
        guard hasStartedPlayback, !playbackIsLive else { return }
        let completed = item
        let prefetched = nextUpItem
        let needsLookup = !isLocalPlayback && !nextEpisodeLookupFinished && completed.type == .episode
        let playlist = usesPlaylistOrder
        let shouldAutoplay = !playlist && PlaybackPreferences.autoPlaysNextEpisode && (prefetched != nil || needsLookup)
        #if os(visionOS)
            // Keep AVKit attached to the finished item until the successor is ready to replace it.
            let retainingPlayer = shouldAutoplay && !isFramePackedImmersivePlaybackActive
        #else
            let retainingPlayer = false
        #endif
        downloads?.deleteAfterCompletion(playingDownload)
        playingDownload = nil
        teardown(reportStopped: true, retainingPlayer: retainingPlayer, completionPositionTicks: completionPositionTicks)
        NextUpActivityStore.shared.recordCompletion(item: completed, scope: accountScope)
        if playlist {
            naturalCompletionRevision += 1
            return
        }
        guard shouldAutoplay else {
            didFinishPlayback = true
            return
        }

        let generation = preparationGeneration
        nextEpisodeTask = Task { [weak self] in
            guard let self else { return }
            var next = prefetched
            if next == nil, needsLookup {
                next = try? await PlaybackDeadline.run(for: .seconds(12)) {
                    try await Self.orderedEpisodeSuccessor(
                        after: completed, provider: self.session.mediaProvider, admits: self.contentPolicy().admits
                    )
                }
            }
            guard !Task.isCancelled, session.isActive, preparationGeneration == generation else { return }
            nextEpisodeTask = nil
            guard PlaybackPreferences.autoPlaysNextEpisode, let next, contentPolicy().admits(next) else {
                if retainingPlayer {
                    teardown(reportStopped: true)
                }
                didFinishPlayback = true
                return
            }
            item = next
            playbackIntent = PlaybackRequest(item: next)
            streamSelection = .none
            await prepare(replacingCurrentItem: retainingPlayer, isAutomaticEpisode: true)
        }
    }

    // MARK: - Immediate pause/resume reporting

    /// The 10-second progress tick is too slow for pause state — the server dashboard
    /// (and anything watching the session) would show "playing" for up to 10 s after a
    /// pause. Report transitions as they happen.
    private func installPauseObservation(on player: AVPlayer) {
        didReportPause = false
        pauseStateObservation?.invalidate()
        pauseStateObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in
                guard let self, self.session.isActive, self.player === player, self.state == .ready else { return }
                if status == .playing, !self.didObservePlaying {
                    self.didObservePlaying = true
                    self.hasStartedPlayback = true
                    self.playbackIntent.start = .automatic
                    self.playbackIntent.startPositionTicks = nil
                    if let context = self.reportContext {
                        self.reportPlaybackStart(context: context, player: player)
                    }
                    NextUpActivityStore.shared.recordPlayback(item: self.item, scope: self.accountScope)
                    self.finishFirstPlayingInterval()
                    let elapsed = self.startupRequestedAt.duration(to: .now)
                    let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                    DiagnosticsHub.shared.record(.playbackFirstPlaying(elapsedMilliseconds: milliseconds))
                    DiagnosticsHub.shared.record(.playbackStarted(usingTranscoding: self.isTranscodedPlayback, usingLocalFile: self.isLocalPlayback))
                }
                let reason: Int
                switch player.reasonForWaitingToPlay {
                case .toMinimizeStalls: reason = 1
                case .evaluatingBufferingRate: reason = 2
                case .noItemToPlay: reason = 3
                default: reason = 0
                }
                DiagnosticsHub.shared.record(.playbackTimeControl(
                    status: status.rawValue, reason: reason,
                    positionMilliseconds: self.currentPositionTicks() / 10000,
                    bufferEmpty: player.currentItem?.isPlaybackBufferEmpty ?? false,
                    likelyToKeepUp: player.currentItem?.isPlaybackLikelyToKeepUp ?? false
                ))
                switch status {
                case .paused where !self.didReportPause:
                    self.didReportPause = true
                    self.reportPlaybackProgress(positionTicks: self.currentPositionTicks(), isPaused: true)
                case .playing where self.didReportPause:
                    NextUpActivityStore.shared.recordPlayback(item: self.item, scope: self.accountScope)
                    self.didReportPause = false
                    self.reportPlaybackProgress(positionTicks: self.currentPositionTicks(), isPaused: false)
                default:
                    break
                }
            }
        }
    }

    private func addProgressObserver(player: AVPlayer) {
        let interval = CMTime(seconds: 10, preferredTimescale: 1)
        progressObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak player] time in
            MainActor.assumeIsolated {
                guard let self, let player, self.session.isActive, self.player === player, self.state == .ready else { return }
                self.reportPlaybackProgress(
                    positionTicks: PlaybackTime.ticks(fromSeconds: time.seconds),
                    isPaused: player.rate == 0
                )
                self.updateNextUpPrompt(time: time.seconds, player: player)
            }
        }
    }

    private func removeProgressObserver() {
        if let progressObserver {
            player?.removeTimeObserver(progressObserver)
        }
        progressObserver = nil
    }

    private func loadPlaybackSegments(itemID: String, player: AVPlayer) {
        let generation = preparationGeneration
        let provider = session.mediaProvider
        segmentTask = Task { [weak self, weak player] in
            // Segments are optional, including on older servers. Playback never waits for them.
            guard let segments = try? await provider.playbackSegments(for: itemID),
                  !segments.isEmpty, !Task.isCancelled, let self, let player,
                  session.isActive, generation == preparationGeneration else { return }
            playbackSegments = segments.sorted { $0.startTicks < $1.startTicks }
            updateSkipSegment(on: player)
            segmentObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self, weak player] _ in
                MainActor.assumeIsolated {
                    guard let self, let player, generation == self.preparationGeneration else { return }
                    self.updateSkipSegment(on: player)
                }
            }
        }
    }

    private func segmentDuration(on player: AVPlayer) -> Int? {
        let duration = PlaybackTime.ticks(fromSeconds: player.currentItem?.duration.seconds ?? 0)
        if duration > 0 {
            return duration
        }
        guard let duration = item.runTimeTicks, duration > 0 else { return nil }
        return duration
    }

    private func updateSkipSegment(on player: AVPlayer) {
        guard state == .ready, !isSkippingSegment, session.isActive,
              self.player === player, let duration = segmentDuration(on: player) else { return }
        let position = currentPositionTicks()
        let segment = playbackSegments.first { $0.destination(at: position, duration: duration) != nil }
        if availableSkipSegment != segment {
            availableSkipSegment = segment
        }
    }

    private func clearPlaybackSegments() {
        segmentTask?.cancel()
        segmentTask = nil
        if let segmentObserver {
            player?.removeTimeObserver(segmentObserver)
        }
        segmentObserver = nil
        playbackSegments = []
        availableSkipSegment = nil
        isSkippingSegment = false
    }

    private func currentPositionTicks() -> Int {
        guard let player else { return 0 }
        return PlaybackTime.ticks(fromSeconds: player.currentTime().seconds)
    }

    private func reportPlaybackStart(context: PlaybackReportContext, player: AVPlayer) {
        let ticks = currentPositionTicks()
        localProgress.checkpoint(itemID: context.itemID, positionTicks: ticks, scope: accountScope, writerToken: progressWriterToken, item: item, mediaSourceID: context.mediaSourceID)
        if isLocalPlayback {
            return
        }
        let provider = session.mediaProvider
        let paused = player.rate == 0
        session.playbackReports.enqueue(.start, sessionID: context.reportID, onFailure: handleReportFailure) {
            try await provider.reportPlaybackStart(context: context, positionTicks: ticks, isPaused: paused)
        }
    }

    private func reportPlaybackProgress(positionTicks: Int, isPaused: Bool) {
        guard session.isActive, hasStartedPlayback, var context = reportContext else { return }
        context.canSeek = !playbackIsLive && !(player?.currentItem?.seekableTimeRanges.isEmpty ?? true)
        localProgress.checkpoint(itemID: context.itemID, positionTicks: positionTicks, scope: accountScope, writerToken: progressWriterToken, item: item, mediaSourceID: context.mediaSourceID)
        if isLocalPlayback {
            return
        }
        let snapshot = context
        let provider = session.mediaProvider
        session.playbackReports.enqueue(.progress, sessionID: context.reportID, onFailure: handleReportFailure) {
            try await provider.reportPlaybackProgress(context: snapshot, positionTicks: positionTicks, isPaused: isPaused)
        }
    }

    private func reportPlaybackStopped(context: PlaybackReportContext, positionTicks: Int, resource: PlaybackResource? = nil) {
        localProgress.checkpoint(itemID: context.itemID, positionTicks: positionTicks, scope: accountScope, writerToken: progressWriterToken, item: item, mediaSourceID: context.mediaSourceID)
        if isLocalPlayback {
            playbackRefresh.markPlaybackProgressChanged()
            return
        }
        let session = self.session
        let provider = session.mediaProvider
        let refresh = playbackRefresh
        session.playbackReports.enqueue(.stop, sessionID: context.reportID, onFailure: handleReportFailure, completion: { reportSucceeded in
            // Jellyfin Stop already releases the live-stream consumer belonging to
            // this session. A second raw Close can decrement another consumer.
            // A lost Stop response is ambiguous: it may have released the
            // consumer already. Do not repeat that non-idempotent write.
            if let resource, resource.liveStreamID == nil {
                await Self.release(resource, provider: provider)
            } else if resource != nil, !reportSucceeded {
                DiagnosticsHub.shared.record(.playbackResourceCleanupUnconfirmed)
            }
        }) {
            try await provider.reportPlaybackStopped(context: context, positionTicks: positionTicks)
            session.libraryIntelligence.invalidateTasteSignals()
            refresh.markPlaybackProgressChanged()
        }
    }

    private func handleReportFailure(_ error: Error) {
        let failure = GusError(from: error)
        guard !failure.isCancellation else { return }
        failure.handleIfUnauthorized(session: session)
        logger.error("Playback report failed: \(failure.localizedDescription, privacy: .private)")
    }

    private static func release(_ resource: PlaybackResource, provider: any MediaProviderSession) async {
        do {
            try await PlaybackDeadline.run(for: .seconds(5)) { try await provider.releasePlaybackResource(resource) }
            DiagnosticsHub.shared.record(.playbackResourceCleanup(succeeded: true))
        } catch { DiagnosticsHub.shared.record(.playbackResourceCleanup(succeeded: false)) }
    }

    func recordFirstRenderReadiness(for nativeItem: AVPlayerItem) {
        guard session.isActive, hasPrimaryPlayer, player?.currentItem === nativeItem, !didObserveFirstRender else { return }
        didObserveFirstRender = true
        let elapsed = startupRequestedAt.duration(to: .now)
        DiagnosticsHub.shared.record(.playbackFirstRender(elapsedMilliseconds: Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)))
    }

    private func finishFirstPlayingInterval() {
        if let firstPlayingInterval {
            DiagnosticsHub.shared.endInterval("PlaybackFirstPlaying", firstPlayingInterval)
        }
        firstPlayingInterval = nil
    }

    private func effectiveStereoPresentation(
        requested: Stereo3DPresentation,
        resolution: PlaybackSourceResolution?
    ) -> Stereo3DPresentation {
        guard resolution?.stereoFallbackReason == nil else { return .native2D }
        if case .unsupported3D = requested {
            return .native2D
        }
        return requested
    }

    private func fallbackNotice(
        requested: Stereo3DPresentation,
        resolution: PlaybackSourceResolution?
    ) -> String? {
        if case .unsupported3D = requested {
            return String(
                localized: "3D not supported for this format - playing in 2D",
                comment: "Playback notice for unsupported stereoscopic video formats such as MVC"
            )
        }

        if resolution?.stereoFallbackReason != nil {
            return String(
                localized: "3D unavailable - playing in 2D",
                comment: "Playback notice when 3D direct play is unavailable and playback falls back to 2D"
            )
        }

        return nil
    }

    private func prefetchNextEpisode() {
        guard nextUpItem == nil, item.type == .episode, item.seriesID != nil else { return }
        let generation = preparationGeneration
        let playing = item
        nextEpisodeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await PlaybackDeadline.run(for: .seconds(20)) {
                    try await Self.orderedEpisodeSuccessor(
                        after: playing, provider: self.session.mediaProvider, admits: self.contentPolicy().admits
                    )
                }
                guard !Task.isCancelled, session.isActive, generation == preparationGeneration else { return }
                nextUpItem = result
                nextEpisodeLookupFinished = true
            } catch {
                guard !GusError(from: error).isCancellation else { return }
                logger.error("Next episode lookup failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Use the series browser's ordering, keeping the unfiltered successor so
    /// a restriction stops autoplay instead of silently skipping an episode.
    static func orderedEpisodeSuccessor(
        after episode: MediaItem,
        provider: any MediaProviderSession,
        admits: (MediaItem) -> Bool = { ContentRatingGate.admitsStored($0) }
    ) async throws -> MediaItem? {
        guard episode.type == .episode, let itemID = episode.id, let seriesID = episode.seriesID else { return nil }
        func episodes(in seasonID: String) async throws -> [MediaItem] {
            try await MediaPageLoader.collect { offset, size in
                try await provider.episodesPage(seriesID: seriesID, seasonID: seasonID, startIndex: offset, limit: size)
            }
        }

        // Episodes already carry their season ID. A same-season transition can
        // resolve with one request, even while the current episode is transcoding.
        var currentSeasonEpisodes: [MediaItem]?
        if let seasonID = episode.parentID, let seasonNumber = episode.parentIndexNumber, seasonNumber > 0 {
            let items = try await episodes(in: seasonID)
            currentSeasonEpisodes = items
            if let index = items.firstIndex(where: { $0.id == itemID }),
               let candidate = items.suffix(from: index + 1).first(where: { $0.type == .episode && $0.id != nil && $0.id != itemID })
            {
                return admits(candidate) ? candidate : nil
            }
        }

        let seasons = try await provider.seasons(seriesID: seriesID)
        guard let currentSeason = seasons.firstIndex(where: { $0.id != nil && $0.id == episode.parentID })
            ?? episode.parentIndexNumber.flatMap({ number in seasons.firstIndex(where: { $0.indexNumber == number }) })
        else { return nil }
        let currentIsSpecials = (seasons[currentSeason].indexNumber ?? episode.parentIndexNumber) == 0
        for index in currentSeason ..< seasons.endIndex {
            let season = seasons[index]
            if index != currentSeason {
                if currentIsSpecials {
                    break
                }
                if season.indexNumber == 0 {
                    continue
                }
            }
            guard let seasonID = season.id else { continue }
            let seasonEpisodes: [MediaItem]
            if seasonID == episode.parentID, let currentSeasonEpisodes {
                seasonEpisodes = currentSeasonEpisodes
            } else {
                seasonEpisodes = try await episodes(in: seasonID)
            }
            let candidates: ArraySlice<MediaItem>
            if index == currentSeason {
                guard let current = seasonEpisodes.firstIndex(where: { $0.id == itemID }) else { return nil }
                candidates = seasonEpisodes.suffix(from: current + 1)
            } else {
                candidates = seasonEpisodes[...]
            }
            if let candidate = candidates.first(where: { $0.type == .episode && $0.id != nil && $0.id != itemID }) {
                return admits(candidate) ? candidate : nil
            }
        }
        return nil
    }

    private func updateNextUpPrompt(time: Double, player: AVPlayer) {
        guard nextUpItem != nil, !isNextUpPromptVisible, time.isFinite else { return }
        let duration = player.currentItem?.duration.seconds ?? PlaybackTime.seconds(fromTicks: item.runTimeTicks ?? 0)
        guard duration.isFinite, duration > 0 else { return }
        if duration - time <= 60 || time / duration >= 0.92 {
            isNextUpPromptVisible = true
            if !usesPlaylistOrder, let next = nextUpItem, contentPolicy().admits(next) {
                let generation = preparationGeneration
                nowPlaying.setNextTrackCommand { [weak self] in
                    Task { @MainActor in
                        guard let self, self.session.isActive, self.preparationGeneration == generation,
                              self.isNextUpPromptVisible, !self.usesPlaylistOrder, self.nextUpItem?.id == next.id,
                              self.contentPolicy().admits(next) else { return }
                        await self.playNextUp()
                    }
                }
            }
        }
    }

    // MARK: - Audio session (no-op on macOS, which has no AVAudioSession)

    private func deactivateAudioSession() {
        PlaybackAudioSession.deactivate()
    }
}
