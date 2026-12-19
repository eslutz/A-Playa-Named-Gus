import Foundation
import Observation

/// App-wide routing for platform entry points and commands: fixed destinations
/// (`AppRoute`) plus content deep links (`ContentLink`).
@MainActor
@Observable
final class AppNavigationModel {
    /// The app-wide instance. SwiftUI injects it via `@Environment`; non-view entry
    /// points (App Intents) route through the same instance so a Siri/Shortcuts
    /// invocation drives the foregrounded app's navigation.
    static let shared = AppNavigationModel()

    let playerWindows = PlayerWindowRequests()
    let sceneID: UUID?
    @ObservationIgnored private var scenes: [AppNavigationModel] = []
    @ObservationIgnored private var focusedScenes: [UUID] = []
    @ObservationIgnored private var activeScenes: Set<UUID> = []

    init(sceneID: UUID? = nil) {
        self.sceneID = sceneID
    }

    private var recipient: AppNavigationModel? {
        for id in focusedScenes.reversed() where activeScenes.contains(id) {
            if let scene = scenes.first(where: { $0.sceneID == id }) {
                return scene
            }
        }
        return scenes.first { $0.sceneID.map(activeScenes.contains) == true }
    }

    func register(_ scene: AppNavigationModel) {
        guard let id = scene.sceneID, !scenes.contains(where: { $0.sceneID == id }) else { return }
        scenes.append(scene)
    }

    func setActive(_ isActive: Bool, scene: AppNavigationModel) {
        register(scene)
        guard let id = scene.sceneID else { return }
        if isActive {
            activeScenes.insert(id)
            if let recipient {
                deliverPending(to: recipient)
            }
        } else {
            activeScenes.remove(id)
        }
    }

    func focused(_ scene: AppNavigationModel) {
        register(scene)
        guard let id = scene.sceneID else { return }
        focusedScenes.removeAll { $0 == id }
        focusedScenes.append(id)
    }

    func unregister(_ scene: AppNavigationModel) {
        guard let id = scene.sceneID else { return }
        scenes.removeAll { $0.sceneID == id }
        activeScenes.remove(id)
        focusedScenes.removeAll { $0 == id }
        // Requests already claimed by the scene stay with it. Only broker-held
        // requests that have never been routed can flow to another scene.
        if let recipient {
            deliverPending(to: recipient)
        }
    }

    private func deliverPending(to scene: AppNavigationModel) {
        if routeRequest != deliveredRouteRequest {
            deliveredRouteRequest = routeRequest
            scene.open(route)
        }
        if consumeSearchFocus() {
            scene.pendingLibrarySearch = pendingLibrarySearch
            pendingLibrarySearch = nil
            scene.searchFocusRequest += 1
        }
        if let pendingContentLink {
            scene.pendingContentLink = pendingContentLink
            self.pendingContentLink = nil
            scene.contentLinkRequest += 1
        }
        #if !os(tvOS)
            if let pendingSharePlay {
                scene.pendingSharePlay = pendingSharePlay
                self.pendingSharePlay = nil
                scene.sharePlayRequest += 1
            }
        #endif
    }

    @ObservationIgnored private var deliveredRouteRequest = 0
    private(set) var route: AppRoute = .home
    /// Explicit routes must also be handled when they repeat the last routed value.
    private(set) var routeRequest = 0
    private(set) var searchFocusRequest = 0
    private var handledSearchFocusRequest = 0
    #if !os(tvOS)
        private var pendingSharePlay: (itemID: String, lease: SessionLease)?
        private(set) var sharePlayRequest = 0

        func prepareSharePlay(itemID: String, for session: SessionStore) {
            guard session.isActive else { return }
            if let recipient {
                recipient.prepareSharePlay(itemID: itemID, for: session)
                return
            }
            pendingSharePlay = (itemID, session.lease)
            sharePlayRequest += 1
        }

        func consumeSharePlay(for lease: SessionLease) -> String? {
            defer { pendingSharePlay = nil }
            guard let pendingSharePlay, pendingSharePlay.lease == lease else { return nil }
            return pendingSharePlay.itemID
        }
    #endif
    private var pendingLibrarySearch: (term: String, lease: SessionLease)?

    /// Pending content deep link plus a monotonically increasing request token so the
    /// same link can fire twice in a row. The signed-in root consumes the pending link
    /// exactly once (`consumeContentLink`); links arriving while signed out stay pending
    /// until a session exists.
    private(set) var contentLinkRequest = 0
    private var pendingContentLink: (link: ContentLink, account: SessionCredential?, lease: SessionLease?)?

    func open(_ route: AppRoute) {
        if let recipient {
            recipient.open(route)
            return
        }
        if route == .search {
            pendingLibrarySearch = nil
            searchFocusRequest += 1
            return
        }

        self.route = route
        routeRequest += 1
    }

    func openLibrarySearch(_ term: String, for session: SessionStore) {
        guard session.isActive else { return }
        if let recipient {
            recipient.openLibrarySearch(term, for: session)
            return
        }
        pendingLibrarySearch = (term, session.lease)
        searchFocusRequest += 1
    }

    func consumeLibrarySearch(for lease: SessionLease) -> String? {
        defer { pendingLibrarySearch = nil }
        guard let search = pendingLibrarySearch, search.lease == lease else { return nil }
        return search.term
    }

    func consumeSearchFocus() -> Bool {
        guard handledSearchFocusRequest != searchFocusRequest else { return false }
        handledSearchFocusRequest = searchFocusRequest
        return true
    }

    func open(url: URL) {
        #if os(tvOS)
            if url.scheme == "gus", url.host == "top-shelf" {
                // Only an action from the current publication opens its item, and only
                // for the account that published it. Withdrawn or stale actions open Home.
                if let selection = TopShelfSnapshot.load()?.selection(for: url) {
                    let account = SessionCredential(serverID: selection.serverID, userID: selection.userID)
                    let link: ContentLink = selection.play
                        ? .play(id: selection.id, serverID: selection.serverID, provider: .jellyfin)
                        : .item(id: selection.id, serverID: selection.serverID, provider: .jellyfin)
                    open(link, account: account)
                } else {
                    open(.home)
                }
                return
            }
        #endif
        if let route = AppRoute(url: url) {
            open(route)
        } else if let link = ContentLink(url: url) {
            open(link)
        }
    }

    func open(_ link: ContentLink) {
        enqueue(link, account: nil, lease: nil)
    }

    /// Intent work belongs to the exact credential installation that resolved the item.
    func open(_ link: ContentLink, for session: SessionStore) {
        guard session.isActive else { return }
        enqueue(link, account: session.lease.credential, lease: session.lease)
    }

    /// System donations can arrive before Keychain restore. Carry their original
    /// account through to consumption without putting user IDs into shared URLs.
    func open(_ link: ContentLink, account: SessionCredential) {
        enqueue(link, account: account, lease: nil)
    }

    private func enqueue(_ link: ContentLink, account: SessionCredential?, lease: SessionLease?) {
        if let recipient {
            recipient.enqueue(link, account: account, lease: lease)
            return
        }
        pendingContentLink = (link, account, lease)
        contentLinkRequest += 1
    }

    /// Returns the pending content link once, clearing it — so a re-mounted handler
    /// doesn't re-present a link that was already handled.
    func consumeContentLink(for lease: SessionLease? = nil) -> ContentLink? {
        defer { pendingContentLink = nil }
        guard let pendingContentLink,
              pendingContentLink.account == nil || pendingContentLink.account == lease?.credential,
              pendingContentLink.lease == nil || pendingContentLink.lease == lease else { return nil }
        return pendingContentLink.link
    }
}
