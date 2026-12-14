import AVFoundation
import Foundation
@testable import Gus
import JellyfinAPI
import Testing
#if os(iOS) || os(tvOS) || os(visionOS)
    import UIKit
#endif
#if GUS_PLAYBACK_SOAK && (os(macOS) || (os(iOS) && targetEnvironment(simulator)))
    import Darwin
    import OSLog
#endif

@MainActor
@Suite("Playback lifecycle policies")
struct PlaybackLifecyclePolicyTests {
    #if GUS_PLAYBACK_SOAK && (os(macOS) || (os(iOS) && targetEnvironment(simulator)))
        /// Explicit opt-in only. Run this case alone so RSS includes no parallel tests.
        @Test("native audio wall-clock soak")
        func nativeAudioWallClockSoak() async throws {
            guard let raw = ProcessInfo.processInfo.environment["GUS_PLAYBACK_SOAK_SECONDS"], let seconds = Double(raw), seconds.isFinite, seconds >= 1 else {
                Issue.record("GUS_PLAYBACK_SOAK_SECONDS must be a finite duration of at least one second")
                return
            }
            #if os(iOS) && targetEnvironment(simulator)
                let requestedAt = Date()
                let initialState = UIApplication.shared.applicationState.rawValue
                let active = await ActivePlaybackTestHostPrerequisite().wait(timeout: .seconds(15))
                let observedAt = Date()
                let observedState = UIApplication.shared.applicationState.rawValue
                print("Simulator soak host prerequisite: requested=\(requestedAt) initialState=\(initialState) observed=\(observedAt) observedState=\(observedState) active=\(active)")
                try #require(active, "Simulator playback host must become active before the soak; requested=\(requestedAt), observed=\(observedAt), initialState=\(initialState), observedState=\(observedState)")
            #endif
            // The test host owns this path on every platform. The result attachment
            // remains authoritative; runners never need access to the app container.
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("gus-native-playback-soak-\(UUID().uuidString).json")
            let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
            let item = MediaItem(id: "native-soak", type: .audio)
            provider.itemHandler = { _ in item }
            let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
            provider.audioHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "native-soak", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil) }
            let session = makeSession(provider)
            var nativePlayers: [WeakSoakPlayer] = []
            let store = AudioPlayerStore(session: session, tracks: [item], playerFactory: {
                let player = AVPlayer()
                nativePlayers.append(WeakSoakPlayer(player))
                return player
            })
            store.cycleRepeatMode()
            store.cycleRepeatMode()
            defer { store.teardown() }
            var report = NativeSoakReport(requestedSeconds: seconds)
            let soakLogger = Logger(subsystem: "dev.ericslutz.gus.playback-soak", category: "NativeSoak")
            let startedAt = ContinuousClock.now
            let deadline = startedAt + .seconds(seconds)
            await store.start()
            var nextSample = ContinuousClock.now
            while ContinuousClock.now < deadline {
                if case let .failed(message) = store.state {
                    Issue.record("Native soak playback failed: \(message)")
                    break
                }
                let observations = provider.drainPlaybackReports()
                report.starts += observations.filter { $0.kind == "start" }.count
                report.stops += observations.filter { $0.kind == "stop" }.count
                report.progress += observations.filter { $0.kind == "progress" }.count
                switch store.nativePlayer?.timeControlStatus {
                case .playing: report.playingSamples += 1
                case .waitingToPlayAtSpecifiedRate: report.waitingSamples += 1
                default: report.pausedOrPreparingSamples += 1
                }
                if ContinuousClock.now >= nextSample {
                    let elapsed = startedAt.duration(to: .now)
                    report.elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    report.samples.append(NativeSoakSample(elapsedSeconds: report.elapsedSeconds, residentBytes: Self.residentBytes(), createdPlayers: nativePlayers.count, retiredPlayersStillReferenced: nativePlayers.filter { $0.value != nil && $0.value !== store.nativePlayer }.count))
                    try await Self.writeSoakReport(report, to: output)
                    soakLogger.notice("elapsed=\(Int(report.elapsedSeconds), privacy: .public) rssBytes=\(report.samples.last?.residentBytes ?? 0, privacy: .public) createdPlayers=\(nativePlayers.count, privacy: .public) retiredReferenced=\(report.samples.last?.retiredPlayersStillReferenced ?? 0, privacy: .public) starts=\(report.starts, privacy: .public) stops=\(report.stops, privacy: .public)")
                    nextSample = ContinuousClock.now + .seconds(5)
                }
                try await Task.sleep(for: .seconds(1))
            }
            store.teardown()
            await session.playbackReports.flush()
            let final = provider.drainPlaybackReports()
            report.starts += final.filter { $0.kind == "start" }.count
            report.stops += final.filter { $0.kind == "stop" }.count
            report.progress += final.filter { $0.kind == "progress" }.count
            report.failedReports = session.playbackReports.failedCount
            report.timedOutReports = session.playbackReports.timedOutCount
            report.createdPlayers = nativePlayers.count
            // Native destruction can finish on AVFoundation's own queues.
            try await Task.sleep(for: .seconds(1))
            report.playersStillReferencedAfterClose = nativePlayers.filter { $0.value != nil }.count
            report.finished = true
            let elapsed = startedAt.duration(to: .now)
            report.elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            try await Self.writeSoakReport(report, to: output)
            try Attachment.record(String(decoding: JSONEncoder().encode(report), as: UTF8.self), named: "native-playback-soak.json")
            #expect(store.nativePlayer == nil)
            #expect(report.playingSamples > 0)
            #expect(report.starts > 0)
            #expect(report.starts == report.stops)
            #expect(report.failedReports == 0)
            #expect(report.timedOutReports == 0)
            #expect(report.playersStillReferencedAfterClose == 0)
            if seconds >= 60 {
                #expect(report.createdPlayers > 1)
            }
        }

        private final class WeakSoakPlayer {
            weak var value: AVPlayer?
            init(_ value: AVPlayer) {
                self.value = value
            }
        }

        private struct NativeSoakSample: Codable, Sendable {
            let elapsedSeconds: Double
            let residentBytes: UInt64?
            let createdPlayers: Int
            let retiredPlayersStillReferenced: Int
        }

        private struct NativeSoakReport: Codable, Sendable {
            let requestedSeconds: Double
            var elapsedSeconds = 0.0
            var starts = 0
            var stops = 0
            var progress = 0
            var playingSamples = 0
            var waitingSamples = 0
            var pausedOrPreparingSamples = 0
            var failedReports = 0
            var timedOutReports = 0
            var createdPlayers = 0
            var playersStillReferencedAfterClose = 0
            var finished = false
            var samples: [NativeSoakSample] = []
        }

        private static func residentBytes() -> UInt64? {
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
            }
            return result == KERN_SUCCESS ? UInt64(info.resident_size) : nil
        }

        private static func writeSoakReport(_ report: NativeSoakReport, to url: URL) async throws {
            let data = try JSONEncoder().encode(report)
            try await Task.detached { try data.write(to: url, options: .atomic) }.value
        }
    #endif

    @Test("thirty real native open/close cycles retire every item and report boundary")
    func nativeOpenCloseCycles() async throws {
        #if os(iOS) || os(tvOS) || os(visionOS)
            // Explicit native checks opt into a measured foreground precondition; production
            // background/Now Playing eligibility is deliberately not changed.
            if ProcessInfo.processInfo.environment["GUS_REQUIRE_ACTIVE_PLAYBACK_TEST_HOST"] == "1" {
                let requestedAt = Date()
                let initialState = UIApplication.shared.applicationState.rawValue
                let active = await ActivePlaybackTestHostPrerequisite().wait(timeout: .seconds(15))
                let observedAt = Date()
                let observedState = UIApplication.shared.applicationState.rawValue
                print("Native playback host prerequisite: requested=\(requestedAt) initialState=\(initialState) observed=\(observedAt) observedState=\(observedState) active=\(active)")
                try #require(active, "Playback test host must become active before native activation; requested=\(requestedAt), observed=\(observedAt), initialState=\(initialState), observedState=\(observedState)")
            }
        #endif
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "native-cycle", type: .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "cycle", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil) }
        let session = makeSession(provider)
        for cycle in 0 ..< 30 {
            let store = PlaybackStore(request: PlaybackRequest(item: item), session: session, playbackRefresh: PlaybackRefreshStore())
            await store.prepare()
            #if (os(iOS) || os(tvOS) || os(visionOS)) && DEBUG
                if cycle == 0, ProcessInfo.processInfo.environment["GUS_REQUIRE_ACTIVE_PLAYBACK_TEST_HOST"] == "1" {
                    print("First native preparation completed: observed=\(Date()) state=\(UIApplication.shared.applicationState.rawValue) activation=\(String(describing: PlaybackAudioSession.lastActivationResult)) playbackState=\(store.state)")
                }
            #endif
            let deadline = ContinuousClock.now + .seconds(45)
            while !store.hasStartedPlayback, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(store.hasStartedPlayback, "Cycle \(cycle) must reach actual playing")
            let player = try #require(store.player)
            let retiredItem = try #require(player.currentItem)
            store.teardown()
            store.teardown()
            #expect(player.currentItem == nil)
            #expect(store.player == nil)
            await session.playbackReports.flush()
            let reportsBeforeStaleEnd = provider.playbackReports.count
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: retiredItem)
            await Task.yield()
            #expect(provider.playbackReports.count == reportsBeforeStaleEnd)
        }
        let boundaries = provider.playbackReports.filter { $0.kind == "start" || $0.kind == "stop" }
        #expect(boundaries.count == 60)
        #expect(boundaries.enumerated().allSatisfy { $0.element.kind == ($0.offset.isMultiple(of: 2) ? "start" : "stop") })
    }

    @Test("ordered boundaries survive replacement and only pending progress is coalesced")
    func orderedReports() async {
        let queue = PlaybackReportQueue(timeout: .seconds(1))
        let first = UUID(), second = UUID()
        var events: [String] = []
        var release: CheckedContinuation<Void, Never>?
        queue.enqueue(.start, sessionID: first) {
            events.append("start-A")
            await withCheckedContinuation { release = $0 }
        }
        while release == nil {
            await Task.yield()
        }
        queue.enqueue(.progress, sessionID: first) { events.append("old-progress") }
        queue.enqueue(.progress, sessionID: first) { events.append("latest-progress") }
        queue.enqueue(.stop, sessionID: first) { events.append("stop-A") }
        queue.enqueue(.progress, sessionID: first) { events.append("late-progress") }
        queue.enqueue(.stop, sessionID: first) { events.append("duplicate-stop") }
        queue.enqueue(.start, sessionID: second) { events.append("start-B") }
        release?.resume()
        await queue.flush()
        #expect(events == ["start-A", "stop-A", "start-B"])
    }

    @Test("a timed out report releases the queue and records its outcome")
    func reportTimeout() async {
        let queue = PlaybackReportQueue(timeout: .milliseconds(10), boundaryTimeout: .milliseconds(10))
        let id = UUID()
        var stopped = false
        queue.enqueue(.start, sessionID: id) { try await Task.sleep(for: .seconds(2)) }
        queue.enqueue(.stop, sessionID: id) { stopped = true }
        await queue.flush()
        #expect(stopped)
        #expect(queue.timedOutCount == 1)
        #expect(queue.succeededCount == 1)
    }

    @Test("Start and stop have a separate deadline from progress")
    func reportBoundaryBudget() async {
        let queue = PlaybackReportQueue(timeout: .milliseconds(10), boundaryTimeout: .seconds(1))
        let id = UUID()
        queue.enqueue(.start, sessionID: id) { try await Task.sleep(for: .milliseconds(30)) }
        await queue.flush()
        queue.enqueue(.progress, sessionID: id) { try await Task.sleep(for: .seconds(1)) }
        await queue.flush()
        queue.enqueue(.stop, sessionID: id) { try await Task.sleep(for: .milliseconds(30)) }
        await queue.flush()
        #expect(queue.succeededCount == 2)
        #expect(queue.timedOutCount == 1)
    }

    @Test("A reading status barrier waits for an audiobook transport after the reporting deadline")
    func readingStatusWaitsForTransport() async {
        let queue = PlaybackReportQueue(timeout: .milliseconds(10), boundaryTimeout: .milliseconds(10))
        let reportID = UUID()
        var release: CheckedContinuation<Void, Never>?
        var transportFinished = false
        queue.enqueue(.start, sessionID: reportID, readingItemID: "book") {
            await withCheckedContinuation { release = $0 }
            transportFinished = true
        }
        while release == nil {
            await Task.yield()
        }
        await queue.flush()
        #expect(queue.timedOutCount == 1)

        var resetReady = false
        let waiter = Task {
            await queue.waitForReadingReports(itemID: "book")
            #expect(transportFinished)
            resetReady = true
        }
        await Task.yield()
        #expect(!resetReady)
        release?.resume()
        await waiter.value
        #expect(resetReady)

        queue.abandon(sessionID: reportID)
        #expect(!queue.hasActivePlayback)
    }

    @Test("late successful allocation is released after a deadline returns")
    func abandonedResolution() async {
        var release: CheckedContinuation<String, Never>?
        var discarded: [String] = []
        do {
            _ = try await PlaybackDeadline.run(for: .milliseconds(10), cancelOperation: false, onDiscard: { discarded.append($0) }) {
                await withCheckedContinuation { release = $0 }
            }
            Issue.record("Deadline unexpectedly succeeded")
        } catch { #expect(error is PlaybackDeadline.Timeout) }
        release?.resume(returning: "opened-live-stream")
        for _ in 0 ..< 100 where discarded.isEmpty {
            await Task.yield()
        }
        #expect(discarded == ["opened-live-stream"])
    }

    @Test("semantic memory is opt in, account scoped, same series and never reuses a stream index")
    func semanticTrackMemory() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let first = AccountScope(serverID: "server-a", userID: "same-user")
        let other = AccountScope(serverID: "server-b", userID: "same-user")
        let memory = PlaybackTrackMemory(defaults: defaults)
        let item = MediaItem(id: "episode-a", seriesID: "series", type: .episode)
        let nextItem = MediaItem(id: "episode-b", seriesID: "series", type: .episode)
        let source = MediaSource(mediaStreams: [MediaStreamInfo(codec: "aac", index: 2, language: "eng", title: "Main", type: .audio)])
        memory.remember(item: item, source: source, selection: PlaybackStreamSelection(audioStreamIndex: 2, subtitleStreamIndex: -1), scope: first)
        #expect(memory.resolve(request: PlaybackRequest(item: nextItem), item: nextItem, source: source, baseSelection: .none, scope: first).selection == .none)
        memory.setEnabled(true, scope: first)
        memory.remember(item: item, source: source, selection: PlaybackStreamSelection(audioStreamIndex: 2, subtitleStreamIndex: -1), scope: first)
        let next = MediaSource(mediaStreams: [MediaStreamInfo(codec: "aac", index: 19, language: "en-US", title: "Main", type: .audio)])
        let remembered = memory.resolve(request: PlaybackRequest(item: nextItem), item: nextItem, source: next, baseSelection: .none, scope: first).selection
        #expect(remembered.audioStreamIndex == 19)
        #expect(remembered.subtitleStreamIndex == -1)
        let otherAccount = memory.resolve(request: PlaybackRequest(item: nextItem), item: nextItem, source: next, baseSelection: .none, scope: other)
        #expect(otherAccount.selection == .none)
        #expect(!otherAccount.hasUnavailableSelection)
        let otherSeries = MediaItem(id: "episode-b", seriesID: "other-series", type: .episode)
        #expect(memory.resolve(request: PlaybackRequest(item: otherSeries), item: otherSeries, source: next, baseSelection: .none, scope: first).selection == .none)
        #expect(memory.resolve(request: PlaybackRequest(item: item), item: item, source: source, baseSelection: .none, scope: first).selection == .none)
        memory.setEnabled(false, scope: first)
        let disabled = memory.resolve(request: PlaybackRequest(item: nextItem), item: nextItem, source: next, baseSelection: .none, scope: first)
        #expect(disabled.selection == .none)
        #expect(!disabled.hasUnavailableSelection)
    }

    @Test("explicit track intent wins memory and only unavailable applied choices produce a notice")
    func trackMemoryIntentPrecedence() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = PlaybackTrackMemory(defaults: defaults)
        let scope = AccountScope(serverID: "server", userID: "user")
        let previous = MediaItem(id: "first", seriesID: "series", type: .episode)
        let next = MediaItem(id: "second", seriesID: "series", type: .episode)
        let oldSource = MediaSource(mediaStreams: [
            MediaStreamInfo(index: 2, language: "eng", title: "Commentary", type: .audio),
            MediaStreamInfo(index: 3, language: "eng", title: "SDH", type: .subtitle, isHearingImpaired: true),
        ])
        let main = MediaStreamInfo(index: 9, language: "eng", title: "Main", type: .audio)
        let source = MediaSource(mediaStreams: [
            main,
            MediaStreamInfo(index: 19, language: "eng", title: "Commentary", type: .audio),
            MediaStreamInfo(index: 27, language: "eng", title: "SDH", type: .subtitle, isHearingImpaired: true),
            MediaStreamInfo(index: 28, language: "eng", title: "Signs", type: .subtitle, isForced: true),
        ])
        memory.setEnabled(true, scope: scope)
        memory.remember(item: previous, source: oldSource, selection: .init(audioStreamIndex: 2, subtitleStreamIndex: 3), scope: scope)
        func resolve(_ request: PlaybackRequest, catalog: MediaSource?) -> PlaybackTrackMemory.Resolution {
            memory.resolve(request: request, item: next, source: catalog, baseSelection: catalog.map { request.selection(in: $0) } ?? request.streamSelection, scope: scope)
        }
        let automatic = resolve(PlaybackRequest(item: next), catalog: source)
        #expect(automatic.selection.audioStreamIndex == 19)
        #expect(automatic.selection.subtitleStreamIndex == 27)
        #expect(!automatic.hasUnavailableSelection)

        let explicit = PlaybackRequest(item: next, streamSelection: .init(audioStreamIndex: 9, subtitleStreamIndex: -1), audioTrack: main, subtitleIntent: .off)
        let overridden = resolve(explicit, catalog: MediaSource(mediaStreams: [main]))
        #expect(overridden.selection.audioStreamIndex == 9)
        #expect(overridden.selection.subtitleStreamIndex == -1)
        #expect(!overridden.hasUnavailableSelection)
        let rawExplicit = resolve(PlaybackRequest(item: next, streamSelection: .init(audioStreamIndex: 9, subtitleStreamIndex: 28)), catalog: source)
        #expect(rawExplicit.selection.audioStreamIndex == 9)
        #expect(rawExplicit.selection.subtitleStreamIndex == 28)
        #expect(!rawExplicit.hasUnavailableSelection)

        let invalidRaw = resolve(PlaybackRequest(item: next, streamSelection: .init(audioStreamIndex: 999), subtitleIntent: .off), catalog: source)
        #expect(invalidRaw.selection.audioStreamIndex == nil)
        #expect(invalidRaw.hasUnavailableSelection)
        let missingAudio = resolve(PlaybackRequest(item: next, audioTrack: MediaStreamInfo(language: "fra", title: "Description", type: .audio), subtitleIntent: .off), catalog: source)
        #expect(missingAudio.selection.audioStreamIndex == nil)
        #expect(missingAudio.hasUnavailableSelection)
        let missingSubtitle = resolve(PlaybackRequest(item: next, streamSelection: .init(audioStreamIndex: 9, subtitleStreamIndex: 999)), catalog: source)
        #expect(missingSubtitle.selection.audioStreamIndex == 9)
        #expect(missingSubtitle.selection.subtitleStreamIndex == nil)
        #expect(missingSubtitle.hasUnavailableSelection)
        let missingSemanticSubtitle = resolve(PlaybackRequest(item: next, streamSelection: .init(audioStreamIndex: 9), subtitleTrack: MediaStreamInfo(language: "fra", title: "Captions", type: .subtitle), subtitleIntent: .explicit), catalog: source)
        #expect(missingSemanticSubtitle.selection.subtitleStreamIndex == nil)
        #expect(missingSemanticSubtitle.hasUnavailableSelection)
        let unknown = resolve(PlaybackRequest(item: next), catalog: nil)
        #expect(unknown.selection.audioStreamIndex == nil)
        #expect(unknown.selection.subtitleStreamIndex == nil)
        #expect(unknown.hasUnavailableSelection)

        memory.remember(item: previous, source: oldSource, selection: .init(subtitleStreamIndex: -1), scope: scope)
        let rememberedOff = resolve(PlaybackRequest(item: next), catalog: nil)
        #expect(rememberedOff.selection.audioStreamIndex == nil)
        #expect(rememberedOff.selection.subtitleStreamIndex == -1)
        #expect(!rememberedOff.hasUnavailableSelection)
    }

    @Test("persisted audio and subtitle preferences contain semantic identity without source indexes")
    func semanticPreferencePersistence() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = AccountScope(serverID: "server", userID: "user")
        let memory = PlaybackTrackMemory(defaults: defaults)
        memory.setEnabled(true, scope: scope)
        let source = MediaSource(mediaStreams: [
            MediaStreamInfo(codec: "aac", index: 2, language: "eng", title: "Main", type: .audio, isExternal: false),
            MediaStreamInfo(codec: "srt", index: 7, language: "eng", title: "SDH", type: .subtitle, isForced: false, isHearingImpaired: true),
        ])
        memory.remember(
            item: MediaItem(id: "episode-a", seriesID: "series", type: .episode),
            source: source,
            selection: .init(audioStreamIndex: 2, subtitleStreamIndex: 7),
            scope: scope
        )
        let blob = try #require(defaults.dictionaryRepresentation().first { $0.key.hasPrefix("playbackTrackMemory.") && $0.value is Data }?.value as? Data)
        let stored = try #require(JSONSerialization.jsonObject(with: blob) as? [String: Any])
        let series = try #require(stored["series"] as? [String: Any])
        for kind in ["audio", "subtitle"] {
            let preference = try #require(series[kind] as? [String: Any])
            #expect(preference["index"] == nil)
            #expect(preference["codec"] == nil)
        }
        let next = MediaSource(mediaStreams: [
            MediaStreamInfo(codec: "ac3", index: 19, language: "en-US", title: "Main", type: .audio),
            MediaStreamInfo(codec: "ass", index: 27, language: "en-US", title: "SDH", type: .subtitle, isForced: false, isHearingImpaired: true),
        ])
        let nextItem = MediaItem(id: "episode-b", seriesID: "series", type: .episode)
        let restored = PlaybackTrackMemory(defaults: defaults).resolve(request: PlaybackRequest(item: nextItem), item: nextItem, source: next, baseSelection: .none, scope: scope).selection
        #expect(restored.audioStreamIndex == 19)
        #expect(restored.subtitleStreamIndex == 27)
    }

    @Test("cut switches retain semantic intent and remap audio instead of copying indexes")
    func cutSwitchSemanticIntent() {
        let audio = MediaStreamInfo(codec: "aac", index: 2, language: "eng", title: "Commentary", type: .audio)
        let original = PlaybackRequest(item: MediaItem(id: "movie", type: .movie), streamSelection: .init(audioStreamIndex: 2, subtitleStreamIndex: -1, mediaSourceID: "theatrical"), audioTrack: audio, subtitleIntent: .off, start: .fromBeginning, presentation: .twoD, maxStreamingBitrate: 3_000_000)
        let changed = original.selectingMediaSource("extended", startPositionTicks: 90_000_000)
        #expect(changed.requestedStartTicks == 90_000_000)
        #expect(changed.streamSelection.audioStreamIndex == nil)
        #expect(changed.subtitleIntent == .off)
        #expect(changed.presentation == .twoD)
        #expect(changed.maxStreamingBitrate == 3_000_000)
        let source = MediaSource(id: "extended", mediaStreams: [MediaStreamInfo(codec: "aac", index: 19, language: "en-US", title: "Commentary", type: .audio)])
        let selection = changed.selection(in: source)
        #expect(selection.mediaSourceID == "extended")
        #expect(selection.audioStreamIndex == 19)
        #expect(selection.subtitleStreamIndex == -1)
    }

    @Test("track menu checks distinguish Automatic, Off and remapped explicit selection")
    func trackMenuIntent() {
        let preferred = MediaStreamInfo(index: 2, language: "eng", title: "Commentary", type: .subtitle)
        let source = MediaSource(id: "alternate", mediaStreams: [
            MediaStreamInfo(index: 7, isDefault: true, language: "eng", title: "Main", type: .subtitle),
            MediaStreamInfo(index: 19, language: "eng", title: "Commentary", type: .subtitle),
        ], defaultSubtitleStreamIndex: 7)
        let item = MediaItem(id: "menu-intent", mediaSources: [source], type: .movie)
        var request = PlaybackRequest(item: item)
        #expect(PlaybackTrackMenuSelection.subtitle(for: request, source: source) == .automatic)
        request.subtitleIntent = .off
        #expect(PlaybackTrackMenuSelection.subtitle(for: request, source: source) == .off)
        request.subtitleIntent = .explicit
        request.subtitleTrack = preferred
        #expect(PlaybackTrackMenuSelection.subtitle(for: request, source: source) == .stream(19))
        var unavailable = source
        unavailable.mediaStreams.removeAll { $0.index == 19 }
        #expect(PlaybackTrackMenuSelection.subtitle(for: request, source: unavailable) == nil)
        // The effective/default track at7 must never turn a missing explicit choice
        // into an Automatic, Off or unrelated explicit checkmark.
        #expect(PlaybackTrackMenuSelection.audio(for: PlaybackRequest(item: item), source: source) == .automatic)
    }

    @Test("actual store setters change explicit intent when the effective track is unchanged")
    func unchangedEffectiveTrackUpdatesIntent() async {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        provider.playbackHandler = { throw GusError.notFound }
        provider.audioHandler = { throw GusError.notFound }
        let session = makeSession(provider)
        let source = MediaSource(id: "source", mediaStreams: [MediaStreamInfo(index: 7, language: "eng", title: "Main", type: .audio)])
        let movie = MediaItem(id: "intent-no-op", mediaSources: [source], type: .movie)
        // A native Automatic selection may effectively have no subtitle (-1).
        // Keep that effective state distinct from the explicit Automatic request.
        let automatic = PlaybackRequest(item: movie, streamSelection: .init(audioStreamIndex: nil, subtitleStreamIndex: -1), subtitleIntent: .automatic)
        let subtitles = PlaybackStore(request: automatic, session: session, playbackRefresh: PlaybackRefreshStore())
        #expect(subtitles.subtitleMenuSelection == .automatic)
        #expect(subtitles.selectedSubtitleStreamIndex == nil)
        await subtitles.selectSubtitleStream(index: nil)
        #expect(subtitles.request.subtitleIntent == .off)
        #expect(subtitles.subtitleMenuSelection == .off)
        await subtitles.selectSubtitleStream(index: nil)
        await subtitles.selectAutomaticSubtitles()
        #expect(subtitles.request.subtitleIntent == .automatic)

        let unavailable = MediaStreamInfo(index: 2, language: "fra", title: "Français", type: .audio)
        let missingAudio = PlaybackRequest(item: movie, audioTrack: unavailable)
        let video = PlaybackStore(request: missingAudio, session: session, playbackRefresh: PlaybackRefreshStore())
        #expect(video.audioMenuSelection == nil)
        await video.selectAudioStream(index: nil)
        #expect(video.request.audioTrack == nil)
        #expect(video.audioMenuSelection == .automatic)
        await video.selectAudioStream(index: nil)

        let song = MediaItem(id: "audio-intent-no-op", mediaSources: [source], type: .audio)
        let audio = AudioPlayerStore(session: session, tracks: [song], request: PlaybackRequest(item: song, audioTrack: unavailable))
        #expect(audio.audioMenuSelection == nil)
        await audio.selectAudioStream(index: nil)
        #expect(audio.request?.audioTrack == nil)
        #expect(audio.request?.streamSelection.audioStreamIndex == nil)
        #expect(audio.audioMenuSelection == .automatic)
        await audio.selectAudioStream(index: 7)
        #expect(audio.audioMenuSelection == .stream(7))
        await audio.selectAudioStream(index: nil)
        #expect(audio.audioMenuSelection == .automatic)
        await audio.selectAudioStream(index: nil)
        #expect(provider.playbackRequestedSelections.isEmpty)
        #expect(provider.playbackReports.isEmpty)
    }

    @Test("native chapter metadata starts no fetch until its value is requested")
    func deferredChapterArtwork() async throws {
        let payload = Data([1, 2, 3])
        let loader = ChapterArtworkLoader(isCurrent: { true }) { _, _ in payload }
        defer { loader.invalidate() }
        let metadata = try loader.metadataItem(for: URLRequest(url: #require(URL(string: "https://images.example/chapter.jpg"))))
        #expect(loader.startedRequestCount == 0)
        let value = try await metadata.load(.dataValue)
        #expect(value == payload)
        #expect(loader.startedRequestCount == 1)
    }

    @Test("native chapter metadata cancels pending value loading at player retirement")
    func canceledChapterArtwork() async throws {
        let loader = ChapterArtworkLoader(isCurrent: { true }) { _, _ in
            try await Task.sleep(for: .seconds(60))
            return Data([1])
        }
        let metadata = try loader.metadataItem(for: URLRequest(url: #require(URL(string: "https://images.example/chapter.jpg"))))
        let loading = Task { try await metadata.load(.dataValue) }
        let deadline = ContinuousClock.now + .seconds(5)
        while loader.startedRequestCount == 0, ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(loader.startedRequestCount == 1)
        loader.invalidate()
        do {
            _ = try await loading.value
            Issue.record("Retired chapter value unexpectedly completed")
        } catch { /* AVFoundation may wrap the cancellation in a metadata error. */ }
        #expect(loader.startedRequestCount == 1)
    }

    @Test("native chapter requests respect the per-player compressed-byte ceiling")
    func chapterArtworkByteBudget() async throws {
        let loader = ChapterArtworkLoader(isCurrent: { true }) { _, maximum in Data(repeating: 1, count: maximum) }
        defer { loader.invalidate() }
        for index in 0 ..< 17 {
            let metadata = try loader.metadataItem(for: URLRequest(url: #require(URL(string: "https://images.example/chapter-\(index).jpg"))))
            do {
                let data = try await metadata.load(.dataValue)
                #expect(index < 16)
                #expect(data?.count == 256 * 1024)
            } catch { #expect(index == 16) }
        }
        #expect(loader.startedRequestCount == 16)
    }

    @Test("ambiguous same-language commentary and accessibility tracks are not interchanged")
    func semanticTrackAmbiguity() {
        let preferred = MediaStreamInfo(codec: "aac", index: 2, language: "eng", title: "Main", type: .audio)
        let alternatives = [
            MediaStreamInfo(codec: "aac", index: 9, language: "eng", title: "Commentary", type: .audio),
            MediaStreamInfo(codec: "aac", index: 10, language: "eng", title: "Audio Description", type: .audio),
        ]
        #expect(PlaybackTrackMemory.match(preferred, in: alternatives) == nil)
    }

    @Test("a named track in any language cannot silently fall back to a different same-language role")
    func customTrackRoleIdentity() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = PlaybackTrackMemory(defaults: defaults)
        let scope = AccountScope(serverID: "server", userID: "user")
        let commentary = MediaStreamInfo(displayTitle: "Français - AAC - Stereo", index: 2, language: "fra", title: "Commentaire du réalisateur", type: .audio)
        let main = MediaStreamInfo(displayTitle: "Français - AAC - Stereo", index: 9, language: "fra", title: "Piste principale", type: .audio)
        memory.setEnabled(true, scope: scope)
        memory.remember(
            item: MediaItem(id: "episode-a", seriesID: "series", type: .episode),
            source: MediaSource(mediaStreams: [commentary]),
            selection: .init(audioStreamIndex: 2),
            scope: scope
        )
        let next = MediaItem(id: "episode-b", seriesID: "series", type: .episode)
        let unavailable = memory.resolve(request: PlaybackRequest(item: next), item: next, source: MediaSource(mediaStreams: [main]), baseSelection: .none, scope: scope)
        #expect(unavailable.selection.audioStreamIndex == nil)
        #expect(unavailable.hasUnavailableSelection)

        let generatedBefore = MediaStreamInfo(displayTitle: "English - AAC - Stereo", index: 3, language: "eng", type: .audio)
        let generatedAfter = MediaStreamInfo(displayTitle: "English - AC3 - 5.1", index: 12, language: "eng", type: .audio)
        #expect(PlaybackTrackMemory.match(generatedBefore, in: [generatedAfter]) == 12)
    }

    @Test("a discarded video allocation is released once without ever reporting playback")
    func staleVideoAllocation() async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "live", type: .liveChannel)
        provider.itemHandler = { _ in item }
        var reply: CheckedContinuation<PlaybackSourceResolution, Never>?
        provider.playbackHandler = { await withCheckedContinuation { reply = $0 } }
        let session = makeSession(provider)
        let store = PlaybackStore(request: PlaybackRequest(item: item), session: session, playbackRefresh: PlaybackRefreshStore())
        let task = Task { await store.prepare() }
        let deadline = ContinuousClock.now + .seconds(10)
        while reply == nil, ContinuousClock.now < deadline {
            await Task.yield()
        }
        let continuation = try #require(reply)
        session.invalidate()
        let resource = PlaybackResource(liveStreamID: "tuner-a", playSessionID: "play-a", isTranscoding: true)
        try continuation.resume(returning: PlaybackSourceResolution(
            url: #require(URL(string: "https://example.invalid/live.m3u8")),
            playSessionID: "play-a",
            mediaSourceID: "source-a",
            playMethod: .transcode,
            stereoLayout: .none,
            stereoFallbackReason: nil,
            resource: resource,
            isLive: true
        ))
        await task.value
        await session.playbackReports.flush()
        #expect(provider.releasedPlaybackResources == [resource])
        #expect(provider.playbackReports.isEmpty)
        #expect(store.player == nil)
        #expect(!store.hasStartedPlayback)
    }

    @Test("dismissal during metadata never starts an allocating request", arguments: [false, true])
    func canceledBeforeAllocation(audio: Bool) async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "canceled-before-allocation", type: audio ? .audio : .movie)
        var metadata: CheckedContinuation<MediaItem, Never>?
        provider.itemHandler = { _ in await withCheckedContinuation { metadata = $0 } }
        let session = makeSession(provider)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let progress = OfflinePlaybackProgressStore(directory: directory)
        let base = PlaybackRequest(item: item)
        let pending = PlaybackStartOverride(request: base, ticks: 0, fromBeginning: true, session: session, progress: progress)
        let frozen = pending.applying(to: base, session: session, progress: progress)
        let video = audio ? nil : PlaybackStore(request: frozen, session: session, playbackRefresh: PlaybackRefreshStore(), localProgress: progress)
        let music = audio ? AudioPlayerStore(session: session, tracks: [item], request: frozen, localProgress: progress) : nil
        let preparation = Task {
            if let video {
                await video.prepare()
            }
            if let music {
                await music.start()
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while metadata == nil, ContinuousClock.now < deadline {
            await Task.yield()
        }
        let reply = try #require(metadata)
        video?.teardown()
        music?.teardown()
        reply.resume(returning: item)
        await preparation.value
        #expect(provider.playbackRequestedSelections.isEmpty)
        #expect(provider.playbackReports.isEmpty)
        #expect(video?.player == nil)
        #expect(music?.nativePlayer == nil)
        #expect(pending.applying(to: base, session: session, progress: progress).start == .fromBeginning)
    }

    @Test("prepared paused video has no started event, report or viewing activity")
    func pausedPreparationDoesNotStart() async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "paused-fixture", type: .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resource = PlaybackResource(liveStreamID: "unstarted-live", playSessionID: "paused", isTranscoding: false)
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "paused", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil, resource: resource, isLive: true) }
        let session = makeSession(provider)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let progress = OfflinePlaybackProgressStore(directory: directory)
        let base = PlaybackRequest(item: item, streamSelection: .init(mediaSourceID: "source"))
        let pending = PlaybackStartOverride(request: base, ticks: 0, fromBeginning: true, session: session, progress: progress)
        let store = PlaybackStore(request: pending.applying(to: base, session: session, progress: progress), session: session, playbackRefresh: PlaybackRefreshStore(), localProgress: progress)
        store.setPresentationActive(false)
        await store.prepare()
        #expect(store.state == .ready)
        #expect(!store.hasStartedPlayback)
        #expect(store.player?.rate == 0)
        await session.playbackReports.flush()
        #expect(provider.playbackReports.isEmpty)
        #expect(pending.applying(to: base, session: session, progress: progress).start == .fromBeginning)
        store.teardown()
        for _ in 0 ..< 100 where provider.releasedPlaybackResources.isEmpty {
            await Task.yield()
        }
        #expect(provider.releasedPlaybackResources == [resource])
        #expect(pending.applying(to: base, session: session, progress: progress).start == .fromBeginning)
    }

    @Test("Superseded subtitle lookup cannot change a newer choice or rebuild a replacement item", arguments: [false, true])
    func supersededSelection(replaceItem: Bool) async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let source = MediaSource(id: "source", mediaStreams: [MediaStreamInfo(index: 7, language: "eng", type: .subtitle)])
        let original = MediaItem(id: "first-track-selection", mediaSources: [source], officialRating: "G", type: .movie)
        let successor = MediaItem(id: "replacement-track-selection", officialRating: "G", type: .movie)
        provider.itemHandler = { $0 == original.id ? original : successor }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "selection", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil) }
        let session = makeSession(provider)
        let lookup = PreparationSeekGate()
        let store = PlaybackStore(request: PlaybackRequest(item: original), session: session, playbackRefresh: PlaybackRefreshStore(), loadMediaSelectionGroup: { _, _ in
            await lookup.suspend()
            return nil
        })
        await store.prepare(startsPlaying: false)
        #expect(store.state == .ready)
        let selection = Task { await store.selectSubtitleStream(index: 7) }
        defer {
            selection.cancel()
            lookup.release()
            store.teardown()
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while !lookup.entered, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(lookup.entered)
        if replaceItem {
            await store.playPlaylistItem(successor, startTimeTicks: nil, startsPlaying: false)
        } else {
            await store.selectAutomaticSubtitles()
        }
        lookup.release()
        await selection.value
        #expect(store.item.id == (replaceItem ? successor.id : original.id))
        #expect(store.request.subtitleIntent == .automatic)
        #expect(provider.playbackResolutionCallCount == (replaceItem ? 2 : 1))
        await session.playbackReports.flush()
        #expect(provider.playbackReports.isEmpty)
    }

    #if os(macOS)
        @Test("Mac transport follows the player that starts and survives inactive window closure")
        func macPlaybackOwnership() {
            let session = makeSession(FakeMediaProviderSession(capabilities: .init()))
            let first = MediaItem(id: "first-mac-window", type: .movie)
            let second = MediaItem(id: "second-mac-window", type: .movie)
            let firstStore = PlaybackStore(request: PlaybackRequest(item: first), session: session, playbackRefresh: PlaybackRefreshStore())
            let secondStore = PlaybackStore(request: PlaybackRequest(item: second), session: session, playbackRefresh: PlaybackRefreshStore())
            let firstPlayer = NowPlayingController.makePlayer()
            let secondPlayer = NowPlayingController.makePlayer()
            let firstTransport = NowPlayingController()
            let secondTransport = NowPlayingController()
            defer {
                firstTransport.stop()
                secondTransport.stop()
            }
            firstTransport.bindChapters(video: firstStore, session: session)
            firstTransport.start(player: firstPlayer, item: first, artworkURL: nil)
            firstPlayer.play()
            secondTransport.bindChapters(video: secondStore, session: session)
            secondTransport.start(player: secondPlayer, item: second, artworkURL: nil)
            #expect(NowPlayingController.chapterPlayers(for: session).1 === firstStore)
            secondPlayer.play()
            #expect(NowPlayingController.chapterPlayers(for: session).1 === secondStore)
            firstTransport.stop()
            #expect(NowPlayingController.chapterPlayers(for: session).1 === secondStore)
        }
    #endif

    @Test("native video preparation exposes one stable paused player before ready")
    func stablePlayerDuringPreparation() async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "early-surface", officialRating: "G", type: .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "early", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil) }
        let session = makeSession(provider)
        let seek = PreparationSeekGate()
        let store = PlaybackStore(request: PlaybackRequest(item: item, start: .fromBeginning), session: session, playbackRefresh: PlaybackRefreshStore(), initialSeek: { _, _ in
            await seek.suspend()
        })
        store.setPresentationActive(false)
        let preparation = Task { await store.prepare() }
        defer {
            preparation.cancel()
            seek.release()
            store.teardown()
        }
        let deadline = ContinuousClock.now + .seconds(45)
        while !seek.entered, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard seek.entered else {
            Issue.record("Native preparation did not reach its initial seek")
            return
        }
        let player = try #require(store.player)
        let nativeItem = try #require(player.currentItem)
        #expect(store.state == .loading)
        #expect(player.rate == 0 && !store.hasStartedPlayback)
        #expect(provider.playbackReports.isEmpty)
        seek.release()
        await preparation.value
        #expect(store.state == .ready)
        #expect(store.player === player && player.currentItem === nativeItem)
        #expect(player.rate == 0 && !store.hasStartedPlayback)
        #expect(provider.playbackReports.isEmpty)
    }

    @Test("first actual playing consumes only the next-launch override and keeps the current player", arguments: [false, true])
    func startOverrideAfterActualPlaying(audio: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let progress = OfflinePlaybackProgressStore(directory: directory)
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "start-override", mediaSources: [.init(id: "source")], officialRating: "G", type: audio ? .audio : .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resolution = PlaybackSourceResolution(url: fixture, playSessionID: "override", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil)
        provider.playbackHandler = { resolution }
        provider.audioHandler = { resolution }
        let session = makeSession(provider)
        let base = PlaybackRequest(item: item, streamSelection: .init(mediaSourceID: "source"), subtitleIntent: .off)
        let pending = PlaybackStartOverride(request: base, ticks: 0, fromBeginning: true, session: session, progress: progress)
        let frozen = pending.applying(to: base, session: session, progress: progress)
        let identity = PlaybackPresentationIdentity(request: frozen, sessionGeneration: session.lease.generation)
        let video = audio ? nil : PlaybackStore(request: frozen, session: session, playbackRefresh: PlaybackRefreshStore(), localProgress: progress)
        let music = audio ? AudioPlayerStore(session: session, tracks: [item], request: frozen, localProgress: progress) : nil
        defer { video?.teardown(); music?.teardown() }
        if let video {
            await video.prepare()
        }
        if let music {
            await music.start()
        }
        let player = try #require(video?.player ?? music?.nativePlayer)
        let deadline = ContinuousClock.now + .seconds(45)
        while pending.applying(to: base, session: session, progress: progress).requestedStartTicks != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pending.applying(to: base, session: session, progress: progress).requestedStartTicks == nil)
        #expect(frozen.start == .fromBeginning && frozen.requestedStartTicks == 0)
        #expect(PlaybackPresentationIdentity(request: frozen, sessionGeneration: session.lease.generation) == identity)
        #expect((video?.player ?? music?.nativePlayer) === player)
        #expect(provider.playbackResolutionCallCount + provider.audioResolutionCallCount == 1)
        #expect(pending.applying(to: base, session: session, progress: progress).streamSelection.mediaSourceID == "source")
        #expect(pending.applying(to: base, session: session, progress: progress).subtitleIntent == .off)
    }

    @Test("denied audio activation releases a prepared audio source, skips video resolution, and permits retry", arguments: [false, true])
    func audioSessionRefusal(audio: Bool) async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "session-refusal", type: audio ? .audio : .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resolution = PlaybackSourceResolution(url: fixture, playSessionID: "session-retry", mediaSourceID: "source", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil)
        let activationState = AudioSessionRefusalState()
        let unstartedResource = PlaybackResource(liveStreamID: nil, playSessionID: "session-denied", isTranscoding: true)
        provider.playbackHandler = { resolution }
        provider.audioHandler = {
            if activationState.denied {
                return PlaybackSourceResolution(url: fixture, playSessionID: "session-denied", mediaSourceID: "source", playMethod: .transcode, stereoLayout: .none, stereoFallbackReason: nil, resource: unstartedResource)
            }
            return resolution
        }
        let session = makeSession(provider)
        let activate: @MainActor @Sendable (Bool) async throws -> Void = { video in
            activationState.arguments.append(video)
            let shouldDeny = activationState.denied
            try await PlaybackAudioSession.activate(video: video, configureCategory: { _ in }, activateSession: {
                if shouldDeny {
                    throw NSError(domain: NSOSStatusErrorDomain, code: 560_557_684, userInfo: [NSLocalizedDescriptionKey: "Audio session activation denied"])
                }
            })
        }
        let message = String(localized: "Couldn't start audio playback. Try again.")
        let video = audio ? nil : PlaybackStore(request: PlaybackRequest(item: item), session: session, playbackRefresh: PlaybackRefreshStore(), activateAudioSession: activate)
        let music = audio ? AudioPlayerStore(session: session, tracks: [item], activateAudioSession: activate) : nil
        defer { video?.teardown(); music?.teardown() }
        video?.setPresentationActive(false)
        await video?.prepare()
        await music?.start()
        if let video {
            #expect(video.state == .failed(message))
            #expect(!video.hasStartedPlayback)
            #expect(video.player == nil)
        }
        if let music {
            #expect(music.state == .failed(message))
            #expect(!music.isPlaying)
            #expect(!music.hasPreparedContent)
            #expect(music.nativePlayer == nil)
        }
        await session.playbackReports.flush()
        #expect(activationState.arguments == [!audio])
        #expect(provider.playbackResolutionCallCount == 0)
        #expect(provider.audioResolutionCallCount == (audio ? 1 : 0))
        #expect(provider.playbackReports.isEmpty)
        if audio {
            for _ in 0 ..< 100 where provider.releasedPlaybackResources.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        #expect(provider.releasedPlaybackResources == (audio ? [unstartedResource] : []))

        activationState.denied = false
        await video?.prepare()
        await music?.start()
        #expect(activationState.arguments == [!audio, !audio])
        #expect(provider.playbackResolutionCallCount == (audio ? 0 : 1))
        #expect(provider.audioResolutionCallCount == (audio ? 2 : 0))
        #expect(provider.releasedPlaybackResources == (audio ? [unstartedResource] : []))
        if let video {
            #expect(video.state == .ready); #expect(video.player != nil)
        }
        if let music {
            #expect(music.state == .loaded); #expect(music.nativePlayer != nil)
        }
    }

    @Test("live Stop owns release even when its response is lost", arguments: [false, true])
    func liveStopDoesNotDoubleClose(responseLost: Bool) async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "shared-live-fixture", type: .liveChannel)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resource = PlaybackResource(liveStreamID: "shared-tuner", playSessionID: "live-play", isTranscoding: true)
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "live-play", mediaSourceID: "source", playMethod: .transcode, stereoLayout: .none, stereoFallbackReason: nil, resource: resource, isLive: true) }
        var serverConsumerReleases = 0
        provider.playbackReportHandler = { kind, _, _, _ in
            if kind == "stop" {
                serverConsumerReleases += 1
                if responseLost {
                    throw URLError(.networkConnectionLost)
                }
            }
        }
        let session = makeSession(provider)
        let store = PlaybackStore(request: PlaybackRequest(item: item), session: session, playbackRefresh: PlaybackRefreshStore())
        await store.prepare()
        let deadline = ContinuousClock.now + .seconds(45)
        while !store.hasStartedPlayback, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.hasStartedPlayback)
        store.teardown()
        store.teardown()
        await session.playbackReports.flush()
        #expect(serverConsumerReleases == 1)
        #expect(provider.releasedPlaybackResources.isEmpty)
        #expect(session.playbackReports.failedCount == (responseLost ? 1 : 0))
    }

    @Test("failure after real playback sends one failed stop and releases its resource")
    func terminalFailure() async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "failure-fixture", type: .movie)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resource = PlaybackResource(liveStreamID: nil, playSessionID: "failure", isTranscoding: true)
        provider.playbackHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "failure", mediaSourceID: "source", playMethod: .transcode, stereoLayout: .none, stereoFallbackReason: nil, resource: resource) }
        let session = makeSession(provider)
        let store = PlaybackStore(request: PlaybackRequest(item: item), session: session, playbackRefresh: PlaybackRefreshStore())
        defer { store.teardown() }
        await store.prepare()
        let deadline = ContinuousClock.now + .seconds(45)
        while !store.hasStartedPlayback, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.hasStartedPlayback)
        let nativeItem = try #require(store.player?.currentItem)
        let error = NSError(domain: AVFoundationErrorDomain, code: -11800)
        for _ in 0 ..< 2 {
            NotificationCenter.default.post(
                name: AVPlayerItem.failedToPlayToEndTimeNotification,
                object: nativeItem,
                userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: error]
            )
        }
        await session.playbackReports.flush()
        #expect(provider.playbackReports.filter { $0.kind == "start" }.count == 1)
        let stops = provider.playbackReports.filter { $0.kind == "stop" }
        #expect(stops.count == 1)
        #expect(stops.first?.context.isFailed == true)
        #expect(provider.releasedPlaybackResources == [resource])
        #expect(store.player == nil)
        if case .failed = store.state {} else {
            Issue.record("Missing terminal failure")
        }
    }

    @Test("audio failed-end finalizes once and never repeats an ambiguous live release", arguments: [false, true])
    func audioTerminalFailure(live: Bool) async throws {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let item = MediaItem(id: "audio-failure", type: .audio)
        provider.itemHandler = { _ in item }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        let resource = PlaybackResource(liveStreamID: live ? "shared-live-audio" : nil, playSessionID: "audio-play", isTranscoding: true)
        provider.audioHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "audio-play", mediaSourceID: "source", playMethod: .transcode, stereoLayout: .none, stereoFallbackReason: nil, resource: resource, isLive: live) }
        provider.playbackReportHandler = { kind, _, _, _ in
            if live, kind == "stop" {
                throw URLError(.networkConnectionLost)
            }
        }
        let session = makeSession(provider)
        let store = AudioPlayerStore(session: session, tracks: [item])
        defer { store.teardown() }
        await store.start()
        let deadline = ContinuousClock.now + .seconds(45)
        while !store.isPlaying, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.isPlaying)
        let nativeItem = try #require(store.nativePlayer?.currentItem)
        for _ in 0 ..< 2 {
            NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nativeItem, userInfo: [AVPlayerItemFailedToPlayToEndTimeErrorKey: NSError(domain: AVFoundationErrorDomain, code: -11800)])
        }
        await session.playbackReports.flush()
        let stops = provider.playbackReports.filter { $0.kind == "stop" }
        #expect(stops.count == 1)
        #expect(stops.first?.context.isFailed == true)
        #expect(store.nativePlayer == nil)
        #expect(provider.releasedPlaybackResources == (live ? [] : [resource]))
        if case .failed = store.state {} else {
            Issue.record("Missing audio terminal failure")
        }
    }

    @Test("shared request round trip preserves explicit source, semantic tracks and authoritative start over")
    func playbackRequestContract() throws {
        let audio = MediaStreamInfo(codec: "aac", index: 2, language: "eng", title: "Main", type: .audio)
        let request = PlaybackRequest(
            item: MediaItem(id: "episode", type: .episode),
            streamSelection: PlaybackStreamSelection(audioStreamIndex: 2, subtitleStreamIndex: -1, mediaSourceID: "cut-b"),
            audioTrack: audio,
            subtitleIntent: .off,
            start: .fromBeginning,
            startPositionTicks: 900_000_000
        )
        let restored = try JSONDecoder().decode(PlaybackRequest.self, from: JSONEncoder().encode(request))
        #expect(restored == request)
        #expect(restored.requestedStartTicks == 0)
        let source = MediaSource(id: "cut-b", mediaStreams: [MediaStreamInfo(codec: "aac", index: 19, language: "en-US", title: "Main", type: .audio)])
        #expect(restored.selection(in: source).audioStreamIndex == 19)
        #expect(restored.selection(in: source).subtitleStreamIndex == -1)
        var automatic = restored
        automatic.subtitleIntent = .automatic
        #expect(automatic.selection(in: source).subtitleStreamIndex == nil)
    }

    #if os(iOS)
        @Test("system audio queue edits keep the prepared player and admit complete, ordered albums")
        func systemAudioQueueInsertion() async throws {
            let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
            let current = MediaItem(id: "playing", officialRating: "G", type: .audio)
            let album = MediaItem(id: "album", officialRating: "G", type: .musicAlbum)
            let track = MediaItem(albumID: "album", id: "album-track", officialRating: "G", type: .audio)
            let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
            provider.itemHandler = { _ in current }
            provider.audioHandler = { PlaybackSourceResolution(url: fixture, playSessionID: "audio", mediaSourceID: nil, playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil) }
            var incomplete = true
            var offsets = [Int]()
            provider.itemsHandler = { query in
                offsets.append(query.startIndex)
                if query.startIndex == 0 {
                    return MediaItemPage(items: [track], totalRecordCount: 2)
                }
                let last = MediaItem(albumID: "album", id: "album-last", officialRating: "G", type: .audio)
                return MediaItemPage(items: incomplete ? [] : [last], totalRecordCount: 2)
            }
            let session = makeSession(provider)
            let store = AudioPlayerStore(session: session, tracks: [current], activateAudioSession: { _ in })
            defer { store.teardown() }
            await store.start()
            let player = try #require(store.nativePlayer)
            let playerItem = try #require(player.currentItem)
            if store.isPlaybackRequested {
                store.playPause()
            }
            await #expect(throws: GusError.self) { try await store.enqueueSystemAudio(album, playNext: true, in: session) }
            #expect(store.queue.tracks.count == 1)
            incomplete = false
            try await store.enqueueSystemAudio(album, playNext: true, in: session)
            try await store.enqueueSystemAudio(current, playNext: false, in: session)
            #expect(store.nativePlayer === player && player.currentItem === playerItem && !store.isPlaybackRequested)
            #expect(store.queue.order.map { store.queue.tracks[$0].id } == ["playing", "album-track", "album-last", "playing"])
            #expect(offsets == [0, 1, 0, 1])
            #expect(provider.audioResolutionCallCount == 1)
            let other = makeSession(provider)
            await #expect(throws: GusError.self) { try await store.enqueueSystemAudio(current, playNext: true, in: other) }
            store.teardown()
            await #expect(throws: GusError.self) { try await store.enqueueSystemAudio(current, playNext: true, in: session) }
            #expect(store.queue.tracks.count == 4)
        }
    #endif

    @Test("ordered audio pages advance raw offsets while deduplicating library identities")
    func pagedAudioQueue() async {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        var offsets: [Int] = []
        provider.itemsHandler = { query in
            offsets.append(query.startIndex)
            if query.startIndex == 1 {
                return MediaItemPage(items: [MediaItem(id: "a", type: .audio), MediaItem(id: "b", type: .audio)], totalRecordCount: 4)
            }
            return MediaItemPage(items: [MediaItem(id: "c", type: .audio)], totalRecordCount: 4)
        }
        let continuation = AudioQueueContinuation(query: MediaItemQuery(parentID: "album", startIndex: 0, limit: 2), nextStartIndex: 1, totalRecordCount: 4)
        let store = AudioPlayerStore(session: makeSession(provider), tracks: [MediaItem(id: "a", type: .audio)], continuation: continuation)
        await store.loadMoreQueue()
        #expect(store.queueContinuation?.nextStartIndex == 3)
        #expect(store.queue.tracks.compactMap(\.id) == ["a", "b"])
        await store.loadMoreQueue()
        #expect(offsets == [1, 3])
        #expect(store.queueContinuation == nil)
        #expect(store.queue.tracks.compactMap(\.id) == ["a", "b", "c"])
        #expect(store.queue.currentTrack?.id == "a")
    }

    @Test("incomplete audio pages retain the continuation and retry the same raw offset")
    func incompleteAudioQueueRetries() async {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        var offsets: [Int] = []
        provider.itemsHandler = { query in
            offsets.append(query.startIndex)
            if offsets.count == 1 {
                // A later response may omit its total. The continuation still
                // knows this empty page cannot mean the end of the album.
                return MediaItemPage(items: [], totalRecordCount: nil)
            }
            if query.startIndex == 1 {
                return MediaItemPage(items: [MediaItem(id: "b", type: .audio)], totalRecordCount: nil)
            }
            return MediaItemPage(items: [MediaItem(id: "c", type: .audio), MediaItem(id: "d", type: .audio)], totalRecordCount: nil)
        }
        let continuation = AudioQueueContinuation(query: MediaItemQuery(parentID: "album", startIndex: 0, limit: 2), nextStartIndex: 1, totalRecordCount: 4)
        let store = AudioPlayerStore(session: makeSession(provider), tracks: [MediaItem(id: "a", type: .audio)], continuation: continuation)
        await store.loadMoreQueue()
        #expect(store.queueErrorMessage != nil)
        #expect(store.queueContinuation?.nextStartIndex == continuation.nextStartIndex)
        #expect(store.queueContinuation?.totalRecordCount == continuation.totalRecordCount)
        #expect(store.queue.tracks.compactMap(\.id) == ["a"])
        #expect(!store.isLoadingQueue)
        await store.loadMoreQueue()
        #expect(store.queueErrorMessage == nil)
        #expect(store.queueContinuation?.nextStartIndex == 2)
        #expect(store.queueContinuation?.totalRecordCount == 4)
        #expect(store.queue.tracks.compactMap(\.id) == ["a", "b"])
        await store.loadMoreQueue()
        #expect(offsets == [1, 1, 2])
        #expect(store.queueContinuation == nil)
        #expect(store.queue.tracks.compactMap(\.id) == ["a", "b", "c", "d"])
        #expect(provider.audioResolutionCallCount == 0)
        #expect(provider.playbackReportCallCount == 0)
    }

    @Test("online alternate source duration and checkpoint never inherit the primary cut", arguments: [false, true])
    func onlineAlternateDuration(knownDuration: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gus-online-duration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        let alternate = MediaSource(id: "alternate", runTimeTicks: knownDuration ? 40_000_000 : nil)
        let sources = [MediaSource(id: "primary", runTimeTicks: 10_000_000), alternate]
        let movie = MediaItem(id: "video-duration", mediaSources: sources, runTimeTicks: 10_000_000, type: .movie)
        let song = MediaItem(id: "audio-duration", mediaSources: sources, runTimeTicks: 10_000_000, type: .audio)
        provider.itemHandler = { id in id == movie.id ? movie : song }
        let fixture = try RepositoryTestFixtures.url(for: "Tests/Fixtures/OfflinePlaylist.mov")
        // The response omits duration even when canonical B metadata knows it.
        let resolution = PlaybackSourceResolution(url: fixture, playSessionID: "alternate", mediaSourceID: "alternate", playMethod: .directPlay, stereoLayout: .none, stereoFallbackReason: nil, mediaSource: MediaSource(id: "alternate"))
        provider.playbackHandler = { resolution }
        provider.audioHandler = { resolution }
        let session = makeSession(provider)
        let scope = AccountScope(serverID: session.server.id, userID: session.user.id)
        let progress = OfflinePlaybackProgressStore(directory: directory)
        progress.checkpoint(itemID: "video-duration", positionTicks: 20_000_000, scope: scope, mediaSourceID: "alternate")
        progress.checkpoint(itemID: "audio-duration", positionTicks: 20_000_000, scope: scope, mediaSourceID: "alternate")
        let selection = PlaybackStreamSelection(audioStreamIndex: nil, subtitleStreamIndex: nil, mediaSourceID: "alternate")
        var videoSeek: Int?
        let video = PlaybackStore(request: PlaybackRequest(item: movie, streamSelection: selection), session: session, playbackRefresh: PlaybackRefreshStore(), localProgress: progress, initialSeek: { _, ticks in videoSeek = ticks })
        defer { video.teardown() }
        video.setPresentationActive(false)
        await video.prepare()
        #expect(video.state == .ready)
        #expect(videoSeek == 20_000_000)
        #expect(video.item.runTimeTicks == (knownDuration ? 40_000_000 : nil))
        let audio = AudioPlayerStore(session: session, tracks: [song], request: PlaybackRequest(item: song, streamSelection: selection), localProgress: progress)
        defer { audio.teardown() }
        await audio.start()
        #expect(audio.state == .loaded)
        #expect(audio.currentTime >= 2)
        #expect(audio.currentTrack?.runTimeTicks == (knownDuration ? 40_000_000 : nil))
        #expect(audio.duration == (knownDuration ? 4 : 0))
    }

    @Test("shuffle collects the full eligible queue before producing its permutation")
    func completeShuffle() async {
        let provider = FakeMediaProviderSession(capabilities: ProviderCapabilities())
        provider.itemsHandler = { _ in MediaItemPage(items: [MediaItem(id: "b", type: .audio), MediaItem(id: "c", type: .audio)], totalRecordCount: 3) }
        let continuation = AudioQueueContinuation(query: MediaItemQuery(parentID: "album", startIndex: 0, limit: 2), nextStartIndex: 1, totalRecordCount: 3)
        let store = AudioPlayerStore(session: makeSession(provider), tracks: [MediaItem(id: "a", type: .audio)], continuation: continuation)
        #expect(await store.collectForShuffle())
        #expect(store.queueContinuation == nil)
        #expect(store.queue.isShuffled)
        #expect(Set(store.queue.tracks.compactMap(\.id)) == ["a", "b", "c"])
        #expect(!store.isCollectingShuffle)
        #expect(provider.playbackReportCallCount == 0)
    }

    @MainActor
    private final class AudioSessionRefusalState {
        var arguments: [Bool] = []
        var denied = true
    }

    @MainActor private final class PreparationSeekGate {
        private(set) var entered = false
        private var continuation: CheckedContinuation<Void, Never>?

        func suspend() async {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard !Task.isCancelled else { continuation.resume(); return }
                    self.continuation = continuation
                    entered = true
                }
            } onCancel: { Task { @MainActor in self.release() } }
        }

        func release() {
            let continuation = continuation
            self.continuation = nil
            continuation?.resume()
        }
    }

    private func makeSession(_ provider: FakeMediaProviderSession) -> SessionStore {
        let url = URL(string: "https://example.invalid")!
        return SessionStore(
            client: JellyfinClientFactory.makeClient(url: url),
            user: StoredUser(id: "lifecycle-user", name: "User", serverID: "lifecycle-server"),
            server: ServerConnection(id: "lifecycle-server", name: "Server", url: url),
            mediaProvider: provider
        )
    }
}

#if os(iOS) || os(tvOS) || os(visionOS)
    /// Notification-owned wait avoids racing unit-host startup or polling/sleeping
    /// before activation. Expiry/cancellation removes the observer and reports failure.
    @MainActor
    private final class ActivePlaybackTestHostPrerequisite {
        private var observer: NSObjectProtocol?
        private var deadlineTask: Task<Void, Never>?
        private var continuation: CheckedContinuation<Bool, Never>?

        func wait(timeout: Duration) async -> Bool {
            if Task.isCancelled {
                return false
            }
            if UIApplication.shared.applicationState == .active {
                return true
            }
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    self.continuation = continuation
                    observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                        Task { @MainActor in
                            if UIApplication.shared.applicationState == .active {
                                self?.complete()
                            }
                        }
                    }
                    deadlineTask = Task<Void, Never> { [weak self] in
                        do { try await Task.sleep(for: timeout) } catch { return }
                        self?.complete()
                    }
                    // Subscribe before rechecking so activation between the initial
                    // observation and registration cannot be lost.
                    if Task.isCancelled || UIApplication.shared.applicationState == .active {
                        complete()
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.complete(cancelled: true) }
            }
        }

        private func complete(cancelled: Bool = false) {
            guard let continuation else { return }
            let active = !cancelled && !Task.isCancelled && UIApplication.shared.applicationState == .active
            self.continuation = nil
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
            deadlineTask?.cancel()
            deadlineTask = nil
            continuation.resume(returning: active)
        }
    }
#endif
