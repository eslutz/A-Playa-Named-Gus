import AVFoundation
import Foundation
@testable import Gus
import Testing

@MainActor
@Suite("Jellyfin promotional playback", .serialized)
struct PromotionalPlaybackTests {
    @Test(arguments: [false, true], [false, true])
    func preferencesAreIndependentAndAccountScoped(movies: Bool, episodes: Bool) throws {
        let suite = "Gus.PromoTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = AccountScope(serverID: "server", userID: "user")
        let otherAccount = AccountScope(serverID: "server", userID: "other")
        let otherServer = AccountScope(serverID: "other", userID: "user")

        #expect(!PlaybackPreferences.allowsPromo(.movieStart, scope: account, defaults: defaults))
        #expect(!PlaybackPreferences.allowsPromo(.episodeStart, scope: account, defaults: defaults))
        defaults.set(movies, forKey: PlaybackPreferences.promoKey(.movieStart, scope: account))
        defaults.set(episodes, forKey: PlaybackPreferences.promoKey(.episodeStart, scope: account))

        #expect(PlaybackPreferences.allowsPromo(.movieStart, scope: account, defaults: defaults) == movies)
        #expect(PlaybackPreferences.allowsPromo(.episodeStart, scope: account, defaults: defaults) == episodes)
        #expect(PlaybackPreferences.allowsPromo(.episodeAutoplay, scope: account, defaults: defaults) == episodes)
        #expect(!PlaybackPreferences.allowsPromo(.episodeAutoplay, scope: otherAccount, defaults: defaults))
        #expect(!PlaybackPreferences.allowsPromo(.movieStart, scope: otherServer, defaults: defaults))
    }

    @Test func jellyfinItemIDsAcceptCompactAndDashedForms() {
        let compact = "a78d373621cf46dda3a7c12d5d923b99"
        let dashed = "a78d3736-21cf-46dd-a3a7-c12d5d923b99"
        #expect(UUID(jellyfinItemID: compact) == UUID(uuidString: dashed))
        #expect(UUID(jellyfinItemID: compact.uppercased())?.jellyfinItemID == compact)
        #expect(UUID(jellyfinItemID: dashed)?.jellyfinItemID == compact)
        #expect(UUID(jellyfinItemID: String(repeating: "G", count: 32)) == nil)
    }

    @Test func decodesCompactProjectionistSelection() throws {
        let json = """
        {"version":1,"selectionId":"a78d373621cf46dda3a7c12d5d923b99","items":["B1E87334BFC64873B19CA3056461587A"]}
        """
        let selection = try JSONDecoder().decode(PromoSelection.self, from: Data(json.utf8))
        #expect(selection.version == 1)
        #expect(selection.selectionId?.jellyfinItemID == "a78d373621cf46dda3a7c12d5d923b99")
        #expect(selection.items.map(\.jellyfinItemID) == ["b1e87334bfc64873b19ca3056461587a"])
        let empty = try JSONDecoder().decode(
            PromoSelection.self, from: Data(#"{"version":1,"selectionId":null,"items":[]}"#.utf8)
        )
        #expect(empty.selectionId == nil)
        #expect(empty.items.isEmpty)
    }

    @Test func nativePromoDefaultsAndEpisodeInterval() {
        let options = PromoOptions()
        #expect(options.library == nil)
        #expect(options.trailers && !options.unrated)
        #expect(options.movies == 2 && options.episodes == 1)
        let target = MediaItem(providerKind: .jellyfin, id: UUID().jellyfinItemID)
        let clip = MediaItem(providerKind: .jellyfin, id: UUID().jellyfinItemID, officialRating: "G")
        let candidate = PromoCandidate(item: clip, movie: nil)
        #expect(options.select([candidate], target: target, placement: .episodeAutoplay, history: ["episode": 99999], now: 100_000).isEmpty)
        #expect(options.select([candidate, candidate], target: target, placement: .movieStart, history: [:], now: 100_000).count == 1)
    }

    @Test func authorizationIsScopedToTheJellyfinOrigin() throws {
        let base = try #require(URL(string: "https://jellyfin.example.invalid/base"))
        let clip = try #require(URL(string: "https://jellyfin.example.invalid/base/video.m3u8?foo=1&api_key=old"))
        let secured = try #require(StreamURLBuilder.promoPlaybackURL(clip, serverURL: base, accessToken: "test"))
        let query = try #require(URLComponents(url: secured, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(secured.path == "/base/video.m3u8")
        #expect(query == [.init(name: "foo", value: "1"), .init(name: "ApiKey", value: "test")])
        for value in ["https://other.example.invalid/video", "http://jellyfin.example.invalid/video", "https://jellyfin.example.invalid:444/video"] {
            let external = try #require(URL(string: value))
            #expect(StreamURLBuilder.promoPlaybackURL(external, serverURL: base, accessToken: "test") == nil)
        }
    }

    @Test(arguments: [PlaybackStartIntent.automatic, .fromBeginning])
    func refreshedResumeAndExplicitRestart(intent: PlaybackStartIntent) async throws {
        let fixture = try Fixture(type: .episode, intent: intent, refreshedTicks: 1_000_000)
        defer { fixture.store.teardown() }
        await fixture.store.prepare()

        if intent == .fromBeginning {
            #expect(fixture.provider.promoSelections.map(\.placement) == [.episodeStart])
            #expect(fixture.provider.promoSelections.first?.fromBeginning == true)
            #expect(fixture.provider.promoSelections.first?.ticks == 0)
            #expect(fixture.provider.playbackRequestedStartTicks == [0])
        } else {
            #expect(fixture.provider.promoSelections.isEmpty)
            #expect(fixture.provider.playbackRequestedStartTicks == [1_000_000])
        }
        #expect(fixture.store.state == .ready)
    }

    @Test(arguments: [true, false])
    func cancelOrSkipWhileLookingUp(dismiss: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.provider.promoSelectionHandler = {
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        let preparation = Task { await fixture.store.prepare() }
        try await wait { !fixture.store.skipActions.isEmpty }
        let action = try #require(fixture.store.skipActions.first)
        #expect(action.id == "VideoPlayer.skipPromotions")
        if dismiss {
            fixture.session.invalidate()
        } else {
            await fixture.store.skip(action)
        }
        await preparation.value
        #expect(fixture.store.state == (dismiss ? .idle : .ready))
        #expect(fixture.provider.playbackResolutionCallCount == (dismiss ? 0 : 1))
        #expect(fixture.provider.promoStarts.isEmpty)
        #expect(fixture.store.skipActions.isEmpty)
    }

    @Test(arguments: [true, false])
    func skipClipOrSkipSequenceBeforePlayback(skipSequence: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        let preparation = Task { await fixture.store.prepare() }
        try await wait { fixture.store.skipActions.count == 2 }
        let player = try #require(fixture.store.player)
        let outgoing = try #require(player.currentItem)
        let actions = fixture.store.skipActions
        #expect(fixture.store.item.id == fixture.feature.id)
        #expect(!fixture.store.hasStartedPlayback)
        #expect(fixture.provider.playbackReports.isEmpty)
        await fixture.store.skip(actions[skipSequence ? 1 : 0])
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: outgoing)
        await preparation.value
        try await wait { fixture.provider.releasedPlaybackResources.count == 1 }
        #expect(fixture.store.player === player)
        #expect(player.currentItem !== outgoing)
        #expect(fixture.provider.playbackResolutionCallCount == 1)
        #expect(fixture.store.naturalCompletionRevision == 0)
        #expect(fixture.store.skipActions.isEmpty)
        #expect(fixture.provider.playbackReports.allSatisfy { $0.context.itemID == fixture.feature.id })
    }

    @Test func pauseBeforeFirstFrameSurvivesSkip() async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        let preparation = Task { await fixture.store.prepare() }
        try await wait { fixture.store.skipActions.count == 2 }
        let player = try #require(fixture.store.player)
        player.pause()
        try await fixture.store.skip(#require(fixture.store.skipActions.last))
        await preparation.value
        #expect(player.rate == 0)
        #expect(!fixture.store.isPresentingPromotion)
    }

    #if os(macOS)
        @Test func promoPausesExistingMacOwner() async throws {
            let fixture = try Fixture()
            defer { fixture.store.teardown() }
            let prior = NowPlayingController.makePlayer(item: AVPlayerItem(url: fixture.promoResolution.url))
            let owner = NowPlayingController()
            owner.start(player: prior, item: fixture.feature, artworkURL: nil)
            defer { prior.pause(); owner.stop() }
            prior.play()
            #expect(prior.rate > 0)
            fixture.selectClip()
            let preparation = Task { await fixture.store.prepare() }
            try await wait { fixture.store.skipActions.count == 2 }
            #expect(prior.rate == 0)
            fixture.store.endPromotions()
            await preparation.value
        }
    #endif

    @Test func skippingFirstClipKeepsSequenceActive() async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        let second = UUID()
        fixture.provider.promoSelectionHandler = {
            PromoSelection(version: 1, selectionId: fixture.selectionID, items: [fixture.clipID, second])
        }
        fixture.provider.itemHandler = { id in
            if id == fixture.feature.id {
                return fixture.feature
            }
            return MediaItem(id: id, officialRating: "G", type: .video)
        }
        let preparation = Task { await fixture.store.prepare() }
        try await wait { fixture.store.skipActions.count == 2 }
        let first = try #require(fixture.store.player?.currentItem)
        try await fixture.store.skip(#require(fixture.store.skipActions.first))
        try await wait { fixture.store.skipActions.count == 2 && fixture.store.player?.currentItem !== first }
        #expect(!fixture.store.hasStartedPlayback)
        try await fixture.store.skip(#require(fixture.store.skipActions.last))
        await preparation.value
        #expect(fixture.provider.playbackResolutionCallCount == 1)
        try await wait { fixture.provider.releasedPlaybackResources.count == 2 }
    }

    @Test func latePromoAllocationIsReleasedAfterSkip() async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        var allocation: CheckedContinuation<PlaybackSourceResolution, Never>?
        fixture.provider.promoPlaybackHandler = {
            await withCheckedContinuation { allocation = $0 }
        }
        let preparation = Task { await fixture.store.prepare() }
        do {
            try await wait { allocation != nil }
            try await fixture.store.skip(#require(fixture.store.skipActions.first))
            await preparation.value
            #expect(fixture.store.state == .ready)
            #expect(fixture.provider.playbackResolutionCallCount == 1)
            #expect(fixture.provider.promoStarts.isEmpty)
            let continuation = try #require(allocation)
            allocation = nil
            continuation.resume(returning: fixture.promoResolution)
            try await wait { fixture.provider.releasedPlaybackResources.count == 1 }
        } catch {
            allocation?.resume(returning: fixture.promoResolution)
            preparation.cancel()
            await preparation.value
            throw error
        }
    }

    @Test func autoplayPlacesPromoAfterPriorFeatureStop() async throws {
        let fixture = try Fixture(type: .episode)
        var next = fixture.feature
        next.id = UUID().jellyfinItemID
        next.indexNumber = 2
        let clip = MediaItem(id: fixture.clipID.jellyfinItemID, officialRating: "G", type: .video)
        let items = [fixture.feature, next, clip]
        fixture.provider.itemHandler = { id in
            try #require(items.first { $0.id == id })
        }
        fixture.provider.seasonsHandler = { [MediaItem(id: "season", indexNumber: 1, type: .season)] }
        fixture.provider.episodesHandler = { _ in MediaItemPage(items: Array(items.prefix(2)), totalRecordCount: 2) }
        defer { fixture.store.teardown() }

        await fixture.store.prepare()
        try await wait { fixture.store.hasStartedPlayback }
        let firstPlayerItem = try #require(fixture.store.player?.currentItem)
        fixture.selectClip()
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: firstPlayerItem)
        try await wait { fixture.store.skipActions.count == 2 }

        #expect(fixture.provider.promoSelections.map(\.placement) == [.episodeStart, .episodeAutoplay])
        #expect(fixture.store.item.id == next.id)
        #expect(!fixture.store.hasStartedPlayback)
        try await fixture.store.skip(#require(fixture.store.skipActions.last))
        try await wait { fixture.store.hasStartedPlayback }
        await fixture.session.playbackReports.flush()
        let boundaries = fixture.provider.playbackReports.filter { $0.kind != "progress" }
        #expect(boundaries.map(\.kind) == ["start", "stop", "start"])
        #expect(boundaries.map(\.context.itemID) == [fixture.feature.id, fixture.feature.id, next.id])
        #expect(fixture.store.naturalCompletionRevision == 0)
    }

    @Test func failedPromoStreamFallsThroughAndReleasesItsResource() async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        fixture.provider.promoPlaybackHandler = {
            var resolution = fixture.promoResolution
            resolution.url = missing
            return resolution
        }
        await fixture.store.prepare()
        try await wait { fixture.provider.releasedPlaybackResources.count == 1 }
        #expect(fixture.store.state == .ready)
        #expect(fixture.provider.promoStarts.isEmpty)
        #expect(fixture.provider.playbackResolutionCallCount == 1)
    }

    @Test func disallowedAdvertisedClipIsNeverResolved() async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.selectClip()
        fixture.provider.itemHandler = { id in
            if id == fixture.clipID.jellyfinItemID {
                return MediaItem(id: id, officialRating: "R", type: .movie)
            }
            return fixture.feature
        }
        await fixture.store.prepare()
        #expect(fixture.store.state == .ready)
        #expect(fixture.provider.promoSelections.count == 1)
        #expect(fixture.provider.promoStarts.isEmpty)
        #expect(fixture.provider.releasedPlaybackResources.isEmpty)
    }

    @Test(arguments: [0, 2])
    func emptyOrUnsupportedSelectionUsesPrimary(version: Int) async throws {
        let fixture = try Fixture()
        defer { fixture.store.teardown() }
        fixture.provider.promoSelectionHandler = {
            PromoSelection(version: version == 0 ? 1 : version, selectionId: nil, items: [])
        }
        await fixture.store.prepare()
        #expect(fixture.provider.promoSelections.map(\.placement) == [.movieStart])
        #expect(fixture.store.state == .ready)
        #expect(fixture.provider.playbackResolutionCallCount == 1)
    }

    /// Point the runner at a private JSON file created for an isolated Jellyfin instance.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GUS_PROMO_LIVE_CONFIG"] != nil))
    func streamsApprovedFamilyPromoOnIsolatedJellyfin() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["GUS_PROMO_LIVE_CONFIG"])
        let fixture = try JSONDecoder().decode(LiveFixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))

        for viewer in fixture.viewers {
            let client = JellyfinClientFactory.makeClient(url: fixture.baseURL, accessToken: viewer.token)
            let session = SessionStore(
                client: client,
                user: StoredUser(id: viewer.id, name: "Fixture Viewer", serverID: "isolated-promo-fixture"),
                server: ServerConnection(id: "isolated-promo-fixture", name: "Jellyfin Fixture", url: fixture.baseURL)
            )
            let provider = session.mediaProvider
            let promos = try #require(provider as? JellyfinMediaProviderSession)
            promos.promoKey = "fixture." + UUID().uuidString
            defer {
                UserDefaults.standard.removeObject(forKey: promos.promoKey)
                UserDefaults.standard.removeObject(forKey: promos.promoKey + ".history")
            }
            let originalViews = try await promos.promoLibraries()
            #expect(originalViews.contains { $0.id == viewer.libraryID })
            promos.promoOptions = PromoOptions(library: viewer.libraryID, trailers: false, cooldown: 0)
            let views = try await promos.userViews()
            #expect(!views.contains { $0.id == viewer.libraryID })
            #expect(views.count == originalViews.count - 1)
            #expect(await promos.isPromoSelectionAvailable())
            let feature = try await PlaybackDeadline.run(for: .seconds(10)) {
                try await provider.item(id: viewer.featureID)
            }
            let before = try await PlaybackDeadline.run(for: .seconds(10)) {
                try await provider.item(id: viewer.clipID).userData
            }
            let featureID = try #require(UUID(jellyfinItemID: viewer.featureID))
            let clipID = try #require(UUID(jellyfinItemID: viewer.clipID))
            let clip = try await provider.item(id: viewer.clipID)
            let query = MediaItemQuery(includeTypes: [.movie], startIndex: 0, limit: 100)
            let movies = try await provider.items(query: query)
            let ids = movies.items.compactMap { $0.id.flatMap(UUID.init(jellyfinItemID:)) }
            #expect(ids.contains(featureID))
            #expect(!ids.contains(clipID))
            let clipName: String = try #require(clip.name)
            let search = MediaItemQuery(searchTerm: clipName, startIndex: 0, limit: 100, isRecursive: true)
            let matches = try await provider.items(query: search)
            #expect(!matches.items.contains { $0.id.flatMap(UUID.init(jellyfinItemID:)) == clipID })
            promos.promoOptions = PromoOptions(trailers: false)
            let restored = try await provider.items(query: query)
            #expect(restored.items.contains { $0.id.flatMap(UUID.init(jellyfinItemID:)) == clipID })
            promos.promoOptions = PromoOptions(library: viewer.libraryID, trailers: false, cooldown: 0)
            #expect(await promos.isPromoSelectionAvailable())
            let store = PlaybackStore(
                request: PlaybackRequest(item: feature, maxStreamingBitrate: viewer.maxBitrate),
                session: session, playbackRefresh: PlaybackRefreshStore(),
                contentPolicy: { .init(manual: .off, hideUnrated: false) },
                permitsPromotions: { _, _ in true },
                activateAudioSession: { _ in }
            )
            let preparation = Task { await store.prepare() }
            do {
                try await wait(timeout: .seconds(12)) {
                    store.isPresentingPromotion && (store.player?.currentTime().seconds ?? 0) > 0.1
                }
                let asset = try #require(store.player?.currentItem?.asset as? AVURLAsset)
                let expectedClipID = try #require(UUID(jellyfinItemID: viewer.clipID))
                let playsExpectedClip = asset.url.pathComponents.contains {
                    UUID(jellyfinItemID: $0) == expectedClipID
                }
                let isTranscoded = asset.url.pathExtension == "m3u8"
                #expect(playsExpectedClip)
                #expect(isTranscoded == viewer.expectsTranscoding)
                #expect(!store.hasStartedPlayback)
                #expect(store.positionTicks == 0)
                try await store.skip(#require(store.skipActions.first))
                await preparation.value
                try await wait(timeout: .seconds(12)) { store.hasStartedPlayback }
                store.teardown()
                await session.playbackReports.flush()
                let after = try await PlaybackDeadline.run(for: .seconds(10)) {
                    try await provider.item(id: viewer.clipID).userData
                }
                #expect(after == before)
            } catch {
                store.teardown()
                preparation.cancel()
                await preparation.value
                throw error
            }
        }
    }

    private struct LiveFixture: Decodable {
        let baseURL: URL
        let viewers: [Viewer]

        struct Viewer: Decodable {
            let id: String
            let token: String
            let featureID: String
            let libraryID: String
            let clipID: String
            let maxBitrate: Int?
            let expectsTranscoding: Bool
        }
    }

    private func wait(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private struct Fixture {
        let feature: MediaItem
        let clipID = UUID()
        let selectionID = UUID()
        let session: SessionStore
        let provider: FakeMediaProviderSession
        let store: PlaybackStore
        let promoResolution: PlaybackSourceResolution

        @MainActor init(
            type: MediaItemType = .movie, intent: PlaybackStartIntent = .automatic,
            refreshedTicks: Int? = nil
        ) throws {
            let url = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
            let server = URL(string: "https://example.invalid")!
            let feature = MediaItem(
                id: UUID().jellyfinItemID, indexNumber: 1, officialRating: "G",
                parentID: "season", seriesID: "series", type: type
            )
            self.feature = feature
            var refreshed = feature
            refreshed.userData = refreshedTicks.map { MediaUserData(playbackPositionTicks: $0) }
            let clip = MediaItem(id: clipID.jellyfinItemID, officialRating: "G", type: .video)
            provider = FakeMediaProviderSession(capabilities: .init())
            provider.itemHandler = { $0 == clip.id ? clip : refreshed }
            provider.playbackHandler = {
                PlaybackSourceResolution(
                    url: url, playSessionID: "feature", mediaSourceID: nil, playMethod: .directPlay,
                    stereoLayout: .none, stereoFallbackReason: nil
                )
            }
            promoResolution = PlaybackSourceResolution(
                url: url, playSessionID: "promo", mediaSourceID: nil, playMethod: .transcode,
                stereoLayout: .none, stereoFallbackReason: nil,
                resource: PlaybackResource(liveStreamID: nil, playSessionID: "promo", isTranscoding: true)
            )
            let serverID = UUID().uuidString
            session = SessionStore(
                client: JellyfinClientFactory.makeClient(url: server),
                user: StoredUser(id: UUID().uuidString, name: "Viewer", serverID: serverID),
                server: ServerConnection(id: serverID, name: "Server", url: server),
                mediaProvider: provider
            )
            store = PlaybackStore(
                request: PlaybackRequest(item: feature, start: intent), session: session,
                playbackRefresh: PlaybackRefreshStore(),
                contentPolicy: { .init(manual: .general, hideUnrated: true) },
                permitsPromotions: { _, _ in true },
                activateAudioSession: { _ in }
            )
        }

        @MainActor func selectClip() {
            provider.promoSelectionHandler = {
                PromoSelection(version: 1, selectionId: selectionID, items: [clipID])
            }
            provider.promoPlaybackHandler = { promoResolution }
        }
    }
}
