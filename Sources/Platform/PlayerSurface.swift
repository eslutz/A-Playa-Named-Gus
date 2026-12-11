import AVKit
import SwiftUI
#if os(macOS)
    import OSLog
#endif

#if os(tvOS) || os(visionOS)
    @MainActor
    private func skipAction(for action: PlaybackSkipAction, store: PlaybackStore) -> UIAction {
        UIAction(title: action.title, identifier: UIAction.Identifier(action.id)) { [weak store] _ in
            Task { await store?.skip(action) }
        }
    }
#endif

#if os(tvOS)
    /// tvOS-native `AVPlayerViewController`, which provides the full focus-engine
    /// transport and embedded-track menus. Server-only audio/subtitle choices and
    /// chapters use the transport bar's custom menus when AVKit cannot expose them.
    struct TVPlayerSurface: UIViewControllerRepresentable {
        let player: AVPlayer
        let store: PlaybackStore
        let controlsEnabled: Bool
        let onSelectSource: (PlaybackStore.SourceOption) -> Void

        func makeUIViewController(context: Context) -> AVPlayerViewController {
            let controller = AVPlayerViewController()
            controller.player = player
            controller.showsPlaybackControls = controlsEnabled
            controller.view.isUserInteractionEnabled = controlsEnabled
            controller.delegate = context.coordinator
            context.coordinator.installChannelControls(on: controller.view)
            controller.allowsPictureInPicturePlayback = false
            // tvOS AVKit always owns system video transport; its publishing toggle is unavailable.
            controller.appliesPreferredDisplayCriteriaAutomatically = true
            let info = UIHostingController(rootView: TVPlaybackInfo(store: store))
            info.title = String(localized: "Playback Details")
            info.preferredContentSize = CGSize(width: 1600, height: 500)
            controller.customInfoViewControllers = [info]
            context.coordinator.update(controller: controller, surface: self)
            return controller
        }

        func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
            controller.showsPlaybackControls = controlsEnabled
            controller.view.isUserInteractionEnabled = controlsEnabled
            if controller.player !== player {
                controller.player = player
            }
            context.coordinator.update(controller: controller, surface: self)
            if let info = controller.customInfoViewControllers.first as? UIHostingController<TVPlaybackInfo> {
                info.rootView = TVPlaybackInfo(store: store)
            }
        }

        static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
            coordinator.cancel()
            controller.player?.pause()
            controller.player = nil
            controller.delegate = nil
            controller.customInfoViewControllers = []
            controller.transportBarCustomMenuItems = []
            controller.contextualActions = []
        }

        func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        @MainActor final class Coordinator: NSObject, @MainActor AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {
            private weak var store: PlaybackStore?
            private let renderer = NativeRenderObserver()
            private var channelControlsEnabled = false
            private var presentedSkipActions: [PlaybackSkipAction] = []

            func installChannelControls(on view: UIView) {
                for direction in TVPageDirection.allCases {
                    let recognizer = TVPagePressRecognizer(direction: direction, target: self, action: #selector(changeChannel(_:)))
                    recognizer.delegate = self
                    view.addGestureRecognizer(recognizer)
                }
            }

            func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
                channelControlsEnabled && store?.canTuneAdjacentChannel == true
            }

            @objc private func changeChannel(_ recognizer: TVPagePressRecognizer) {
                store?.tuneAdjacentChannel(recognizer.direction)
            }

            func playerViewController(_ controller: AVPlayerViewController, didSelect mediaSelectionOption: AVMediaSelectionOption?, in mediaSelectionGroup: AVMediaSelectionGroup) {
                guard let current = controller.player?.currentItem, current === item, store?.player?.currentItem === current,
                      current.currentMediaSelection.selectedMediaOption(in: mediaSelectionGroup) == mediaSelectionOption
                else { return }
                store?.recordNativeTrackSelection(option: mediaSelectionOption, group: mediaSelectionGroup)
            }

            private var task: Task<Void, Never>?
            private var item: AVPlayerItem?
            private var nativeAudio = false
            private var nativeSubtitles = false

            func update(controller: AVPlayerViewController, surface: TVPlayerSurface) {
                store = surface.store
                channelControlsEnabled = surface.controlsEnabled
                renderer.bind(controller: controller, player: surface.player, store: surface.store)
                let actions = surface.controlsEnabled ? surface.store.skipActions : []
                if presentedSkipActions != actions {
                    presentedSkipActions = actions
                    controller.contextualActions = actions.map { skipAction(for: $0, store: surface.store) }
                }
                guard item !== surface.player.currentItem else {
                    controller.transportBarCustomMenuItems = surface.transportMenuItems(nativeAudio: nativeAudio, nativeSubtitles: nativeSubtitles)
                    return
                }
                item = surface.player.currentItem
                nativeAudio = false
                nativeSubtitles = false
                controller.transportBarCustomMenuItems = surface.transportMenuItems(nativeAudio: false, nativeSubtitles: false)
                task?.cancel()
                task = Task { [weak self, weak controller] in
                    let audio = await surface.store.hasNativeTrackSelection(kind: .audio)
                    let subtitles = await surface.store.hasNativeTrackSelection(kind: .subtitle)
                    guard !Task.isCancelled, let self, let controller else { return }
                    nativeAudio = audio
                    nativeSubtitles = subtitles
                    controller.transportBarCustomMenuItems = surface.transportMenuItems(nativeAudio: audio, nativeSubtitles: subtitles)
                }
            }

            func cancel() {
                channelControlsEnabled = false
                task?.cancel(); task = nil; item = nil
                renderer.cancel()
            }
        }

        private func transportMenuItems(nativeAudio: Bool, nativeSubtitles: Bool) -> [UIMenuElement] {
            let store = store
            if store.isPresentingPromotion {
                return store.skipActions.map { skipAction(for: $0, store: store) }
            }
            var menus: [UIMenuElement] = []

            let audioOptions = store.audioOptions
            if audioOptions.count > 1, !nativeAudio {
                menus.append(UIMenu(
                    title: String(localized: "Audio", comment: "Player audio track menu"),
                    image: UIImage(systemName: "waveform"),
                    options: .singleSelection,
                    children: [UIAction(title: String(localized: "Automatic"), state: store.audioMenuSelection == .automatic ? .on : .off) { _ in
                        Task { await store.selectAudioStream(index: nil) }
                    }] + audioOptions.map { option in
                        UIAction(
                            title: option.title,
                            state: store.audioMenuSelection == .stream(option.id) ? .on : .off
                        ) { _ in
                            Task { await store.selectAudioStream(index: option.id) }
                        }
                    }
                ))
            }

            let subtitleOptions = store.subtitleOptions
            if !subtitleOptions.isEmpty, !nativeSubtitles {
                let automatic = UIAction(title: String(localized: "Automatic"), state: store.subtitleMenuSelection == .automatic ? .on : .off) { _ in
                    Task { await store.selectAutomaticSubtitles() }
                }
                let off = UIAction(
                    title: String(localized: "Off", comment: "Subtitles off"),
                    state: store.subtitleMenuSelection == .off ? .on : .off
                ) { _ in
                    Task { await store.selectSubtitleStream(index: nil) }
                }
                let options = subtitleOptions.map { option in
                    UIAction(
                        title: option.title,
                        state: store.subtitleMenuSelection == .stream(option.id) ? .on : .off
                    ) { _ in
                        Task { await store.selectSubtitleStream(index: option.id) }
                    }
                }
                menus.append(UIMenu(
                    title: String(localized: "Subtitles", comment: "Player subtitles menu"),
                    image: UIImage(systemName: "captions.bubble"),
                    options: .singleSelection,
                    children: [automatic, off] + options
                ))
            }

            // AVKit explicitly supports only flat UIMenus, not nested menus.
            if store.mediaSourceOptions.count > 1 {
                menus.insert(UIMenu(title: String(localized: "Version"), image: UIImage(systemName: "film.stack"), children: store.mediaSourceOptions.map { source in
                    UIAction(title: source.title, state: source.id == store.selectedMediaSourceID ? .on : .off) { _ in onSelectSource(source) }
                }), at: 0)
            }

            let chapters = store.chapterTargets
            if !chapters.isEmpty {
                menus.append(UIMenu(
                    title: String(localized: "Chapters", comment: "Player chapters menu"),
                    image: UIImage(systemName: "list.bullet"),
                    children: chapters.map { chapter in
                        UIAction(title: chapter.title) { _ in
                            Task { await store.seek(to: chapter) }
                        }
                    }
                ))
            }

            if store.nextUpItem != nil, !store.usesPlaylistOrder {
                menus.append(UIAction(title: String(localized: "Next Episode"), image: UIImage(systemName: "forward.end")) { _ in
                    Task { await store.playNextUp() }
                })
            }
            return menus
        }
    }

#elseif os(iOS)
    /// Present the AVKit controller itself so the system owns fullscreen chrome and dismissal.
    struct IOSFullscreenPlayer: UIViewControllerRepresentable {
        let store: PlaybackStore?
        let player: AVPlayer?
        let isReady: Bool
        let skipActions: [PlaybackSkipAction]
        let needsRecovery: Bool
        let didFinish: Bool
        let notice: String?
        let dismissNotice: () -> Void
        let close: () -> Void
        let teardown: () -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        func makeUIViewController(context: Context) -> PresentationAnchor {
            let anchor = PresentationAnchor()
            anchor.appearance = { [weak coordinator = context.coordinator] in coordinator?.scheduleUpdate() }
            context.coordinator.anchor = anchor
            return anchor
        }

        func updateUIViewController(_ anchor: PresentationAnchor, context: Context) {
            context.coordinator.surface = self
            context.coordinator.scheduleUpdate()
        }

        static func dismantleUIViewController(_ anchor: PresentationAnchor, coordinator: Coordinator) {
            coordinator.detach()
        }

        final class PresentationAnchor: UIViewController {
            var appearance: (() -> Void)?

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                appearance?()
            }
        }

        final class Coordinator: NSObject, @MainActor AVPlayerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
            weak var anchor: PresentationAnchor?
            var surface: IOSFullscreenPlayer?

            private let renderObserver = NativeRenderObserver()
            private var controller: AVPlayerViewController?
            private var isPresenting = false
            private var isRecovering = false
            private var isInPictureInPicture = false
            private var displayedNotice: String?
            private var finished = false
            private var updateScheduled = false
            private var skipButton: UIHostingController<PlaybackSkipButtons>?
            private var skipBoundsObservation: NSKeyValueObservation?
            private var displayedSkipActions: [PlaybackSkipAction] = []

            func scheduleUpdate() {
                guard !finished, !updateScheduled else { return }
                updateScheduled = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    updateScheduled = false
                    updatePresentation()
                }
            }

            private func updatePresentation() {
                guard !finished, let anchor, let surface, !isPresenting, !isRecovering else { return }
                if surface.didFinish {
                    finished = true
                    if let controller, controller.presentingViewController != nil {
                        controller.dismiss(animated: false, completion: surface.close)
                    } else {
                        surface.close()
                    }
                    return
                }
                if let controller {
                    if surface.needsRecovery, !isInPictureInPicture, controller.presentingViewController != nil {
                        isRecovering = true
                        controller.dismiss(animated: false) { [weak self] in
                            self?.finishRecovery()
                        }
                    } else if controller.presentingViewController == nil {
                        if !isInPictureInPicture {
                            finishFromNativeDismissal()
                        }
                    } else if let store = surface.store, let player = surface.player {
                        if controller.player !== player {
                            controller.player = player
                        }
                        controller.allowsPictureInPicturePlayback = !store.isPresentingPromotion
                        controller.canStartPictureInPictureAutomaticallyFromInline = !store.isPresentingPromotion
                        renderObserver.bind(controller: controller, player: player, store: store)
                        updateSkipButton(on: controller, store: store)
                        presentNoticeIfNeeded(on: controller)
                    }
                    return
                }

                guard !surface.needsRecovery, surface.isReady, let store = surface.store,
                      let player = surface.player, anchor.viewIfLoaded?.window != nil,
                      let presenter = anchor.parent, presenter.presentedViewController == nil else { return }
                let playerController = AVPlayerViewController()
                // Keep the SwiftUI owner mounted while AVKit covers the screen.
                // It drives queued-item preparation and playback recovery.
                playerController.modalPresentationStyle = .overFullScreen
                playerController.modalPresentationCapturesStatusBarAppearance = true
                playerController.player = player
                playerController.allowsPictureInPicturePlayback = !store.isPresentingPromotion
                playerController.canStartPictureInPictureAutomaticallyFromInline = !store.isPresentingPromotion
                // NowPlayingController owns publishing across all Gus video entry points.
                playerController.updatesNowPlayingInfoCenter = false
                playerController.delegate = self
                controller = playerController
                renderObserver.bind(controller: playerController, player: player, store: store)
                updateSkipButton(on: playerController, store: store)
                present(playerController, from: presenter)
            }

            private func updateSkipButton(on controller: AVPlayerViewController, store: PlaybackStore) {
                let actions = isInPictureInPicture ? [] : surface?.skipActions ?? []
                guard actions != displayedSkipActions else { return }
                removeSkipButton()
                guard !actions.isEmpty else { return }

                // iOS has no AVKit contextual-action API. Add an interactive system
                // button to the fullscreen view, leaving AVKit's own chrome in place.
                let host = UIHostingController(rootView: PlaybackSkipButtons(actions: actions, store: store))
                host.sizingOptions = .intrinsicContentSize
                let button = host.view!
                button.backgroundColor = .clear
                button.translatesAutoresizingMaskIntoConstraints = false
                controller.addChild(host)
                controller.view.addSubview(button)
                let safeArea = controller.view.safeAreaLayoutGuide
                let pictureRight = button.rightAnchor.constraint(equalTo: controller.view.leftAnchor)
                let pictureBottom = button.bottomAnchor.constraint(equalTo: controller.view.topAnchor)
                pictureRight.priority = .defaultHigh
                pictureBottom.priority = .defaultHigh
                NSLayoutConstraint.activate([
                    pictureRight,
                    pictureBottom,
                    button.rightAnchor.constraint(lessThanOrEqualTo: safeArea.rightAnchor, constant: -PlaybackSkipButtons.edgeInset),
                    button.leftAnchor.constraint(greaterThanOrEqualTo: safeArea.leftAnchor, constant: PlaybackSkipButtons.edgeInset),
                    button.topAnchor.constraint(greaterThanOrEqualTo: safeArea.topAnchor, constant: PlaybackSkipButtons.edgeInset),
                    // A full-bleed picture can extend behind the native transport.
                    button.bottomAnchor.constraint(lessThanOrEqualTo: safeArea.bottomAnchor, constant: -PlaybackSkipButtons.transportClearance),
                ])
                host.didMove(toParent: controller)
                displayedSkipActions = actions
                skipButton = host
                button.isHidden = true
                let updateSkipPosition: @MainActor @Sendable () -> Void = { [weak self, weak host, weak controller] in
                    guard let host, let controller, self?.skipButton === host else { return }
                    let picture = controller.videoBounds
                    button.isHidden = picture.isEmpty && !store.isPresentingPromotion
                    let target = picture.isEmpty ? controller.view.bounds : picture
                    pictureRight.constant = target.maxX - PlaybackSkipButtons.edgeInset
                    pictureBottom.constant = target.maxY - PlaybackSkipButtons.edgeInset
                }
                skipBoundsObservation = controller.observe(\.videoBounds, options: [.initial, .new]) { _, _ in
                    Task { @MainActor in updateSkipPosition() }
                }
            }

            private func removeSkipButton() {
                skipBoundsObservation?.invalidate()
                skipBoundsObservation = nil
                skipButton?.willMove(toParent: nil)
                skipButton?.view.removeFromSuperview()
                skipButton?.removeFromParent()
                skipButton = nil
                displayedSkipActions = []
            }

            private func present(_ controller: AVPlayerViewController, from presenter: UIViewController, completion: (() -> Void)? = nil) {
                isPresenting = true
                controller.presentationController?.delegate = self
                presenter.present(controller, animated: false) { [weak self] in
                    self?.isPresenting = false
                    completion?()
                    self?.scheduleUpdate()
                }
            }

            private func finishRecovery() {
                removeSkipButton()
                controller?.delegate = nil
                controller?.player = nil
                controller = nil
                displayedNotice = nil
                renderObserver.cancel()
                isRecovering = false
                scheduleUpdate()
            }

            private func finishFromNativeDismissal() {
                guard !finished, !isRecovering, !isInPictureInPicture else { return }
                finished = true
                surface?.close()
            }

            private func presentNoticeIfNeeded(on controller: AVPlayerViewController) {
                guard let surface, let notice = surface.notice, notice != displayedNotice,
                      controller.viewIfLoaded?.window != nil, controller.presentedViewController == nil else { return }
                displayedNotice = notice
                let alert = UIAlertController(title: String(localized: "Playback Notice"), message: notice, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
                    self?.displayedNotice = nil
                    surface.dismissNotice()
                })
                controller.present(alert, animated: true)
            }

            func detach() {
                finished = true
                let teardown = surface?.teardown
                surface = nil
                renderObserver.cancel()
                removeSkipButton()
                if let controller {
                    controller.delegate = nil
                    controller.player = nil
                    self.controller = nil
                    if controller.presentingViewController != nil, !controller.isBeingDismissed {
                        controller.dismiss(animated: false)
                    }
                }
                Task { @MainActor in teardown?() }
            }

            func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
                scheduleUpdate()
            }

            func playerViewController(_ playerViewController: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator) {
                coordinator.animate(alongsideTransition: nil) { [weak self] context in
                    if !context.isCancelled {
                        self?.scheduleUpdate()
                    }
                }
            }

            func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ playerViewController: AVPlayerViewController) -> Bool {
                false
            }

            func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
                isInPictureInPicture = true
                surface?.store?.setPictureInPictureActive(true)
                removeSkipButton()
            }

            func playerViewController(_ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error) {
                isInPictureInPicture = false
                surface?.store?.setPictureInPictureActive(false)
                scheduleUpdate()
            }

            func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
                isInPictureInPicture = false
                surface?.store?.setPictureInPictureActive(false)
                scheduleUpdate()
            }

            func playerViewController(_ playerViewController: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
                guard !finished, surface?.needsRecovery == false else {
                    completionHandler(false)
                    return
                }
                if playerViewController.presentingViewController != nil {
                    completionHandler(true)
                } else if let anchor, anchor.viewIfLoaded?.window != nil,
                          let presenter = anchor.parent, presenter.presentedViewController == nil
                {
                    present(playerViewController, from: presenter) { completionHandler(true) }
                } else {
                    completionHandler(false)
                }
            }
        }
    }

#elseif os(visionOS)
    /// Live channels keep a visible native renderer in the originating window
    /// while AVKit opens the expanded experience and the tuner supplies video.
    struct VisionPlayerSurface: UIViewControllerRepresentable {
        let store: PlaybackStore
        let playlists: SavedMediaStore?
        let close: () -> Void

        func makeUIViewController(context _: Context) -> PresentationAnchor {
            let anchor = PresentationAnchor()
            anchor.embedsLivePlayer = store.item.type == .liveChannel
            let controller = anchor.playerController
            controller.allowsPictureInPicturePlayback = false
            controller.canStartPictureInPictureAutomaticallyFromInline = false
            controller.updatesNowPlayingInfoCenter = false
            controller.appliesPreferredDisplayCriteriaAutomatically = true
            controller.experienceController.allowedExperiences = .recommended(including: [.expanded, .immersive])
            controller.experienceController.delegate = anchor
            return anchor
        }

        func updateUIViewController(_ anchor: PresentationAnchor, context _: Context) {
            anchor.close = close
            let currentPlayer = store.player
            let isReady = store.state == .ready
            let skipActions = store.skipActions
            let hasDetails = store.isPresentingPromotion || isReady || store.hasSupplementalPlaybackOptions || store.isSpatialPlaybackActive ||
                store.stereoFallbackNotice != nil || store.trackSelectionNotice != nil || playlists?.errorMessage != nil

            // AVKit publishes changes to its own SwiftUI controls when its player
            // changes. Bind outside the representable's update transaction.
            anchor.bindingUpdate?.cancel()
            anchor.bindingUpdate = Task { @MainActor [weak anchor] in
                guard !Task.isCancelled, let anchor else { return }
                let controller = anchor.playerController
                // Once attached, keep the same player during in-place item preparation.
                let retainsPlayer = currentPlayer != nil && controller.player === currentPlayer
                let player = (isReady || retainsPlayer || anchor.embedsLivePlayer ? currentPlayer : nil) ?? anchor.waitingPlayer
                if controller.player !== player {
                    controller.player = player
                }
                if anchor.skipActions != skipActions {
                    anchor.skipActions = skipActions
                    controller.contextualActions = skipActions.map { skipAction(for: $0, store: store) }
                }
                if hasDetails, controller.customInfoViewControllers.isEmpty {
                    let info = UIHostingController(rootView: VisionPlaybackDetails(store: store, playlists: playlists))
                    info.title = String(localized: "Playback Details")
                    info.preferredContentSize = CGSize(width: 440, height: 220)
                    controller.customInfoViewControllers = [info]
                } else if !hasDetails, !controller.customInfoViewControllers.isEmpty {
                    controller.customInfoViewControllers = []
                }
            }
        }

        static func dismantleUIViewController(_ anchor: PresentationAnchor, coordinator _: Void) {
            anchor.detach()
        }

        final class PresentationAnchor: UIViewController, AVExperienceController.Delegate {
            let playerController = AVPlayerViewController()
            let waitingPlayer = AVPlayer()
            var bindingUpdate: Task<Void, Never>?
            var skipActions: [PlaybackSkipAction] = []
            var close: (() -> Void)?
            private var opening: Task<Void, Never>?

            var embedsLivePlayer = false

            override func viewDidLoad() {
                super.viewDidLoad()
                guard embedsLivePlayer else { return }
                addChild(playerController)
                playerController.view.frame = view.bounds
                playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.addSubview(playerController.view)
                playerController.didMove(toParent: self)
            }

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                guard opening == nil, let scene = view.window?.windowScene else { return }
                let experience = playerController.experienceController
                experience.configuration.placement = .over(scene: scene)
                experience.configuration.expanded.fallbackPlacement = .over(scene: scene)
                opening = Task { [weak self] in
                    let result = await experience.transition(to: .expanded)
                    guard !Task.isCancelled, let self, close != nil, result != .completed else { return }
                    // Back can end the native loading presentation before expansion
                    // completes. Retire the request just as we do after playback.
                    close?()
                }
            }

            func experienceController(_: AVExperienceController, didChangeTransitionContext context: AVExperienceController.TransitionContext) {
                if context.toExperience == .embedded, context.status == .finished(result: .completed) {
                    // Return to the originating channel or detail view on native dismissal.
                    close?()
                }
            }

            func experienceController(_: AVExperienceController, prepareForTransitionUsing _: AVExperienceController.TransitionContext) async {}
            func experienceController(_: AVExperienceController, didChangeAvailableExperiences _: AVExperienceController.Experiences) {}

            func detach() {
                close = nil
                playerController.experienceController.delegate = nil
                bindingUpdate?.cancel()
                playerController.contextualActions = []
                let opening = opening
                opening?.cancel()
                Task { [playerController, waitingPlayer] in
                    // AVKit waits for an item while opening. If resolution ends
                    // without a stream, finish that wait with an empty timeline.
                    if playerController.player === waitingPlayer {
                        waitingPlayer.replaceCurrentItem(with: AVPlayerItem(asset: AVMutableComposition()))
                    }
                    await opening?.value
                    playerController.player = nil
                    let experience = playerController.experienceController
                    if experience.experience != .embedded {
                        await experience.transition(to: .embedded)
                    }
                }
            }
        }
    }

    private struct VisionPlaybackDetails: View {
        let store: PlaybackStore
        let playlists: SavedMediaStore?
        @State private var pendingSource: PlaybackStore.SourceOption?

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.isPresentingPromotion {
                        ForEach(store.skipActions) { action in
                            Button(action.title) { Task { await store.skip(action) } }
                                .accessibilityIdentifier(action.id)
                        }
                    } else {
                        primaryDetails
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .playbackSourceConfirmation($pendingSource, store: store)
        }

        @ViewBuilder private var primaryDetails: some View {
            LabeledContent("Delivery", value: store.playbackDeliveryTitle)
            if let format = store.sourceVideoStream?.displayTitle {
                LabeledContent("Video", value: format)
            }
            if store.isSpatialPlaybackActive {
                Label("Spatial", systemImage: "view.3d")
            }
            if let notice = store.stereoFallbackNotice {
                Label(notice, systemImage: "info.circle")
            }
            if let notice = store.trackSelectionNotice {
                Text(notice)
                Button("OK") { store.trackSelectionNotice = nil }
            }
            if let playlists {
                SavedPlaylistErrorBanner().environment(playlists)
            }
            if store.hasSupplementalPlaybackOptions {
                PlaybackOptionsMenu(store: store, pendingSource: $pendingSource)
            }
        }
    }

#elseif os(macOS)
    /// macOS `AVPlayerView` surface with Picture in Picture enabled.
    struct PiPCapablePlayerSurface: NSViewRepresentable {
        let player: AVPlayer
        let store: PlaybackStore
        let controlsEnabled: Bool

        func makeCoordinator() -> NativeRenderObserver {
            NativeRenderObserver()
        }

        func makeNSView(context: Context) -> PlayerView {
            let view = PlayerView()
            view.player = player
            view.playbackStore = store
            view.pictureInPictureDelegate = view
            view.allowsPictureInPicturePlayback = !store.isPresentingPromotion
            view.controlsStyle = controlsEnabled ? .floating : .none
            context.coordinator.bind(view: view, player: player, store: store)
            view.updateSkipButtons(actions: controlsEnabled ? store.skipActions : [], store: store)
            return view
        }

        func updateNSView(_ view: PlayerView, context: Context) {
            view.allowsPictureInPicturePlayback = !store.isPresentingPromotion
            view.controlsStyle = controlsEnabled ? .floating : .none
            // AVPlayerView keyboard shortcuts also work without visible chrome.
            // Resign only its own retained focus while preparation owns transport.
            if !controlsEnabled, let window = view.window,
               let responder = window.firstResponder as? NSView,
               responder === view || responder.isDescendant(of: view),
               !window.makeFirstResponder(nil)
            {
                Logger(category: .playback).debug("Native player declined keyboard-focus handoff during preparation")
            }
            if view.player !== player {
                view.player = player
            }
            context.coordinator.bind(view: view, player: player, store: store)
            view.updateSkipButtons(actions: controlsEnabled ? store.skipActions : [], store: store)
        }

        final class PlayerView: AVPlayerView, AVPlayerViewPictureInPictureDelegate {
            weak var playbackStore: PlaybackStore?
            private var presentedSkipActions: [PlaybackSkipAction] = []
            private var skipButton: NSHostingView<PlaybackSkipButtons>?
            private var skipRight: NSLayoutConstraint?
            private var skipBottom: NSLayoutConstraint?
            private var skipBoundsObservation: NSKeyValueObservation?

            nonisolated func playerViewWillStartPicture(inPicture _: AVPlayerView) {
                Task { @MainActor [weak self] in self?.playbackStore?.setPictureInPictureActive(true) }
            }

            nonisolated func playerViewDidStopPicture(inPicture _: AVPlayerView) {
                Task { @MainActor [weak self] in self?.playbackStore?.setPictureInPictureActive(false) }
            }

            nonisolated func playerView(_: AVPlayerView, failedToStartPictureInPictureWithError _: any Error) {
                Task { @MainActor [weak self] in self?.playbackStore?.setPictureInPictureActive(false) }
            }

            func updateSkipButtons(actions: [PlaybackSkipAction], store: PlaybackStore) {
                guard actions != presentedSkipActions else { return }
                skipButton?.removeFromSuperview()
                skipBoundsObservation?.invalidate()
                skipBoundsObservation = nil
                skipButton = nil
                skipRight = nil
                skipBottom = nil
                presentedSkipActions = []
                guard !actions.isEmpty, let overlay = contentOverlayView else { return }

                let button = NSHostingView(rootView: PlaybackSkipButtons(actions: actions, store: store))
                button.sizingOptions = .intrinsicContentSize
                button.translatesAutoresizingMaskIntoConstraints = false
                overlay.addSubview(button)
                let right = button.rightAnchor.constraint(equalTo: overlay.rightAnchor)
                let bottom = button.bottomAnchor.constraint(equalTo: overlay.bottomAnchor)
                skipRight = right
                skipBottom = bottom
                presentedSkipActions = actions
                skipButton = button
                positionSkipButton()
                NSLayoutConstraint.activate([right, bottom])
                skipBoundsObservation = observe(\.videoBounds, options: .new) { [weak self] _, _ in
                    Task { @MainActor in self?.positionSkipButton() }
                }
            }

            override func layout() {
                super.layout()
                positionSkipButton()
            }

            private func positionSkipButton() {
                guard let overlay = skipButton?.superview, let skipRight, let skipBottom else { return }
                let picture = overlay.convert(videoBounds, from: self).intersection(overlay.bounds)
                let target = picture.isEmpty ? overlay.bounds : picture
                let rightInset = overlay.bounds.maxX - target.maxX
                let bottomInset = overlay.isFlipped ? overlay.bounds.maxY - target.maxY : target.minY - overlay.bounds.minY
                let right = -(rightInset + PlaybackSkipButtons.edgeInset)
                let bottom = -(bottomInset + PlaybackSkipButtons.edgeInset)
                if skipRight.constant != right {
                    skipRight.constant = right
                }
                if skipBottom.constant != bottom {
                    skipBottom.constant = bottom
                }
            }
        }
    }
#endif

#if os(iOS) || os(macOS)
    private struct PlaybackSkipButtons: View {
        static let edgeInset: CGFloat = 16
        #if os(iOS)
            static let transportClearance: CGFloat = 104
        #endif

        let actions: [PlaybackSkipAction]
        let store: PlaybackStore

        var body: some View {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(actions) { action in
                    Button {
                        Task { await store.skip(action) }
                    } label: {
                        #if os(iOS)
                            Text(action.title)
                                .frame(minHeight: 44)
                        #else
                            Text(action.title)
                        #endif
                    }
                    #if os(macOS)
                    .controlSize(.large)
                    #endif
                    .buttonStyle(.glass)
                    .accessibilityIdentifier(action.id)
                }
            }
        }
    }
#endif

/// tvOS exposes no AVKit publishing toggle. Avoid a second app-owned video writer;
/// other platforms keep the existing single NowPlayingController owner.
extension NowPlayingController {
    func startVideo(player: AVPlayer, item: MediaItem, isLive: Bool, artworkURL: URL?, fallbackArtworkURLs: [URL] = [], artworkSession: URLSession = .shared) {
        #if !os(tvOS)
            start(player: player, item: item, isLive: isLive, artworkURL: artworkURL, fallbackArtworkURLs: fallbackArtworkURLs, artworkSession: artworkSession)
        #endif
    }
}

#if os(iOS) || os(tvOS) || os(macOS)
    /// Observe the actual native surface; a second layer would measure the wrong renderer.
    @MainActor
    final class NativeRenderObserver {
        private var observation: NSKeyValueObservation?
        private weak var item: AVPlayerItem?
        #if os(macOS)
            func bind(view: AVPlayerView, player: AVPlayer, store: PlaybackStore) {
                guard item !== player.currentItem, let current = player.currentItem else { return }
                item = current
                observation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak store, weak current] view, _ in
                    Task { @MainActor in
                        guard view.isReadyForDisplay, let current else { return }
                        store?.recordFirstRenderReadiness(for: current)
                    }
                }
            }
        #else
            func bind(controller: AVPlayerViewController, player: AVPlayer, store: PlaybackStore) {
                guard item !== player.currentItem, let current = player.currentItem else { return }
                item = current
                observation = controller.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak store, weak current] controller, _ in
                    Task { @MainActor in
                        guard controller.isReadyForDisplay, let current else { return }
                        store?.recordFirstRenderReadiness(for: current)
                    }
                }
            }
        #endif
        func cancel() {
            observation?.invalidate(); observation = nil; item = nil
        }
    }
#endif
