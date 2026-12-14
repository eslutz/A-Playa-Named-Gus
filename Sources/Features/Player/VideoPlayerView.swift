import AVKit
import SwiftUI

/// Pure-AVKit player surface.
///
/// Native AVKit surfaces on every video platform. The `PlaybackStore` owns the `AVPlayer` and
/// tears it down on dismiss.
struct VideoPlayerView: View {
    @Environment(SessionStore.self) private var session
    @Environment(PlaybackRefreshStore.self) private var playbackRefresh
    @Environment(OfflineDownloadStore.self) private var downloads
    @Environment(SavedMediaStore.self) private var playlists
    @Environment(ServerMediaListsStore.self) private var serverLists
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    #if os(visionOS)
        @Environment(CinemaModel.self) private var cinema
        @Environment(\.openImmersiveSpace) private var openImmersiveSpace
        @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    #endif
    let item: MediaItem
    var localOnly = false
    var playlistID: UUID? = nil
    var playlistEntryID: UUID? = nil
    var playlistFromBeginning = false
    var playlistShuffled = false
    var playbackRequest: PlaybackRequest? = nil
    var startsPlaying = true
    var close: (() -> Void)?

    @State private var store: PlaybackStore?
    @State private var playlist: VideoPlaylistPlaybackCoordinator?
    @State private var preparation: Task<Void, Never>?
    @State private var retryGeneration = 0
    @State private var didEndPlayback = false
    #if !os(iOS)
        @State private var pendingSource: PlaybackStore.SourceOption?
    #endif
    @State private var sharePlay = SharePlayCoordinator.shared
    #if os(visionOS)
        @State private var cinemaOwner = UUID()
        @State private var renderedCinemaItem: CinemaItemIdentity?
    #endif

    var body: some View {
        playbackContent
            .gusTVVideoLifecycle(store: store)
            .accessibilityAction(.escape) {
                closePlayback()
            }
            .task(id: retryGeneration) {
                if store == nil {
                    let store = PlaybackStore(request: playbackRequest ?? PlaybackRequest(item: item), session: session, playbackRefresh: playbackRefresh, downloads: downloads, localOnly: localOnly)
                    store.gusSetTVPresentationActive(scenePhase == .active)
                    self.store = store
                    if let playlistID {
                        playlist = VideoPlaylistPlaybackCoordinator(playlistID: playlistID, entryID: playlistEntryID, fromBeginning: playlistFromBeginning, shuffled: playlistShuffled, entryRequest: playbackRequest, playlists: playlists, session: session, downloads: downloads, serverLists: serverLists)
                    }
                    let task = Task {
                        if let playlist {
                            await playlist.start(store, startsPlaying: startsPlaying)
                        } else {
                            await store.prepare(startsPlaying: startsPlaying)
                        }
                    }
                    preparation = task
                    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                }
            }
            .onChange(of: store?.hasStartedPlayback ?? false) { _, started in
                if started, let store {
                    playlist?.checkpoint(store, activity: true)
                }
            }
            .task(id: store?.naturalCompletionRevision) {
                guard let store, store.naturalCompletionRevision > 0, let playlist else { return }
                await playlist.completed(store)
                #if !os(iOS)
                    if playlist.finished {
                        closePlayback()
                    }
                #endif
            }
            .task(id: playlistID) {
                guard playlistID != nil else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    if let store, store.state == .ready {
                        playlist?.checkpoint(store)
                    }
                }
            }
            .task(id: store?.player.map(ObjectIdentifier.init)) {
                attachSharePlayPlayer()
            }
            .task(id: store?.item.id) {
                attachSharePlayPlayer()
            }
            .task(id: store?.hasPrimaryPlayer) {
                attachSharePlayPlayer()
            }
            .onChange(of: sharePlay.isSharing) { _, isSharing in
                if isSharing {
                    store?.endPromotions()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    store?.endPromotions()
                }
            }
        #if os(visionOS)
            .task(id: cinemaUpdateIdentity) {
                guard let store else { return }
                await syncFramePackedCinemaIfNeeded(store)
            }
        #endif
        #if !os(iOS)
            .onChange(of: store?.didFinishPlayback ?? false) { _, finished in
                if finished {
                    closePlayback()
                }
        }
        #endif
        .onChange(of: playlists.identityRevision) { _, _ in
            if playlistID != nil {
                closePlayback()
            }
        }
        #if !os(iOS)
        .onDisappear { endPlayback() }
        #endif
        .alert(
            "SharePlay Unavailable",
            isPresented: Binding(
                get: { sharePlay.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        sharePlay.errorMessage = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                sharePlay.errorMessage = nil
            }
        } message: {
            Text(sharePlay.errorMessage ?? "")
        }
        // Handoff: continue playback on another device. The continuing device resumes
        // from the server-side position kept fresh by progress reporting.
        .userActivity(GusUserActivity.playback, isActive: store?.hasPrimaryPlayer == true) { activity in
            GusUserActivity.configure(
                activity,
                item: store?.item ?? item,
                serverID: session.server.id,
                userID: session.user.id,
                includeOnscreenContext: session.systemSurfacePreferences.personalHistoryEnabled,
                playbackRequest: store?.request
            )
        }
    }

    @ViewBuilder private var playbackContent: some View {
        #if os(visionOS)
            if let store {
                if case .failed = store.state {
                    playbackStatus
                } else if playlist?.errorMessage != nil || (store.state == .ready && store.isFramePackedImmersivePlaybackActive) {
                    playbackStatus
                } else {
                    VisionPlayerSurface(store: store, playlists: playlistID == nil ? nil : playlists, close: closePlayback)
                }
            } else {
                Color.clear
            }
        #else
            playbackStatus
        #endif
    }

    private var showsRecoveryClose: Bool {
        #if os(visionOS)
            // This surface is shown only for recovery and Cinema.
            true
        #else
            store?.state != .ready || playlist?.errorMessage != nil
        #endif
    }

    private var playbackStatus: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Keep the native renderer attached through preparation → ready.
            // Readiness changes chrome/overlays, never the surface's identity.
            #if os(tvOS) || os(macOS)
                if let store, let player = store.player {
                    PlayerSurface(player: player, store: store, onSelectSource: { pendingSource = $0 })
                    #if os(tvOS)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("VideoPlayer.surface")
                    #endif
                        .ignoresSafeArea(edges: [.horizontal, .bottom])
                }
            #elseif os(visionOS)
                if let store, store.state == .ready, store.isFramePackedImmersivePlaybackActive, !cinema.isOpen {
                    Button("Return to 2D", systemImage: "rectangle") {
                        store.fallbackToWindowed2D()
                    }
                }
            #endif
            if let message = playlist?.errorMessage {
                ContentUnavailableView {
                    Label("Playlist Paused", systemImage: "exclamationmark.triangle")
                } description: { Text(message) } actions: {
                    playlistRecoveryActions
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
            } else if case let .failed(message)? = store?.state {
                ContentUnavailableView {
                    Label("Can't Play This", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    if playlist != nil {
                        playlistRecoveryActions
                    } else {
                        Button("Try Again") {
                            preparation?.cancel()
                            if let store {
                                preparation = Task { await store.prepare(startsPlaying: startsPlaying) }
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
            } else if store?.state != .ready {
                ProgressView()
                    .controlSize(.large)
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
            }
        }
        #if os(tvOS)
        // Let the presentation set AVKit's viewport during both preparation
        // and playback.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        #endif
        #if os(iOS)
        .background {
            IOSFullscreenPlayer(
                store: store, player: store?.player, isReady: store?.state == .ready,
                skipActions: store?.skipActions ?? [],
                needsRecovery: needsIOSRecovery, didFinish: store?.didFinishPlayback == true || playlist?.finished == true,
                notice: iosPlaybackNotice, dismissNotice: dismissIOSPlaybackNotice,
                close: closePlayback, teardown: endPlayback
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #endif
        .overlay(alignment: .bottomTrailing) {
            if let store, store.state == .loading, store.isPresentingPromotion {
                ForEach(store.skipActions) { action in
                    Button(action.title) { Task { await store.skip(action) } }
                        .accessibilityIdentifier(action.id)
                }
                .buttonStyle(.bordered)
                .padding()
            }
        }
        #if os(iOS) || os(tvOS) || os(visionOS)
        .overlay(alignment: .topLeading) {
            if showsRecoveryClose {
                GusCloseButton { closePlayback() }
                    .padding()
                    .accessibilityIdentifier("VideoPlayer.close")
            }
        }
        #endif
        #if os(macOS)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let store, store.state == .ready, store.hasSupplementalPlaybackOptions {
                PlaybackOptionsMenu(store: store, pendingSource: $pendingSource)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding()
                    .background(.bar)
            }
        }
        #endif
        #if !os(iOS)
        .playbackSourceConfirmation($pendingSource, store: store)
        .safeAreaInset(edge: .top) {
            if let store, let notice = store.trackSelectionNotice {
                HStack {
                    Text(notice)
                    Button("OK") { store.trackSelectionNotice = nil }
                }.padding().background(.regularMaterial)
            }
            if playlistID != nil {
                SavedPlaylistErrorBanner()
            }
        }
        #endif
        #if os(visionOS)
        .overlay(alignment: .topTrailing) {
            if let store, store.isSpatialPlaybackActive || store.stereoFallbackNotice != nil {
                VStack(alignment: .trailing, spacing: 8) {
                    if store.isSpatialPlaybackActive {
                        SpatialPlaybackBadge()
                    }

                    if let notice = store.stereoFallbackNotice {
                        StereoFallbackNotice(text: notice)
                    }
                }
                .padding()
            }
        }
        #endif
    }

    private func endPlayback() {
        guard !didEndPlayback else { return }
        didEndPlayback = true
        preparation?.cancel()
        if let store {
            if let playlist {
                playlist.stop(store)
            } else {
                store.teardown()
            }
        }
        #if os(visionOS)
            closeFramePackedCinemaIfNeeded()
        #endif
    }

    private func closePlayback() {
        guard !didEndPlayback else { return }
        endPlayback()
        if let close {
            close()
        } else {
            dismiss()
        }
    }

    #if os(iOS)
        private var needsIOSRecovery: Bool {
            if case .failed = store?.state {
                return true
            }
            return playlist?.errorMessage != nil
        }

        private var iosPlaybackNotice: String? {
            store?.trackSelectionNotice ?? (playlistID == nil ? nil : playlists.errorMessage)
        }

        private func dismissIOSPlaybackNotice() {
            if store?.trackSelectionNotice != nil {
                store?.trackSelectionNotice = nil
            } else {
                playlists.clearError()
            }
        }
    #endif

    private func attachSharePlayPlayer() {
        guard let store, store.hasPrimaryPlayer else { return }
        sharePlay.attachPlayer(store.player, request: store.request, session: session)
    }

    @ViewBuilder private var playlistRecoveryActions: some View {
        Button("Retry") {
            if let store {
                Task { await playlist?.retry(store) }
            }
        }
        Button("Skip") {
            if let store {
                Task {
                    await playlist?.skip(store); if playlist?.finished == true {
                        closePlayback()
                    }
                }
            }
        }
        Button("Stop", action: closePlayback)
    }
}

#if os(visionOS)
    @MainActor
    private extension VideoPlayerView {
        var cinemaUpdateIdentity: CinemaUpdateIdentity {
            let state = store?.state
            let identity = store.flatMap { store -> CinemaItemIdentity? in
                guard state == .ready, let item = store.player?.currentItem,
                      let layout = store.stereoPresentation.framePackedLayout
                else { return nil }
                return CinemaItemIdentity(item: ObjectIdentifier(item), layout: layout)
            }
            return CinemaUpdateIdentity(item: identity, loading: state == .loading, closing: cinema.isClosing)
        }

        func syncFramePackedCinemaIfNeeded(_ store: PlaybackStore) async {
            let update = cinemaUpdateIdentity
            if update.loading {
                return
            }
            guard let identity = update.item, let player = store.player, let item = player.currentItem else {
                closeFramePackedCinemaIfNeeded()
                return
            }

            if renderedCinemaItem != identity {
                renderedCinemaItem = identity
                let renderer = StereoFrameRenderer(player: player, item: item, layout: identity.layout)
                cinema.present(CinemaPlaybackPresentation(
                    owner: cinemaOwner, store: store, player: player, title: store.item.displayTitle,
                    stereoLayout: identity.layout, stereoRenderer: renderer
                ) { [weak store] openFailed in
                    let notice = openFailed ? String(localized: "3D unavailable - playing in 2D") : nil
                    store?.fallbackToWindowed2D(notice: notice)
                })
            }

            guard cinema.playbackPresentation?.owner == cinemaOwner, let attempt = cinema.beginOpening() else { return }
            // This operation is owned by Cinema, so a same-layout item change cannot
            // cancel the system request or give an older renderer ownership again.
            Task { @MainActor in
                let result = await openImmersiveSpace(id: GusCinema.spaceID)
                let opened: Bool
                switch result {
                case .opened: opened = true
                case .error, .userCancelled: opened = false
                @unknown default: opened = false
                }
                if cinema.finishOpening(attempt, opened: opened) {
                    await dismissImmersiveSpace()
                }
            }
        }

        func closeFramePackedCinemaIfNeeded() {
            renderedCinemaItem = nil
            guard cinema.beginClosing(owner: cinemaOwner) else { return }
            Task {
                await dismissImmersiveSpace()
                cinema.finishClosing()
            }
        }
    }

    private struct CinemaItemIdentity: Equatable {
        let item: ObjectIdentifier
        let layout: Stereo3DLayout
    }

    private struct CinemaUpdateIdentity: Equatable {
        let item: CinemaItemIdentity?
        let loading: Bool
        let closing: Bool
    }

    private struct SpatialPlaybackBadge: View {
        var body: some View {
            Label("Spatial", systemImage: "view.3d")
                .font(.callout.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .gusGlassCapsule()
                .foregroundStyle(.white)
                .padding()
                .accessibilityLabel("Spatial")
        }
    }

    private struct StereoFallbackNotice: View {
        let text: String

        var body: some View {
            Label(text, systemImage: "info.circle")
                .font(.callout.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .gusGlassCapsule()
                .foregroundStyle(.white)
                .padding(.horizontal)
                .accessibilityLabel(text)
        }
    }
#endif

// Platform-divergent player surface.
//
#if os(tvOS) || os(macOS)
    /// Embedded AVKit surfaces for platforms with their own video presentation.
    private struct PlayerSurface: View {
        let player: AVPlayer
        let store: PlaybackStore
        let onSelectSource: (PlaybackStore.SourceOption) -> Void

        var body: some View {
            let controlsEnabled = store.state == .ready
            platformSurface(controlsEnabled: controlsEnabled)
                .disabled(!controlsEnabled)
                .allowsHitTesting(controlsEnabled)
                .accessibilityHidden(!controlsEnabled)
        }

        @ViewBuilder private func platformSurface(controlsEnabled: Bool) -> some View {
            #if os(tvOS)
                TVPlayerSurface(player: player, store: store, controlsEnabled: controlsEnabled, onSelectSource: onSelectSource)
            #else
                PiPCapablePlayerSurface(player: player, store: store, controlsEnabled: controlsEnabled)
            #endif
        }
    }
#endif

#if os(macOS) || os(visionOS)
    extension PlaybackStore {
        var hasSupplementalPlaybackOptions: Bool {
            mediaSourceOptions.count > 1 || audioOptions.count > 1 || !subtitleOptions.isEmpty
        }
    }

    struct PlaybackOptionsMenu: View {
        let store: PlaybackStore
        @Binding var pendingSource: PlaybackStore.SourceOption?

        var body: some View {
            #if os(visionOS)
                optionRows
            #else
                Menu("Playback Options", systemImage: "slider.horizontal.3") { optionRows }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("VideoPlayer.options")
            #endif
        }

        @ViewBuilder private var optionRows: some View {
            if store.mediaSourceOptions.count > 1 {
                Menu("Version") {
                    ForEach(store.mediaSourceOptions) { source in
                        Button(source.title) { pendingSource = source }
                            .disabled(source.id == store.selectedMediaSourceID)
                    }
                }
            }
            if store.audioOptions.count > 1 {
                Picker("Audio", selection: Binding(get: { store.audioMenuSelection }, set: { selection in
                    guard let selection else { return }
                    switch selection {
                    case .automatic: Task { await store.selectAudioStream(index: nil) }
                    case let .stream(index): Task { await store.selectAudioStream(index: index) }
                    case .off: break
                    }
                })) {
                    if store.audioMenuSelection == nil {
                        Text("Unavailable").tag(nil as PlaybackTrackMenuSelection?).disabled(true)
                    }
                    Text("Automatic").tag(PlaybackTrackMenuSelection.automatic as PlaybackTrackMenuSelection?)
                    ForEach(store.audioOptions) { option in
                        Text(option.title).tag(PlaybackTrackMenuSelection.stream(option.id) as PlaybackTrackMenuSelection?)
                    }
                }.pickerStyle(.menu)
            }
            if !store.subtitleOptions.isEmpty {
                Picker("Subtitles", selection: Binding(get: { store.subtitleMenuSelection }, set: { selection in
                    guard let selection else { return }
                    switch selection {
                    case .automatic: Task { await store.selectAutomaticSubtitles() }
                    case .off: Task { await store.selectSubtitleStream(index: nil) }
                    case let .stream(index): Task { await store.selectSubtitleStream(index: index) }
                    }
                })) {
                    if store.subtitleMenuSelection == nil {
                        Text("Unavailable").tag(nil as PlaybackTrackMenuSelection?).disabled(true)
                    }
                    Text("Automatic").tag(PlaybackTrackMenuSelection.automatic as PlaybackTrackMenuSelection?)
                    Text("Off").tag(PlaybackTrackMenuSelection.off as PlaybackTrackMenuSelection?)
                    ForEach(store.subtitleOptions) { option in
                        Text(option.title).tag(PlaybackTrackMenuSelection.stream(option.id) as PlaybackTrackMenuSelection?)
                    }
                }.pickerStyle(.menu)
            }
        }
    }
#endif

#if !os(iOS)
    extension View {
        func playbackSourceConfirmation(_ source: Binding<PlaybackStore.SourceOption?>, store: PlaybackStore?) -> some View {
            self
                .confirmationDialog("Switch Version", isPresented: Binding(get: { source.wrappedValue != nil }, set: {
                    if !$0 {
                        source.wrappedValue = nil
                    }
                }), titleVisibility: .visible) {
                    if let selection = source.wrappedValue, let store {
                        Button("Start Over") { source.wrappedValue = nil; Task { await store.selectMediaSource(id: selection.id, fromBeginning: true) } }
                        Button("Resume at \(PlaybackTime.accessibilityDuration(seconds: PlaybackTime.seconds(fromTicks: store.positionTicks)))") { source.wrappedValue = nil; Task { await store.selectMediaSource(id: selection.id, fromBeginning: false) } }
                            .disabled(!PlaybackActionPosition.canResume(at: store.positionTicks, durationTicks: selection.runTimeTicks))
                        Button("Cancel", role: .cancel) { source.wrappedValue = nil }
                    }
                } message: {
                    Text("Choose where playback should begin in this version. Versions may have different timelines.")
                }
        }
    }
#endif
