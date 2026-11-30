import Foundation
@testable import Gus
import JellyfinAPI
import Testing

@MainActor
@Suite("App model session switching")
struct AppModelSessionTests {
    private static let lastSessionAccountKey = "dev.ericslutz.gus.lastSignedInSessionAccount"

    @Test("switching stored users preserves all saved tokens")
    func switchingStoredUsersPreservesTokens() async throws {
        let fixture = try Fixture()

        try await fixture.appModel.switchToStoredUser(fixture.userA)
        #expect(fixture.appModel.currentSession?.user == fixture.userA)
        #expect(fixture.appModel.lastSessionAccount == SessionCredential(user: fixture.userA).account)

        let outgoingSeerr = try #require(fixture.appModel.currentSession?.seerr)
        let outgoingRevision = outgoingSeerr.revision
        try await fixture.appModel.switchToStoredUser(fixture.userB)
        #expect(outgoingSeerr.revision != outgoingRevision)
        #expect(!outgoingSeerr.isConnected)
        #expect(throws: SeerrConnectionError.signInRequired) { try outgoingSeerr.requireClient() }
        #expect(fixture.appModel.currentSession?.user == fixture.userB)
        #expect(fixture.appModel.lastSessionAccount == SessionCredential(user: fixture.userB).account)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userA)) == "token-a")
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
    }

    @Test("switching stored users clears outgoing account system surfaces")
    func switchingStoredUsersClearsOutgoingAccountSystemSurfaces() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)

        try await fixture.appModel.switchToStoredUser(fixture.userA)
        cleanup.events.removeAll()

        try await fixture.appModel.switchToStoredUser(fixture.userB)

        #expect(cleanup.events == [
            .spotlight(serverID: fixture.serverA.id, userID: fixture.userA.id),
            .topShelf,
            .watch(serverID: fixture.serverA.id, userID: fixture.userA.id),
        ])
    }

    @Test("search history survives account switching and disappears only for an explicitly removed account")
    func searchHistoryFollowsAccount() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)
        try await fixture.appModel.switchToStoredUser(fixture.userA)
        let previous = try #require(fixture.appModel.currentSession?.searchHistory)
        previous.record(.typed("First account"))
        try await fixture.appModel.switchToStoredUser(fixture.userB)
        let other = try #require(fixture.appModel.currentSession?.searchHistory)
        #expect(other.entries.isEmpty)
        other.record(.typed("Second account"))
        try await fixture.appModel.switchToStoredUser(fixture.userA)
        let restored = try #require(fixture.appModel.currentSession?.searchHistory)
        #expect(restored.entries == [.typed("First account")])
        await fixture.appModel.signOut()
        restored.record(.typed("Late completion"))
        let scope = AccountScope(serverID: fixture.serverA.id, userID: fixture.userA.id)
        #expect(SearchHistoryStore(scope: scope, defaults: fixture.userDefaults).entries.isEmpty)
        try await fixture.appModel.switchToStoredUser(fixture.userB)
        #expect(fixture.appModel.currentSession?.searchHistory.entries == [.typed("Second account")])
    }

    @Test("signing out deletes only the active user's token and stored record")
    func signOutDeletesOnlyActiveUser() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)

        try await fixture.appModel.switchToStoredUser(fixture.userA)
        cleanup.events.removeAll()
        await fixture.appModel.signOut()

        #expect(fixture.appModel.currentSession == nil)
        #expect(fixture.appModel.lastSessionAccount == nil)
        #expect(fixture.appModel.servers == [fixture.serverA, fixture.serverB])
        #expect(fixture.appModel.users == [fixture.userB])
        #expect(fixture.store.loadUsers() == [fixture.userB])
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userA)) == nil)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
        #expect(cleanup.events == [
            .spotlight(serverID: fixture.serverA.id, userID: fixture.userA.id),
            .topShelf,
            .books(serverID: fixture.serverA.id, userID: fixture.userA.id),
            .downloads(serverID: fixture.serverA.id, userID: fixture.userA.id),
            .watch(serverID: fixture.serverA.id, userID: fixture.userA.id),
        ])
    }

    @Test("stored users without a token are marked for sign-in instead of restored")
    func missingTokenRequiresSignIn() async throws {
        let fixture = try Fixture(seedTokenB: false)

        #expect(fixture.appModel.hasStoredToken(for: fixture.userA))
        #expect(!fixture.appModel.hasStoredToken(for: fixture.userB))
        await #expect(throws: AppModel.SessionSwitchError.self) {
            try await fixture.appModel.switchToStoredUser(fixture.userB)
        }
        #expect(fixture.appModel.currentSession == nil)
    }

    @Test("last session restore uses the server-qualified session account")
    func restoreUsesServerQualifiedSessionAccount() async throws {
        let fixture = try Fixture()
        let duplicateIDUser = StoredUser(id: fixture.userA.id, name: "Burton", serverID: fixture.serverB.id)
        fixture.store.saveUsers([fixture.userA, duplicateIDUser])
        fixture.tokens.setToken("token-duplicate", for: SessionCredential(user: duplicateIDUser))
        fixture.userDefaults.set(
            SessionCredential(user: duplicateIDUser).account,
            forKey: Self.lastSessionAccountKey
        )

        let appModel = AppModel(serverStore: fixture.store, tokenStore: fixture.tokens, userDefaults: fixture.userDefaults)
        await appModel.restoreLastSession()

        #expect(appModel.currentSession?.user == duplicateIDUser)
        #expect(appModel.lastSessionAccount == SessionCredential(user: duplicateIDUser).account)
    }

    @Test("debug preview session installs a signed-in session without persistence")
    func debugPreviewSessionInstallsSignedInSession() async throws {
        #if DEBUG
            let fixture = try Fixture()
            let usersBeforePreview = fixture.store.loadUsers()

            await fixture.appModel.installDebugPreviewSession()

            let session = try #require(fixture.appModel.currentSession)
            #expect(session.user.name == "Preview User")
            #expect(session.server.name == "Preview Jellyfin")
            #expect(fixture.store.loadUsers() == usersBeforePreview)
        #endif
    }

    @Test("debug preview sign out preserves persisted accounts")
    func debugPreviewSignOutPreservesPersistedAccounts() async throws {
        #if DEBUG
            let fixture = try Fixture()
            try await fixture.appModel.switchToStoredUser(fixture.userA)
            let lastSessionBeforePreview = fixture.appModel.lastSessionAccount

            await fixture.appModel.installDebugPreviewSession()
            await fixture.appModel.signOut()

            #expect(fixture.appModel.currentSession == nil)
            #expect(fixture.appModel.lastSessionAccount == lastSessionBeforePreview)
            #expect(fixture.appModel.servers == [fixture.serverA, fixture.serverB])
            #expect(fixture.appModel.users == [fixture.userA, fixture.userB])
            #expect(fixture.store.loadServers() == [fixture.serverA, fixture.serverB])
            #expect(fixture.store.loadUsers() == [fixture.userA, fixture.userB])
            #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userA)) == "token-a")
            #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
        #endif
    }

    @Test("restored and freshly authenticated sessions preserve saved data on expiry", arguments: [false, true])
    func recoverableExpiry(signedIn: Bool) async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)
        if signedIn {
            try await fixture.signIn(user: fixture.userA, server: fixture.serverA, token: "token-a")
        } else {
            try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        }
        let session = try #require(fixture.appModel.currentSession)
        cleanup.events.removeAll()
        session.handleUnauthorized()
        session.handleUnauthorized()
        #expect(fixture.appModel.currentSession == nil)
        #expect(!session.isActive)
        #expect(fixture.appModel.reauthentication == .init(server: fixture.serverA, user: fixture.userA))
        #expect(fixture.appModel.users == [fixture.userA, fixture.userB])
        #expect(fixture.appModel.lastSessionAccount == SessionCredential(user: fixture.userA).account)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userA)) == nil)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
        #expect(cleanup.events == [
            .spotlight(serverID: fixture.serverA.id, userID: fixture.userA.id), .topShelf,
            .watch(serverID: fixture.serverA.id, userID: fixture.userA.id),
        ])
        try await fixture.signIn(user: fixture.userA, server: fixture.serverA, token: "replacement")
        #expect(fixture.appModel.reauthentication == nil)
        #expect(fixture.appModel.currentSession?.lease != session.lease)
    }

    @Test("old credential callbacks cannot expire a replacement account or rotated token")
    func staleExpiry() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let old = try #require(fixture.appModel.currentSession)
        let lateLease = old.lease
        try await fixture.appModel.switchToStoredUser(fixture.userB)
        let replacement = try #require(fixture.appModel.currentSession)
        cleanup.events.removeAll()
        fixture.appModel.recoverExpiredSession(lease: lateLease)
        #expect(fixture.appModel.currentSession === replacement)
        #expect(fixture.appModel.reauthentication == nil)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
        #expect(cleanup.events.isEmpty)
        try await fixture.signIn(user: fixture.userB, server: fixture.serverB, token: "rotated")
        let rotated = try #require(fixture.appModel.currentSession)
        fixture.appModel.recoverExpiredSession(lease: replacement.lease)
        #expect(fixture.appModel.currentSession === rotated)
        #expect(rotated.client.accessToken == "rotated")
        #expect(!replacement.isActive)
    }

    @Test("token and endpoint replacement install new transports for the same account")
    func sameAccountRotation() async throws {
        let fixture = try Fixture()
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let original = try #require(fixture.appModel.currentSession)
        try await fixture.signIn(user: fixture.userA, server: fixture.serverA, token: "rotated")
        let rotated = try #require(fixture.appModel.currentSession)
        #expect(rotated.lease != original.lease)
        #expect(rotated.client !== original.client)
        #expect(rotated.client.accessToken == "rotated")
        var moved = fixture.serverA
        moved.url = try #require(URL(string: "https://new-address.example.com/jellyfin"))
        try await fixture.signIn(user: fixture.userA, server: moved, token: "rotated")
        let replaced = try #require(fixture.appModel.currentSession)
        #expect(replaced.lease != rotated.lease)
        #expect(replaced.server.url == moved.url)
        #expect(replaced.client.configuration.url == moved.url)
        #expect(fixture.appModel.server(for: fixture.userA)?.url == moved.url)
    }

    @Test("failed credential and index writes preserve the active account and roll back staged credentials", arguments: [true, false])
    func failedSignInDoesNotReplaceAccount(failKeychain: Bool) async throws {
        let fixture = try Fixture()
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let previous = try #require(fixture.appModel.currentSession)
        let savedIndex = try fixture.store.loadAccountIndex()
        let originalIndex = try #require(savedIndex)
        let indexURL = fixture.directory.appendingPathComponent("accounts-v2.json")
        let backup = fixture.directory.appendingPathComponent("test-previous-index")
        if failKeychain {
            fixture.tokens.rejectSlots = true
        } else {
            try FileManager.default.moveItem(at: indexURL, to: backup)
            try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: false)
        }
        await #expect(throws: AccountPersistenceError.self) {
            try await fixture.signIn(user: fixture.userB, server: fixture.serverB, token: "replacement")
        }
        if !failKeychain {
            try FileManager.default.removeItem(at: indexURL)
            try FileManager.default.moveItem(at: backup, to: indexURL)
        }
        #expect(fixture.appModel.currentSession === previous)
        #expect(fixture.appModel.lastSessionAccount == SessionCredential(user: fixture.userA).account)
        #expect(fixture.tokens.slotCount == 0)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == "token-b")
        #expect(try fixture.store.loadAccountIndex()?.lastSessionAccount == originalIndex.lastSessionAccount)
    }

    @Test("a successful device sign-in restores its own credential after rebuilding app state")
    func successfulSignInRestoresOwnCredential() async throws {
        let fixture = try Fixture()
        try await fixture.signIn(user: fixture.userB, server: fixture.serverB, token: "device-session")
        let savedIndex = try fixture.store.loadAccountIndex()
        let index = try #require(savedIndex)
        let account = SessionCredential(user: fixture.userB).account
        let slot = try #require(index.credentialSlots[account])
        #expect(index.lastSessionAccount == account)
        #expect(fixture.tokens.token(account: slot) == "device-session")
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userB)) == nil)
        let reopened = AppModel(serverStore: fixture.store, tokenStore: fixture.tokens, userDefaults: fixture.userDefaults)
        await reopened.restoreLastSession()
        #expect(reopened.currentSession?.user == fixture.userB)
        #expect(reopened.currentSession?.client.accessToken == "device-session")
    }

    #if os(iOS)
        @Test("Watch approvals expire and reject malformed or canceled codes")
        func watchApprovalValidation() {
            let date = Date()
            let request = WatchLinkRequest(id: UUID(), offerID: UUID(), code: "001234", createdAt: date)
            #expect(request.isValid(at: date))
            #expect(!request.isValid(at: date.addingTimeInterval(WatchLinkRequest.lifetime + 1)))
            let malformed = WatchLinkRequest(id: UUID(), offerID: request.offerID, code: "123ABC", createdAt: date)
            #expect(!malformed.isValid(at: date))
            var cancelled = request
            cancelled.isCancelled = true
            #expect(!cancelled.isValid(at: date))
        }
    #endif

    @Test("permission, offline and cancellation failures preserve the active credential")
    func nonAuthenticationErrors() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let session = try #require(fixture.appModel.currentSession)
        cleanup.events.removeAll()
        for error in [GusError.forbidden, .offline, .cancelled] {
            error.handleIfUnauthorized(session: session)
        }
        #expect(fixture.appModel.currentSession === session)
        #expect(fixture.tokens.token(for: SessionCredential(user: fixture.userA)) == "token-a")
        #expect(cleanup.events.isEmpty)
    }

    @Test("explicit sign out after expiry retains the account deletion policy")
    func signOutAfterExpiry() async throws {
        let cleanup = AccountCleanupSpy()
        let fixture = try Fixture(accountCleanup: cleanup.actions)
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        fixture.appModel.currentSession?.handleUnauthorized()
        cleanup.events.removeAll()
        await fixture.appModel.signOut()
        #expect(fixture.appModel.users == [fixture.userB])
        #expect(fixture.appModel.reauthentication == nil)
        #expect(cleanup.events.contains(.books(serverID: fixture.serverA.id, userID: fixture.userA.id)))
        #expect(cleanup.events.contains(.downloads(serverID: fixture.serverA.id, userID: fixture.userA.id)))
    }

    @Test("session invalidation does not retain departed owners and coalesces owner registration")
    func invalidationOwnership() async throws {
        let fixture = try Fixture()
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let session = try #require(fixture.appModel.currentSession)
        var owner: InvalidationOwner? = InvalidationOwner()
        weak let releasedOwner = owner
        try session.onInvalidation(of: #require(owner)) { $0.calls += 1 }
        owner = nil
        #expect(releasedOwner == nil)
        let retainedOwner = InvalidationOwner()
        session.onInvalidation(of: retainedOwner) { $0.calls += 10 }
        session.onInvalidation(of: retainedOwner) { $0.calls += 1 }
        session.invalidate()
        session.invalidate()
        #expect(retainedOwner.calls == 1)
    }

    @Test("account replacement waits for outgoing terminal reporting after synchronous invalidation")
    func accountSwitchFlushesTerminalReports() async throws {
        let fixture = try Fixture()
        try await fixture.appModel.restoreSavedSession(for: fixture.userA)
        let outgoing = try #require(fixture.appModel.currentSession)
        let owner = InvalidationOwner()
        let gate = AsyncStream<Void>.makeStream()
        let invalidated = AsyncStream<Void>.makeStream()
        let playbackID = UUID()
        outgoing.playbackReports.enqueue(.start, sessionID: playbackID) {}
        outgoing.onInvalidation(of: owner) { owner in
            owner.calls += 1
            outgoing.playbackReports.enqueue(.stop, sessionID: playbackID) {
                for await _ in gate.stream {
                    break
                }
                owner.calls += 1
            }
            invalidated.continuation.yield(())
        }
        let transition = Task { try await fixture.appModel.switchToStoredUser(fixture.userB) }
        for await _ in invalidated.stream {
            break
        }
        #expect(!outgoing.isActive)
        #expect(fixture.appModel.currentSession === outgoing)
        #expect(fixture.appModel.isTransitioning)
        #expect(owner.calls == 1)
        gate.continuation.yield(())
        gate.continuation.finish()
        try await transition.value
        #expect(owner.calls == 2)
        #expect(fixture.appModel.currentSession?.user == fixture.userB)
        #expect(!fixture.appModel.isTransitioning)
    }
}

@MainActor
private final class InvalidationOwner {
    var calls = 0
}

@MainActor
private final class AccountCleanupSpy {
    enum Event: Equatable {
        case spotlight(serverID: String, userID: String)
        case topShelf
        case books(serverID: String, userID: String)
        case downloads(serverID: String, userID: String)
        case watch(serverID: String, userID: String)
    }

    var events: [Event] = []

    var actions: AppModel.AccountCleanupActions {
        AppModel.AccountCleanupActions(
            clearSearchIndex: { [self] serverID, userID in
                events.append(.spotlight(serverID: serverID, userID: userID))
            },
            clearTopShelf: { [self] in
                events.append(.topShelf)
            },
            clearBookState: { [self] scope in
                events.append(.books(serverID: scope.serverID, userID: scope.userID))
            },
            clearDownloads: { [self] scope in
                events.append(.downloads(serverID: scope.serverID, userID: scope.userID))
            },
            cancelWatchApproval: { [self] server, user in
                events.append(.watch(serverID: server.id, userID: user.id))
            }
        )
    }
}

private final class MemoryTokenStore: TokenStore {
    private var tokens: [String: String] = [:]
    var rejectSlots = false
    var slotCount: Int {
        tokens.keys.filter { $0.hasPrefix("credential-slot:") }.count
    }

    func storeToken(_ token: String, account: String) throws {
        guard !rejectSlots else { throw AccountPersistenceError.credentialWrite }
        setToken(token, account: account)
    }

    func token(for credential: SessionCredential) -> String? {
        tokens[credential.account]
    }

    func token(account: String) -> String? {
        tokens[account]
    }

    func setToken(_ token: String, for credential: SessionCredential) {
        tokens[credential.account] = token
    }

    func setToken(_ token: String, account: String) {
        tokens[account] = token
    }

    func deleteToken(for credential: SessionCredential) {
        tokens[credential.account] = nil
    }

    func deleteToken(account: String) {
        tokens[account] = nil
    }
}

private struct Fixture {
    let directory: URL
    let store: ServerStore
    let tokens: MemoryTokenStore
    let userDefaults: UserDefaults
    let serverA: ServerConnection
    let serverB: ServerConnection
    let userA: StoredUser
    let userB: StoredUser
    let appModel: AppModel
    let responses: AuthenticationResponseState

    @MainActor
    func signIn(user: StoredUser, server: ServerConnection, token: String) async throws {
        let result = AuthenticationResult(accessToken: token, user: UserDto(id: user.id, name: user.name))
        try responses.append(.http(200, JSONEncoder().encode(result)))
        try await appModel.signIn(to: server, username: user.name, password: "fixture-password")
    }

    @MainActor
    init(
        seedTokenA: Bool = true,
        seedTokenB: Bool = true,
        accountCleanup: AppModel.AccountCleanupActions = .live
    ) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = ServerStore(directory: directory)
        tokens = MemoryTokenStore()
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        serverA = try ServerConnection(
            id: "server-a",
            name: "Psych Office",
            url: #require(URL(string: "https://psych.example.com"))
        )
        serverB = try ServerConnection(
            id: "server-b",
            name: "SBPD",
            url: #require(URL(string: "https://sbpd.example.com"))
        )
        userA = StoredUser(id: "user-a", name: "Gus", serverID: serverA.id)
        userB = StoredUser(id: "user-b", name: "Shawn", serverID: serverB.id)

        store.saveServers([serverA, serverB])
        store.saveUsers([userA, userB])
        if seedTokenA {
            tokens.setToken("token-a", for: SessionCredential(user: userA))
        }
        if seedTokenB {
            tokens.setToken("token-b", for: SessionCredential(user: userB))
        }
        responses = AuthenticationResponseState(replies: [])
        let configuration = AuthenticationURLProtocol.configuration(for: responses)
        appModel = AppModel(
            serverStore: store,
            tokenStore: tokens,
            userDefaults: userDefaults,
            accountCleanup: accountCleanup,
            clientFactory: { url, token, delegate in
                JellyfinClient(configuration: .init(url: url, accessToken: token, client: "GusTests", deviceName: "Tests", deviceID: "device", version: "1"), delegate: delegate, sessionConfiguration: configuration)
            }
        )
    }
}
