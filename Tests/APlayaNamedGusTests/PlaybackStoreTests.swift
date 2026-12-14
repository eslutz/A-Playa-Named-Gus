import Foundation
@testable import Gus
import Testing

/// Note: PlaybackStore requires AVFoundation and a live SessionStore, which makes
/// full unit testing complex. These tests cover the pure-logic portions.
/// Full state-machine tests require integration-level setup with a mock session.
@MainActor
@Suite("Playback store — pure logic")
struct PlaybackStoreTests {
    @Test("PlaybackQuality ordering: cases run from highest to lowest bitrate")
    func qualityOrdering() {
        let qualities = PlaybackQuality.allCases
        let bitrates = qualities.map { $0.maxStreamingBitrate }
        let sorted = bitrates.sorted(by: >)
        #expect(bitrates == sorted, "PlaybackQuality cases should be ordered from highest to lowest bitrate")
    }

    @Test("PlaybackQuality.maximum has 120 Mbps bitrate")
    func maximumQualityBitrate() {
        #expect(PlaybackQuality.maximum.maxStreamingBitrate == 120_000_000)
    }

    @Test("PlaybackQuality.high has 20 Mbps bitrate")
    func highQualityBitrate() {
        #expect(PlaybackQuality.high.maxStreamingBitrate == 20_000_000)
    }

    @Test("PlaybackQuality.medium has 8 Mbps bitrate")
    func mediumQualityBitrate() {
        #expect(PlaybackQuality.medium.maxStreamingBitrate == 8_000_000)
    }

    @Test("PlaybackQuality.low has 3 Mbps bitrate")
    func lowQualityBitrate() {
        #expect(PlaybackQuality.low.maxStreamingBitrate == 3_000_000)
    }

    @Test("PlaybackQuality raw values round-trip through stored accessor")
    func qualityRoundTrip() {
        for quality in PlaybackQuality.allCases {
            UserDefaults.standard.set(quality.rawValue, forKey: PlaybackQuality.defaultsKey)
            #expect(PlaybackQuality.stored == quality, "Expected stored quality to equal \(quality)")
        }
        UserDefaults.standard.removeObject(forKey: PlaybackQuality.defaultsKey)
    }

    @Test("PlaybackQuality.stored defaults to .maximum when key absent")
    func storedDefaultsToMaximum() {
        UserDefaults.standard.removeObject(forKey: PlaybackQuality.defaultsKey)
        #expect(PlaybackQuality.stored == .maximum)
    }

    @Test("PlaybackPreferences.autoPlaysNextEpisode defaults to true")
    func autoPlayNextEpisodeDefault() {
        UserDefaults.standard.removeObject(forKey: PlaybackPreferences.autoPlayNextEpisodeKey)
        #expect(PlaybackPreferences.autoPlaysNextEpisode == true)
    }

    @Test("PlaybackPreferences.autoPlaysNextEpisode reflects stored value")
    func autoPlayNextEpisodeReadsStoredValue() {
        UserDefaults.standard.set(false, forKey: PlaybackPreferences.autoPlayNextEpisodeKey)
        #expect(PlaybackPreferences.autoPlaysNextEpisode == false)
        UserDefaults.standard.set(true, forKey: PlaybackPreferences.autoPlayNextEpisodeKey)
        #expect(PlaybackPreferences.autoPlaysNextEpisode == true)
        UserDefaults.standard.removeObject(forKey: PlaybackPreferences.autoPlayNextEpisodeKey)
    }

    @Test("PlaybackQuality has four cases covering all tiers")
    func qualityCaseCount() {
        #expect(PlaybackQuality.allCases.count == 4)
    }

    @Test("PlaybackQuality case identifiers match raw values")
    func qualityIdentifiers() {
        for quality in PlaybackQuality.allCases {
            #expect(quality.id == quality.rawValue)
        }
    }

    @Test("Skip actions are bounded by their segments and preserve post-credits footage")
    func skipSegments() throws {
        let second = PlaybackTime.ticksPerSecond
        let intro = try #require(PlaybackSegment(kind: .intro, startTicks: second, endTicks: 2 * second))
        #expect(intro.destination(at: second - 1, duration: 10 * second) == nil)
        #expect(intro.destination(at: second, duration: 10 * second) == .seek(2 * second))
        #expect(intro.destination(at: 2 * second, duration: 10 * second) == nil)
        #expect(intro.destination(at: second, duration: 2 * second) == nil)

        let credits = try #require(PlaybackSegment(kind: .credits, startTicks: 6 * second, endTicks: 8 * second))
        #expect(credits.destination(at: 6 * second, duration: 10 * second) == .seek(8 * second))
        #expect(credits.destination(at: 6 * second, duration: 8 * second) == .complete)
        #expect(credits.destination(at: 6 * second, duration: 8 * second + 1) == .complete)
        #expect(credits.destination(at: 6 * second, duration: 7 * second) == nil)
        #expect(PlaybackSegment(kind: .intro, startTicks: -1, endTicks: second) == nil)
        #expect(PlaybackSegment(kind: .credits, startTicks: second, endTicks: second) == nil)
        #expect(PlaybackSegment(kind: .credits, startTicks: nil, endTicks: second) == nil)
    }

    @Test("Episode successor skips the playing item, crosses ordinary seasons and fences specials")
    func orderedEpisodeSuccessor() async throws {
        let provider = FakeMediaProviderSession(capabilities: .init())
        func episode(_ id: String, season: String, number: Int) -> MediaItem {
            MediaItem(id: id, indexNumber: number, parentID: season, seriesID: "series", type: .episode)
        }
        let special = episode("special", season: "specials", number: 1)
        let first = episode("first", season: "season-1", number: 1)
        let second = episode("second", season: "season-1", number: 2)
        let third = episode("third", season: "season-2", number: 1)
        provider.seasonsHandler = {
            [
                MediaItem(id: "specials", indexNumber: 0, type: .season),
                MediaItem(id: "season-1", indexNumber: 1, type: .season),
                MediaItem(id: "season-2", indexNumber: 2, type: .season),
            ]
        }
        provider.episodesHandler = { season in
            let episodes = switch season {
            case "specials": [special]
            case "season-1": [first, second]
            default: [third]
            }
            return MediaItemPage(items: episodes, totalRecordCount: episodes.count)
        }
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: first, provider: provider, admits: { _ in true })?.id == second.id)
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: second, provider: provider, admits: { _ in true })?.id == third.id)
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: first, provider: provider, admits: { $0.id != second.id }) == nil)
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: third, provider: provider, admits: { _ in true }) == nil)
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: special, provider: provider, admits: { _ in true }) == nil)
    }

    @Test("Same-season autoplay avoids fetching the series season list")
    func sameSeasonSuccessor() async throws {
        let provider = FakeMediaProviderSession(capabilities: .init())
        let first = MediaItem(id: "first", indexNumber: 1, parentID: "season", parentIndexNumber: 1, seriesID: "series", type: .episode)
        let second = MediaItem(id: "second", indexNumber: 2, parentID: "season", parentIndexNumber: 1, seriesID: "series", type: .episode)
        provider.seasonsHandler = { throw URLError(.timedOut) }
        provider.episodesHandler = { season in
            #expect(season == "season")
            return MediaItemPage(items: [first, second], totalRecordCount: 2)
        }
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: first, provider: provider, admits: { _ in true })?.id == second.id)
        #expect(try await PlaybackStore.orderedEpisodeSuccessor(after: first, provider: provider, admits: { $0.id != second.id }) == nil)
    }

    @Test("Live seeks are unavailable without a DVR window and clamp to its nearest playable point")
    func liveSeekWindows() {
        #expect(NowPlayingController.clampedLiveSeek(10, to: []) == nil)
        #expect(NowPlayingController.clampedLiveSeek(.infinity, to: [100 ... 120]) == nil)
        let ranges: [ClosedRange<Double>] = [100 ... 120, 140 ... 160]
        #expect(NowPlayingController.clampedLiveSeek(20, to: ranges) == 100)
        #expect(NowPlayingController.clampedLiveSeek(150, to: ranges) == 150)
        #expect(NowPlayingController.clampedLiveSeek(125, to: ranges) == 120)
        #expect(NowPlayingController.clampedLiveSeek(138, to: ranges) == 140)
        #expect(NowPlayingController.clampedLiveSeek(190, to: ranges) == 160)
    }
}
