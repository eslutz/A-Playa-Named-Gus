import SwiftUI
#if os(tvOS)
    import TVServices
#endif

// CoreSpotlight imports on tvOS but its indexing/continuation symbols are
// marked unavailable there, so the gate needs the explicit os check.
#if os(iOS)
    import UIKit
#endif

#if canImport(CoreSpotlight) && !os(tvOS)
    import CoreSpotlight
#endif

/// A Playa Named Gus — an Apple-first, multiplatform Jellyfin client.
///
/// SwiftUI lifecycle with a minimal background-transfer delegate bridge. The root `AppModel` is created here and
/// injected via `@Environment`; on visionOS an `ImmersiveSpace` hosts the "Gus Cinema".
@main
struct GusApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var appModel = AppModel.shared
    @State private var appNavigation = AppNavigationModel.shared
    @State private var playbackRefresh = PlaybackRefreshStore()
    #if os(iOS)
        @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var downloadDelegate
    #endif
    @State private var offlineDownloads = OfflineDownloadStore.shared
    @State private var upNext = UpNextStore(syncStore: .shared)
    @State private var videoPlaylists = SavedMediaStore.shared
    @State private var serverLists = ServerMediaListsStore.shared
    @State private var navigationPreferences = NavigationPreferencesStore()
    @State private var sharedWithYou = SharedWithYouStore()
    @AppStorage(AppearanceSetting.defaultsKey) private var appearanceRawValue = AppearanceSetting.system.rawValue
    private let shouldRestoreLastSession: Bool
    private let shouldInstallDebugPreviewSession: Bool
    private let shouldConnectToDemoServer: Bool
    private let launchRouteURL: URL?

    #if os(macOS)
        static let browsingWindowID = "Gus.Browser"
        @State private var macSignOut = MacSignOutRequest()
    #endif

    #if os(visionOS)
        @State private var cinema = CinemaModel()
    #endif

    init() {
        // SDK/public fallback transport retains its existing native cache. OS27
        // signed-in AsyncImage views inject their credential lease's own session.
        OfflineDownloadStore.shared.bootstrapBackgroundTransfers()
        URLCache.shared = JellyfinClientFactory.urlCache
        DiagnosticsHub.shared.record(.appLaunched)
        DiagnosticsHub.shared.startMetricCollection()
        TVClientLogTransfer.shared.startReceiver()
        #if os(tvOS)
            TopShelfSnapshot.clear()
            TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            shouldRestoreLastSession = !arguments.contains("--gus-skip-session-restore")
            shouldInstallDebugPreviewSession = arguments.contains("--gus-debug-preview-session")
            shouldConnectToDemoServer = arguments.contains("--gus-demo-server")
            // "--gus-route <path>" opens a destination after launch — used by
            // Scripts/screenshots.sh to capture scenes without UI scripting. The value
            // is any gus:// path: fixed routes ("search", "settings") or content links
            // ("item/<id>", "play/<id>").
            if let flagIndex = arguments.firstIndex(of: "--gus-route"),
               arguments.indices.contains(flagIndex + 1)
            {
                launchRouteURL = URL(string: "gus://\(arguments[flagIndex + 1])")
            } else {
                launchRouteURL = nil
            }
        #else
            shouldRestoreLastSession = true
            shouldInstallDebugPreviewSession = false
            shouldConnectToDemoServer = false
            launchRouteURL = nil
        #endif
    }

    private var appearance: AppearanceSetting {
        AppearanceSetting(rawValue: appearanceRawValue) ?? .system
    }

    private func continueActivity(_ activity: NSUserActivity, navigation: AppNavigationModel) {
        guard let account = GusUserActivity.account(from: activity), let link = GusUserActivity.contentLink(
            from: activity,
            currentServerID: appModel.currentSession?.server.id,
            currentUserID: appModel.currentSession?.user.id
        ) else { return }
        navigation.open(link, account: account)
    }

    private func continueSpotlightActivity(_ activity: NSUserActivity, navigation: AppNavigationModel) {
        #if canImport(CoreSpotlight) && !os(tvOS)
            guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  let scope = SpotlightIndexer.Identifier.decode(identifier),
                  let link = SpotlightIndexer.contentLink(
                      forSearchableItemIdentifier: identifier,
                      currentServerID: appModel.currentSession?.server.id,
                      currentUserID: appModel.currentSession?.user.id
                  )
            else { return }
            navigation.open(link, account: SessionCredential(serverID: scope.serverID, userID: scope.userID))
        #endif
    }

    var body: some Scene {
        #if os(macOS)
            Window("Gus", id: Self.browsingWindowID) {
                browsingScene
            }
            .defaultSize(width: 1100, height: 760)
            .windowResizability(.contentMinSize)
            .commands { GusCommands(appModel: appModel, signOutRequest: macSignOut) }
        #else
            WindowGroup {
                browsingScene
            }
            #if os(visionOS)
            .defaultSize(width: 1200, height: 820)
            #endif
            .gusCommands(appModel: appModel)
        #endif

        #if os(macOS)
            Settings {
                MacSettingsRoot()
                    .environment(appModel)
                    .environment(macSignOut)
                    .environment(appNavigation)
                    .environment(playbackRefresh)
                    .environment(offlineDownloads)
                    .environment(upNext)
                    .environment(videoPlaylists)
                    .environment(serverLists)
                    .environment(navigationPreferences)
                    .environment(sharedWithYou)
                    .gusTheme()
                    .preferredColorScheme(appearance.colorScheme)
            }

            // Dedicated cinematic player window: video opens here (QuickTime-style,
            // user-resizable, green-button fullscreen) instead of a sheet.
            WindowGroup(id: GusPlayerWindow.sceneID, for: PlayerWindowRef.self) { $ref in
                if let ref {
                    GusPlayerWindowContent(window: ref)
                        .environment(appModel)
                        .environment(appNavigation)
                        .environment(playbackRefresh)
                        .environment(offlineDownloads)
                        .environment(upNext)
                        .environment(videoPlaylists)
                        .environment(serverLists)
                        .environment(navigationPreferences)
                        .environment(sharedWithYou)
                        .gusTheme()
                        .preferredColorScheme(appearance.colorScheme)
                }
            }
            .defaultSize(width: 1024, height: 576)
            .windowResizability(.contentMinSize)
        #endif

        #if os(visionOS)
            ImmersiveSpace(id: GusCinema.spaceID) {
                GusCinema()
                    .environment(cinema)
            }
            .immersionStyle(selection: .constant(.progressive), in: .progressive)
        #endif
    }

    @ViewBuilder private var browsingScene: some View {
        #if os(iOS)
            IOSBrowsingScene(broker: appNavigation, audio: appModel.audioPlayback, content: browsingRoot)
        #else
            browsingRoot(navigation: appNavigation)
        #endif
    }

    private func browsingRoot(navigation: AppNavigationModel) -> some View {
        RootView()
            .environment(appModel)
            .environment(navigation)
            .environment(playbackRefresh)
            .environment(offlineDownloads)
            .environment(upNext)
            .environment(videoPlaylists)
            .environment(serverLists)
            .environment(navigationPreferences)
            .environment(sharedWithYou)
        #if os(visionOS)
            .environment(cinema)
        #elseif os(macOS)
            .environment(macSignOut)
            .modifier(MacSettingsRoute(navigation: navigation))
        #elseif os(iOS) && canImport(WatchConnectivity)
            .gusWatchLinkApproval(appModel: appModel)
        #endif
            .task {
                SharePlayCoordinator.shared.startListening(appModel: appModel, navigation: appNavigation)
                #if DEBUG
                    if shouldInstallDebugPreviewSession {
                        await appModel.installDebugPreviewSession()
                        return
                    }
                    if shouldConnectToDemoServer {
                        _ = await appModel.connectToLocalDemoServer()
                        if let launchRouteURL {
                            navigation.open(url: launchRouteURL)
                        }
                        return
                    }
                #endif
                guard shouldRestoreLastSession else { return }
                await appModel.restoreLastSession()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    appModel.currentSession?.libraryIntelligence.cancelIndexing()
                    #if os(iOS)
                        if #available(iOS 27, *) {
                            GusRemoteNowPlayingPublisher.shared.stop()
                        }
                    #endif
                    Task { try? await DiagnosticsHub.shared.flush() }
                }
            }
            .onOpenURL { url in
                navigation.open(url: url)
            }
            // Universal Links (including Messages / Shared with You) may arrive as
            // a browsing-web activity instead of a direct open-URL event.
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL else { return }
                navigation.open(url: url)
            }
            // Handoff continuations from another device's detail/player surface.
            .onContinueUserActivity(GusUserActivity.itemDetail) { activity in
                continueActivity(activity, navigation: navigation)
            }
            .onContinueUserActivity(GusUserActivity.playback) { activity in
                continueActivity(activity, navigation: navigation)
            }
            // Spotlight: tapping a donated library item opens its detail surface.
            .gusSpotlightContinuation { activity in
                continueSpotlightActivity(activity, navigation: navigation)
            }
        #if os(tvOS)
            .onContinueUserActivity(TVUserActivityTypeBrowsingChannelGuide) { _ in
                navigation.open(.channelGuide)
            }
        #endif
            // nil follows the system; light/dark force the scheme on every platform.
            .gusTheme()
            .preferredColorScheme(appearance.colorScheme)
    }
}

#if os(iOS)
    private struct IOSBrowsingScene<Content: View>: View {
        @Environment(\.scenePhase) private var scenePhase
        @State private var navigation = AppNavigationModel(sceneID: UUID())
        let broker: AppNavigationModel
        let audio: AudioPlaybackCoordinator
        @ViewBuilder let content: (AppNavigationModel) -> Content

        var body: some View {
            content(navigation)
                .background(SceneKeyWindowReader { broker.focused(navigation) }.allowsHitTesting(false))
                .onAppear { broker.setActive(scenePhase == .active, scene: navigation) }
                .onChange(of: scenePhase) { broker.setActive(scenePhase == .active, scene: navigation) }
                .onDisappear {
                    broker.unregister(navigation)
                    audio.releasePresentation(in: navigation.sceneID)
                }
        }
    }

    private struct SceneKeyWindowReader: UIViewRepresentable {
        var didFocus: () -> Void

        func makeUIView(context _: Context) -> Probe {
            let view = Probe()
            view.didFocus = didFocus
            return view
        }

        func updateUIView(_ view: Probe, context _: Context) {
            view.didFocus = didFocus
        }

        final class Probe: UIView {
            var didFocus: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                NotificationCenter.default.removeObserver(self)
                guard let window else { return }
                NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey), name: UIWindow.didBecomeKeyNotification, object: window)
                if window.isKeyWindow {
                    windowBecameKey()
                }
            }

            @objc private func windowBecameKey() {
                Task { @MainActor [weak self] in self?.didFocus?() }
            }
        }
    }
#endif

#if os(macOS)
    private struct MacSettingsRoute: ViewModifier {
        @Environment(\.openSettings) private var openSettings
        let navigation: AppNavigationModel

        func body(content: Content) -> some View {
            content.onChange(of: navigation.routeRequest, initial: true) {
                if navigation.route == .settings {
                    openSettings()
                }
            }
        }
    }
#endif

private extension View {
    /// Registers the Core Spotlight continuation where the platform has Spotlight;
    /// passthrough elsewhere (watchOS, tvOS).
    @ViewBuilder
    func gusSpotlightContinuation(_ handler: @escaping (NSUserActivity) -> Void) -> some View {
        #if canImport(CoreSpotlight) && !os(tvOS)
            onContinueUserActivity(CSSearchableItemActionType, perform: handler)
        #else
            self
        #endif
    }
}
