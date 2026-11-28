import Foundation
@testable import Gus
import Testing

@MainActor
@Suite("App navigation model")
struct AppNavigationModelTests {
    @Test("opens routes and records the latest fixed destination")
    func opensRoutes() {
        let model = AppNavigationModel()

        model.open(.settings)

        #expect(model.route == .settings)

        model.open(.libraries)

        #expect(model.route == .libraries)
    }

    @Test("opening search increments the search focus token without changing route")
    func openingSearchRequestsSearchFocus() {
        let model = AppNavigationModel()

        model.open(.settings)
        #expect(!model.consumeSearchFocus())
        model.open(.search)
        let firstRequest = model.searchFocusRequest
        #expect(model.consumeSearchFocus())
        #expect(!model.consumeSearchFocus())
        model.open(.search)

        #expect(model.route == .settings)
        #expect(firstRequest == 1)
        #expect(model.searchFocusRequest == 2)
        #expect(model.consumeSearchFocus())
    }

    @Test("a focused scene's Find command preserves the other window's search and navigation")
    func searchFocusIsLocalToTheCommandWindow() {
        let downloadsWindow = RootNavigationState()
        let browsingWindow = RootNavigationState()
        downloadsWindow.selectSection(NavigationSectionPreference.downloadedID)
        downloadsWindow.paths[NavigationSectionPreference.downloadedID] = [.screen(.downloads)]
        browsingWindow.focusSearch()
        #expect(browsingWindow.globalSearch.typed.isPresented)
        #expect(downloadsWindow.paths[NavigationSectionPreference.downloadedID] == [.screen(.downloads)])
        #expect(downloadsWindow.pendingLocalSearchFocus == nil)
        downloadsWindow.focusSearch()
        #expect(downloadsWindow.paths[NavigationSectionPreference.downloadedID]?.isEmpty == true)
        #expect(downloadsWindow.pendingLocalSearchFocus == NavigationSectionPreference.downloadedID)
        #expect(browsingWindow.selectedSectionID == RootNavigationState.searchID)
    }

    @Test("cold Spotlight handoffs refuse another profile on the same server")
    func scopedHandoff() {
        let model = AppNavigationModel()
        let account = SessionCredential(serverID: "server", userID: "one")
        let other = SessionCredential(serverID: "server", userID: "two")
        let link = ContentLink.item(id: "item", serverID: "server", provider: .jellyfin)
        model.open(link, account: account)
        #expect(model.consumeContentLink(for: SessionLease(credential: other)) == nil)
        #expect(model.consumeContentLink(for: SessionLease(credential: account)) == nil)
        model.open(link, account: account)
        #expect(model.consumeContentLink(for: SessionLease(credential: account)) == link)
    }

    @Test("opens supported URLs and ignores unsupported URLs")
    func opensSupportedURLsOnly() throws {
        let model = AppNavigationModel()

        model.open(url: AppRoute.home.url)
        try model.open(url: #require(URL(string: "https://example.com")))

        #expect(model.route == .home)
    }

    @Test("queued external requests reach one active scene and each scene retains its routes")
    func focusedSceneRouting() {
        let broker = AppNavigationModel()
        let first = AppNavigationModel(sceneID: UUID())
        let second = AppNavigationModel(sceneID: UUID())
        let account = SessionCredential(serverID: "server", userID: "user")
        let lease = SessionLease(credential: account)
        let link = ContentLink.item(id: "item", serverID: "server", provider: .jellyfin)
        broker.open(link, account: account)
        broker.setActive(true, scene: first)
        broker.setActive(true, scene: second)
        #expect(first.consumeContentLink(for: lease) == link)
        #expect(second.consumeContentLink(for: lease) == nil)
        broker.focused(second)
        broker.open(.settings)
        #expect(second.route == .settings)
        #expect(first.route == .home)
        first.open(.libraries)
        #expect(second.route == .settings)
        broker.unregister(second)
        broker.open(.search)
        #expect(first.consumeSearchFocus())
        #expect(!second.consumeSearchFocus())
    }

    @Test("an external detail opened from compact More survives the sidebar transition")
    func moreLinkKeepsItsDetail() {
        let root = RootNavigationState()
        root.selectMoreTab(overflowIDs: ["optional"])
        root.pushExternalDetail(MediaItem(id: "media", type: .movie))
        root.useSidebar()
        #expect(root.selectedSectionID == NavigationSectionPreference.homeID)
        #expect(root.paths[NavigationSectionPreference.homeID]?.count == 1)
    }

    @Test("the channel guide opens in Libraries with a Back destination")
    func guideRouteIsStable() {
        let root = RootNavigationState()
        root.adopt(.channelGuide)
        root.adopt(.channelGuide)
        #expect(root.selectedSectionID == NavigationSectionPreference.librariesID)
        #expect(root.paths[NavigationSectionPreference.librariesID] == [.channelGuide])
    }

    #if os(macOS)
        @Test("opening native Settings preserves the browser stack")
        func nativeSettingsPreservesBrowserStack() {
            let root = RootNavigationState()
            let downloaded = NavigationSectionPreference.downloadedID
            root.selectSection(downloaded)
            root.paths[downloaded] = [.screen(.downloads)]
            root.adopt(.settings)
            #expect(root.selectedSectionID == downloaded)
            #expect(root.paths[downloaded] == [.screen(.downloads)])
        }
    #endif
}
