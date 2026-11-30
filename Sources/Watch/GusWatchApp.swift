import SwiftUI

/// A Playa Named Gus for Apple Watch — the companion defined in
/// `Documentation/watchos-brief.md`: a remote for the household's other Jellyfin
/// clients first, a lightweight standalone client (browse, on-watch audio, offline
/// audio) second. Standalone-capable: signs in by itself via Quick Connect, with
/// optional Quick Connect approval on a paired iPhone.
@main
struct GusWatchApp: App {
    @State private var appModel = AppModel.shared
    @State private var offlineDownloads = OfflineDownloadStore.shared
    @State private var audioPlayback = AudioPlaybackCoordinator()
    @StoredContentPolicy private var contentPolicy
    @Environment(\.scenePhase) private var scenePhase
    private let shouldConnectToDemoServer: Bool

    init() {
        DiagnosticsHub.shared.record(.appLaunched)
        WatchCredentialReceiver.shared.activate()
        #if DEBUG
            // Mirrors the iOS app's --gus-demo-server flag so Scripts/screenshots.sh can
            // capture signed-in watch scenes against the local demo Jellyfin server.
            shouldConnectToDemoServer = ProcessInfo.processInfo.arguments.contains("--gus-demo-server")
        #else
            shouldConnectToDemoServer = false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(appModel)
                .environment(offlineDownloads)
                .environment(audioPlayback)
                .alert(
                    "Sign Out",
                    isPresented: Binding(
                        get: { appModel.signOutNotice != nil },
                        set: {
                            if !$0 {
                                appModel.dismissSignOutNotice()
                            }
                        }
                    )
                ) {
                    Button("OK", role: .cancel) { appModel.dismissSignOutNotice() }
                } message: {
                    Text(appModel.signOutNotice ?? "")
                }
                .onOpenURL { WatchShortcutNavigation.shared.open(url: $0) }
                .onChange(of: contentPolicy) { _, policy in
                    if let track = audioPlayback.store?.currentTrack, !policy.admits(track) {
                        audioPlayback.stop()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .background else { return }
                    Task { try? await DiagnosticsHub.shared.flush() }
                }
                .task {
                    #if DEBUG
                        if shouldConnectToDemoServer {
                            _ = await appModel.connectToLocalDemoServer()
                            return
                        }
                    #endif
                    await appModel.restoreLastSession()
                }
        }
    }
}

/// Signed-out → connect flow; signed-in → the paged watch experience.
struct WatchRootView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(OfflineDownloadStore.self) private var downloads
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if let session = appModel.currentSession {
            WatchSignedInView()
                .modifier(IntelligencePromptHost(blocked: appModel.isTransitioning))
                .id(session.lease)
                .environment(session)
                .gusArtworkTransport(session.artworkTransport)
                .disabled(appModel.isTransitioning)
                .overlay {
                    if appModel.isTransitioning {
                        ProgressView("Finishing Playback…")
                    }
                }
                .task(id: scenePhase) {
                    downloads.load(serverID: session.server.id, userID: session.user.id)
                    guard scenePhase == .active else { return }
                    while !Task.isCancelled {
                        await OfflinePlaybackProgressStore.shared.sync(session: session) {
                            appModel.currentSession?.lease == session.lease && session.isActive
                        }
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
        } else {
            NavigationStack {
                WatchConnectView()
            }
        }
    }
}

/// Vertical pages: Remote, Resume, Browse, Downloads, Settings.
private struct WatchSignedInView: View {
    @Bindable private var navigation = WatchShortcutNavigation.shared

    var body: some View {
        TabView(selection: $navigation.page) {
            NavigationStack {
                WatchRemoteView()
            }
            .tag(GusWatchPage.remote)
            NavigationStack {
                WatchResumeView()
            }
            .tag(GusWatchPage.resume)
            NavigationStack {
                WatchBrowseView()
            }
            .tag(GusWatchPage.browse)
            NavigationStack {
                WatchDownloadsView()
            }
            .tag(GusWatchPage.downloads)
            NavigationStack {
                WatchSettingsView()
            }
            .tag(GusWatchPage.settings)
        }
        .tabViewStyle(.verticalPage)
    }
}
