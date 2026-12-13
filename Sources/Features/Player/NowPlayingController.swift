import AVFoundation
import MediaPlayer

/// Feeds the system Now Playing transport from an `AVPlayer`.
///
/// Replaces Swiftfin's custom NowPlayable plumbing with `MPNowPlayingInfoCenter`
/// (title/artist/duration/elapsed) + `MPRemoteCommandCenter` (play/pause/seek), driven by
/// an `AVPlayer` periodic time observer. `MediaPlayer` is available on all five platforms.
@MainActor
final class NowPlayingController {
    /// `MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` are process-global, but the app
    /// has one controller per player store (video + audio). Tracking the active owner
    /// keeps a stopping controller from clearing transport state that another
    /// controller (e.g. video sitting in PiP while audio starts) has since claimed.
    private weak static var activeController: NowPlayingController?

    /// System commands follow the playback owner that most recently prepared a
    /// player. Weak links also cover tvOS video, where AVKit publishes Now Playing.
    private weak static var chapterOwner: NowPlayingController?
    private weak var chapterAudio: AudioPlayerStore?
    private weak var chapterVideo: PlaybackStore?
    private var chapterLease: SessionLease?
    private var chapterTimes: [Double] = []

    func bindChapters(audio: AudioPlayerStore? = nil, video: PlaybackStore? = nil, session: SessionStore) {
        #if !os(macOS)
            Self.chapterOwner = self
        #endif
        chapterAudio = audio
        chapterVideo = video
        chapterLease = session.lease
    }

    static func chapterPlayers(for session: SessionStore) -> (AudioPlayerStore?, PlaybackStore?) {
        guard session.isActive, let owner = chapterOwner, owner.chapterLease == session.lease else { return (nil, nil) }
        return (owner.chapterAudio, owner.chapterVideo)
    }

    private weak var player: AVPlayer?
    private var timeObserver: Any?
    private var seekableObservation: NSKeyValueObservation?
    private var isLive = false
    private var artworkTask: Task<Void, Never>?
    #if os(macOS)
        private var macActivation: (() -> Void)?
        private var macPlaybackObservation: NSKeyValueObservation?
    #endif

    static func makePlayer(item: AVPlayerItem? = nil) -> AVPlayer {
        #if os(macOS)
            return MacOwnedPlayer(playerItem: item)
        #else
            return AVPlayer(playerItem: item)
        #endif
    }

    nonisolated static func mediaType(for item: MediaItem) -> MPNowPlayingInfoMediaType {
        item.isAudioPlayable ? .audio : .video
    }

    func start(
        player: AVPlayer,
        item: MediaItem,
        isLive: Bool = false,
        artworkURL: URL?,
        fallbackArtworkURLs: [URL] = [],
        artworkSession: URLSession = .shared,
        onNextTrack: (() -> Void)? = nil,
        onPreviousTrack: (() -> Void)? = nil
    ) {
        #if os(macOS)
            let wasCurrentOwner = Self.activeController === self
            removeTimeObserver()
            (self.player as? MacOwnedPlayer)?.willRequestPlayback = nil
            self.player = player
            macActivation = { [weak self, weak player] in
                guard let self, let player else { return }
                let previous = Self.activeController
                Self.activeController = self
                Self.chapterOwner = self
                if previous !== self {
                    previous?.player?.pause()
                    previous?.artworkTask?.cancel()
                    previous?.removeTimeObserver()
                }
                self.publish(player: player, item: item, isLive: isLive, artworkURL: artworkURL, fallbackArtworkURLs: fallbackArtworkURLs, artworkSession: artworkSession, onNextTrack: onNextTrack, onPreviousTrack: onPreviousTrack)
            }
            (player as? MacOwnedPlayer)?.willRequestPlayback = { [weak self] in self?.claimMacPlayback() }
            // AVKit may request playback off the main thread. Observe its request as well.
            macPlaybackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak player] _, _ in
                Task { @MainActor in
                    guard let self, let player, self.player === player, player.timeControlStatus != .paused else { return }
                    self.claimMacPlayback()
                }
            }
            if wasCurrentOwner {
                macActivation?()
            }
        #else
            publish(player: player, item: item, isLive: isLive, artworkURL: artworkURL, fallbackArtworkURLs: fallbackArtworkURLs, artworkSession: artworkSession, onNextTrack: onNextTrack, onPreviousTrack: onPreviousTrack)
        #endif
    }

    #if os(macOS)
        /// A promo has no Now Playing metadata or transport of its own.
        static func pauseOwnerForPromotion() {
            activeController?.player?.pause()
        }

        private func claimMacPlayback() {
            guard Self.activeController !== self else { return }
            macActivation?()
        }
    #endif

    private func publish(
        player: AVPlayer,
        item: MediaItem,
        isLive: Bool,
        artworkURL: URL?,
        fallbackArtworkURLs: [URL],
        artworkSession: URLSession,
        onNextTrack: (() -> Void)?,
        onPreviousTrack: (() -> Void)?
    ) {
        removeTimeObserver()
        Self.activeController = self
        self.player = player
        self.isLive = isLive
        artworkTask?.cancel()

        chapterTimes = PlaybackChapter.seekTargets(for: item).map(\.seconds)
        var info: [String: Any] = [:]
        if !chapterTimes.isEmpty {
            info[MPNowPlayingInfoPropertyChapterCount] = chapterTimes.count
            info[MPNowPlayingInfoPropertyChapterNumber] = chapterTimes.lastIndex { $0 <= player.currentTime().seconds } ?? 0
        }
        info[MPMediaItemPropertyTitle] = item.displayTitle
        if let series = item.seriesName {
            info[MPMediaItemPropertyArtist] = series
        } else if let artist = item.albumArtist ?? (item.artists.isEmpty ? nil : item.artists.joined(separator: ", ")) {
            info[MPMediaItemPropertyArtist] = artist
        }
        if let album = item.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if !isLive, let ticks = item.runTimeTicks, ticks > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(ticks) / 10_000_000
        }
        info[MPNowPlayingInfoPropertyIsLiveStream] = isLive
        info[MPNowPlayingInfoPropertyMediaType] = Self.mediaType(for: item).rawValue
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.timeControlStatus == .playing ? Double(player.rate) : 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        loadArtwork(from: [artworkURL].compactMap { $0 } + fallbackArtworkURLs, session: artworkSession)

        configureRemoteCommands(for: player, isLive: isLive, onNextTrack: onNextTrack, onPreviousTrack: onPreviousTrack)
        seekableObservation = player.currentItem?.observe(\.seekableTimeRanges, options: [.initial, .new]) { [weak self, weak player] item, _ in
            Task { @MainActor in
                guard let self, let player, self.player === player, player.currentItem === item else { return }
                self.updateElapsed(player.currentTime().seconds, rate: Double(player.rate))
            }
        }

        let interval = CMTime(seconds: 1, preferredTimescale: 1)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak player] time in
            MainActor.assumeIsolated {
                self?.updateElapsed(time.seconds, rate: Double(player?.rate ?? 0))
            }
        }
    }

    func stop() {
        #if os(macOS)
            macPlaybackObservation?.invalidate()
            macPlaybackObservation = nil
            macActivation = nil
            (player as? MacOwnedPlayer)?.willRequestPlayback = nil
        #endif
        if Self.chapterOwner === self {
            Self.chapterOwner = nil
        }
        chapterTimes.removeAll()
        artworkTask?.cancel()
        artworkTask = nil
        removeTimeObserver()
        player = nil

        // Only the active owner may clear the global transport — another controller
        // may have taken over Now Playing since this one started.
        guard Self.activeController === self else { return }
        Self.activeController = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    private func removeTimeObserver() {
        seekableObservation?.invalidate()
        seekableObservation = nil
        if let timeObserver {
            player?.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
    }

    private func updateElapsed(_ seconds: Double, rate: Double) {
        guard Self.activeController === self else { return }
        let ranges = isLive ? player?.currentItem.map(Self.seekableRanges) ?? [] : []
        updateSeekCommands(enabled: !isLive || !ranges.isEmpty)
        guard seconds.isFinite else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        if !chapterTimes.isEmpty {
            info[MPNowPlayingInfoPropertyChapterNumber] = chapterTimes.lastIndex { $0 <= seconds } ?? 0
        }
        if isLive {
            if let start = ranges.first?.lowerBound, let end = ranges.map(\.upperBound).max() {
                info[MPMediaItemPropertyPlaybackDuration] = end - start
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = min(max(0, seconds - start), end - start)
            } else {
                info[MPMediaItemPropertyPlaybackDuration] = nil
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = 0
            }
        } else {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = seconds
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = player?.timeControlStatus == .playing ? rate : 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(from urls: [URL], session: URLSession) {
        guard !urls.isEmpty else { return }
        artworkTask = Task { [weak self] in
            for url in urls {
                guard !Task.isCancelled else { return }
                do {
                    let data: Data
                    if url.isFileURL {
                        data = try Data(contentsOf: url)
                    } else {
                        let result = try await session.data(from: url)
                        guard let response = result.1 as? HTTPURLResponse, (200 ..< 300).contains(response.statusCode), response.mimeType?.hasPrefix("image/") == true else { continue }
                        data = result.0
                    }
                    guard !Task.isCancelled else { return }
                    guard let artwork = NowPlayingArtworkFactory.artwork(from: data), let self, Self.activeController === self else { continue }
                    var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    info[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                    return
                } catch {
                    if Task.isCancelled || GusError(from: error).isCancellation {
                        return
                    }
                }
            }
        }
    }

    private func configureRemoteCommands(
        for player: AVPlayer,
        isLive: Bool,
        onNextTrack: (() -> Void)?,
        onPreviousTrack: (() -> Void)?
    ) {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.removeTarget(nil)
        center.playCommand.addTarget { [weak player] _ in
            guard let player else { return .noActionableNowPlayingItem }
            player.play()
            return .success
        }

        center.pauseCommand.removeTarget(nil)
        center.pauseCommand.addTarget { [weak player] _ in
            guard let player else { return .noActionableNowPlayingItem }
            player.pause()
            return .success
        }

        center.togglePlayPauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            guard let player else { return .noActionableNowPlayingItem }
            if player.rate == 0 {
                player.play()
            } else {
                player.pause()
            }
            return .success
        }

        updateSeekCommands(enabled: !isLive || !(player.currentItem.map(Self.seekableRanges) ?? []).isEmpty)
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.removeTarget(nil)
        center.skipForwardCommand.addTarget { [weak player] event in
            guard let player, let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            return Self.seek(player, seconds: player.currentTime().seconds + event.interval, isLive: isLive)
        }

        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.removeTarget(nil)
        center.skipBackwardCommand.addTarget { [weak player] event in
            guard let player, let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            return Self.seek(player, seconds: player.currentTime().seconds - event.interval, isLive: isLive)
        }

        // Lock screen / Control Center scrubber.
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let player, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            return Self.seek(player, seconds: event.positionTime, isLive: isLive, relativeToLiveWindow: true)
        }

        setNextTrackCommand(onNextTrack)

        center.previousTrackCommand.removeTarget(nil)
        center.previousTrackCommand.isEnabled = onPreviousTrack != nil
        if let onPreviousTrack {
            center.previousTrackCommand.addTarget { [weak self, weak player] _ in
                Task { @MainActor in
                    guard let self, let player, Self.activeController === self, self.player === player else { return }
                    onPreviousTrack()
                }
                return .success
            }
        }
    }

    private func updateSeekCommands(enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.isEnabled = enabled
        center.skipBackwardCommand.isEnabled = enabled
        center.changePlaybackPositionCommand.isEnabled = enabled
    }

    nonisolated static func seekableRanges(_ item: AVPlayerItem) -> [ClosedRange<Double>] {
        item.seekableTimeRanges.compactMap { value in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite, start < end else { return nil }
            return start ... end
        }.sorted { $0.lowerBound < $1.lowerBound }
    }

    nonisolated static func clampedLiveSeek(_ seconds: Double, to ranges: [ClosedRange<Double>]) -> Double? {
        guard seconds.isFinite else { return nil }
        return ranges.map { min(max(seconds, $0.lowerBound), $0.upperBound) }
            .min { abs($0 - seconds) < abs($1 - seconds) }
    }

    private nonisolated static func seek(
        _ player: AVPlayer,
        seconds: Double,
        isLive: Bool,
        relativeToLiveWindow: Bool = false
    ) -> MPRemoteCommandHandlerStatus {
        guard let item = player.currentItem, seconds.isFinite else { return .noActionableNowPlayingItem }
        let target: Double
        if isLive {
            let ranges = seekableRanges(item)
            let origin = relativeToLiveWindow ? ranges.first?.lowerBound ?? 0 : 0
            guard let clamped = clampedLiveSeek(seconds + origin, to: ranges) else { return .commandFailed }
            target = clamped
        } else {
            let duration = item.duration.seconds
            target = max(0, duration.isFinite && duration >= 0 ? min(seconds, duration) : seconds)
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        return .success
    }

    /// A late eligibility update from a video window must never replace a newer
    /// audio queue's Next command. tvOS video lets AVKit own the transport.
    func setNextTrackCommand(_ action: (() -> Void)?) {
        guard Self.activeController === self else { return }
        let command = MPRemoteCommandCenter.shared().nextTrackCommand
        command.removeTarget(nil)
        command.isEnabled = action != nil
        if let action {
            command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self, Self.activeController === self else { return }
                    action()
                }
                return .success
            }
        }
    }
}

#if os(macOS)
    /// Keeps AVPlayerView controls, keyboard commands and Picture in Picture on the
    /// same ownership path as the app's audio controls and AVPlayer rate changes.
    private final nonisolated class MacOwnedPlayer: AVPlayer {
        @MainActor var willRequestPlayback: (() -> Void)?

        override func play() {
            requestOwnershipOnMainThread()
            super.play()
        }

        override func playImmediately(atRate rate: Float) {
            if rate != 0 {
                requestOwnershipOnMainThread()
            }
            super.playImmediately(atRate: rate)
        }

        override var rate: Float {
            get { super.rate }
            set {
                if newValue != 0 {
                    requestOwnershipOnMainThread()
                }
                super.rate = newValue
            }
        }

        private func requestOwnershipOnMainThread() {
            if Thread.isMainThread {
                MainActor.assumeIsolated { willRequestPlayback?() }
            }
        }
    }
#endif
