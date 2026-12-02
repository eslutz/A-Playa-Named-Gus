#if os(visionOS)
    import AVFoundation
    import SwiftUI

    struct CinemaPlaybackPresentation {
        let id = UUID()
        let owner: UUID
        let store: PlaybackStore
        let player: AVPlayer
        let title: String
        let stereoLayout: Stereo3DLayout
        let stereoRenderer: StereoFrameRenderer
        let returnToWindow: (Bool) -> Void
    }

    @MainActor @Observable
    final class CinemaModel {
        private(set) var isOpen = false
        private(set) var playbackPresentation: CinemaPlaybackPresentation?
        private(set) var isClosing = false
        private var openAttempt: UUID?

        func present(_ playback: CinemaPlaybackPresentation) {
            playbackPresentation?.stereoRenderer.invalidate()
            playbackPresentation = playback
        }

        func beginOpening() -> UUID? {
            guard !isOpen, !isClosing, openAttempt == nil, playbackPresentation != nil else { return nil }
            let attempt = UUID()
            openAttempt = attempt
            return attempt
        }

        /// An opening operation can finish after its media window has closed.
        /// Return true when that operation opened an empty space that needs dismissal.
        func finishOpening(_ attempt: UUID, opened: Bool) -> Bool {
            guard openAttempt == attempt else { return false }
            openAttempt = nil
            if !opened {
                releasePresentation(returnToWindow: true, openFailed: true)
            }
            return opened && playbackPresentation == nil && !isClosing
        }

        func immersiveDidAppear() {
            isOpen = true
        }

        func immersiveDidDisappear() {
            isOpen = false
            openAttempt = nil
            if !isClosing {
                releasePresentation(returnToWindow: true)
            }
        }

        func beginClosing(owner: UUID? = nil, returnToWindow: Bool = false) -> Bool {
            if let owner, playbackPresentation?.owner != owner {
                return false
            }
            releasePresentation(returnToWindow: returnToWindow)
            guard isOpen, !isClosing else { return false }
            isClosing = true
            return true
        }

        func finishClosing() {
            isClosing = false
            isOpen = false
        }

        private func releasePresentation(returnToWindow: Bool, openFailed: Bool = false) {
            let playback = playbackPresentation
            playbackPresentation = nil
            playback?.stereoRenderer.invalidate()
            if returnToWindow {
                playback?.returnToWindow(openFailed)
            }
        }
    }
#endif
