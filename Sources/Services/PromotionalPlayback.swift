import AVFoundation
import Observation

enum PlaybackSkipAction: Equatable, Identifiable {
    case segment(PlaybackSegment)
    case clip(UUID)
    case promotions(UUID)

    var title: String {
        switch self {
        case let .segment(segment): segment.title
        case .clip: String(localized: "Skip Clip", comment: "Skip the current promotional clip")
        case .promotions: String(localized: "Skip Promotions", comment: "Continue directly to the movie or episode")
        }
    }

    var id: String {
        switch self {
        case let .segment(segment): segment.accessibilityIdentifier
        case .clip: "VideoPlayer.skipClip"
        case .promotions: "VideoPlayer.skipPromotions"
        }
    }
}

@MainActor
@Observable
final class PromotionalPlayback {
    let attemptID = UUID()
    private(set) var isShowingClip = false
    private(set) var resumeFeature = true
    private var finishClip: (() -> Void)?
    private var player: AVPlayer?
    private var played = false
    private var isRetired = false

    var actions: [PlaybackSkipAction] {
        guard !isRetired else { return [] }
        if isShowingClip {
            return [.clip(attemptID), .promotions(attemptID)]
        }
        return [.promotions(attemptID)]
    }

    func skipClip() {
        guard isShowingClip else { return }
        preservePause()
        finishClip?()
        isShowingClip = false
    }

    func retire() {
        preservePause()
        finishClip?()
        isRetired = true
        isShowingClip = false
    }

    private func preservePause() {
        if player?.timeControlStatus == .paused {
            resumeFeature = false
        }
    }

    func play(
        _ item: AVPlayerItem, on player: AVPlayer, startupTime: Duration,
        onAttached: () -> Void, onStarted: @escaping @MainActor () -> Void
    ) async {
        guard !Task.isCancelled, !isRetired else { return }
        played = false
        self.player = player
        player.replaceCurrentItem(with: item)
        isShowingClip = true
        onAttached()

        let (events, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(8))
        finishClip = {
            continuation.finish()
        }
        let status = item.observe(\.status, options: [.initial, .new]) { item, _ in
            if item.status == .failed {
                continuation.finish()
            }
        }
        let timeControl = player.observe(\.timeControlStatus, options: [.new]) { player, _ in
            continuation.yield(.status(player.timeControlStatus))
        }
        let progress = player.addBoundaryTimeObserver(
            forTimes: [NSValue(time: CMTime(value: 1, timescale: 100))], queue: .main
        ) {
            continuation.yield(.started)
        }
        let center = NotificationCenter.default
        let end = [
            AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification,
        ].map { name in
            center.addObserver(forName: name, object: item, queue: nil) { _ in continuation.finish() }
        }

        var timeout: Task<Void, Never>? = Self.timeout(after: startupTime, continuation: continuation)
        defer {
            timeout?.cancel()
            continuation.finish()
            status.invalidate()
            timeControl.invalidate()
            player.removeTimeObserver(progress)
            end.forEach(center.removeObserver)
            if player.currentItem === item {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            finishClip = nil
            self.player = nil
            isShowingClip = false
        }

        #if os(macOS)
            NowPlayingController.pauseOwnerForPromotion()
        #endif
        player.play()
        for await event in events {
            guard !Task.isCancelled, !isRetired, isShowingClip, player.currentItem === item else { return }
            switch event {
            case .started:
                guard !played else { continue }
                played = true
                onStarted()
                timeout?.cancel()
                timeout = nil
                if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                    timeout = Self.timeout(after: .seconds(5), continuation: continuation)
                }
            case let .status(state):
                // A user pause is not a stall, even before the first rendered frame.
                if state == .paused {
                    timeout?.cancel()
                    timeout = nil
                } else if !played {
                    if timeout == nil {
                        timeout = Self.timeout(after: startupTime, continuation: continuation)
                    }
                } else if state == .waitingToPlayAtSpecifiedRate {
                    if timeout == nil {
                        timeout = Self.timeout(after: .seconds(5), continuation: continuation)
                    }
                } else {
                    timeout?.cancel()
                    timeout = nil
                }
            }
        }
    }

    private enum Event: Sendable {
        case started
        case status(AVPlayer.TimeControlStatus)
    }

    private static func timeout(after duration: Duration, continuation: AsyncStream<Event>.Continuation) -> Task<Void, Never> {
        Task {
            do { try await Task.sleep(for: duration) } catch { return }
            continuation.finish()
        }
    }
}
