import Foundation
@testable import Gus
import Testing

@Suite("Top Shelf snapshot")
struct TopShelfSnapshotTests {
    @Test("snapshot round-trips through its container file")
    func roundTrip() {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gus-topshelf-tests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let snapshot = TopShelfSnapshot(items: [
            TopShelfSnapshot.Item(
                id: "item-1",
                title: "Night of the Living Dead",
                imageURL: URL(string: "http://example.com/Items/item-1/Images/Backdrop?maxWidth=1280"),
                playbackProgress: 0.42
            ),
            TopShelfSnapshot.Item(id: "item-2", title: "Sintel", imageURL: nil, playbackProgress: nil),
        ])

        snapshot.save(to: fileURL)
        let loaded = TopShelfSnapshot.load(from: fileURL)

        #expect(loaded == snapshot)
    }

    @Test("missing snapshot loads as nil (static fallback)")
    func missingSnapshot() {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gus-topshelf-missing-\(UUID().uuidString).json")
        #expect(TopShelfSnapshot.load(from: fileURL) == nil)
        #expect(TopShelfSnapshot.load(from: nil) == nil)
    }
    @Test("shelf actions resolve only for the current publication and its items")
    func actionSelection() throws {
        let snapshot = TopShelfSnapshot(
            items: [TopShelfSnapshot.Item(id: "item-1", title: "Sintel", imageURL: nil, playbackProgress: 0.3)],
            serverID: "server-a",
            userID: "user-a"
        )
        let play = try #require(snapshot.actionURL(for: "item-1", play: true))
        let more = try #require(snapshot.actionURL(for: "item-1", play: false))

        let playSelection = try #require(snapshot.selection(for: play))
        #expect(playSelection.id == "item-1")
        #expect(playSelection.play)
        #expect(playSelection.serverID == "server-a")
        #expect(playSelection.userID == "user-a")
        #expect(try #require(snapshot.selection(for: more)).play == false)

        // A republished or withdrawn shelf no longer honours the old action.
        var republished = snapshot
        republished.publicationID = UUID()
        #expect(republished.selection(for: play) == nil)
        republished = snapshot
        republished.items = []
        #expect(republished.selection(for: play) == nil)
        // Snapshots without an account publish no actions.
        #expect(TopShelfSnapshot(items: snapshot.items).actionURL(for: "item-1", play: true) == nil)
    }

    @Test("tvOS opens shelf actions through the account that published them")
    func navigationDispatchesShelfActions() throws {
        let navigation = try String(contentsOf: RepositoryTestFixtures.url(for: "Sources/Platform/AppNavigationModel.swift"), encoding: .utf8)
        let app = try String(contentsOf: RepositoryTestFixtures.url(for: "Sources/App/GusApp.swift"), encoding: .utf8)
        #expect(navigation.contains("TopShelfSnapshot.load()?.selection(for: url)"))
        #expect(navigation.contains("open(link, account: account)"))
        // Launch keeps the snapshot so a cold launch can validate the action.
        #expect(!app.contains("TopShelfSnapshot.clear()"))
    }
}
