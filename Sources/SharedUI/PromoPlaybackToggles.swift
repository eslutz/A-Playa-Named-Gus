import SwiftUI

struct PromoPlaybackToggles: View {
    let session: SessionStore
    let availability: PromoPlaybackAvailability
    @AppStorage private var moviePromos: Bool
    @AppStorage private var episodePromos: Bool

    init(session: SessionStore, availability: PromoPlaybackAvailability) {
        self.session = session
        self.availability = availability
        let scope = session.references.scope
        _moviePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.movieStart, scope: scope))
        _episodePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.episodeStart, scope: scope))
    }

    var body: some View {
        let isAvailable = availability.result(for: session)
        Toggle("Promos Before Movies", isOn: $moviePromos)
            .accessibilityIdentifier("Settings.moviePromos")
            .disabled(isAvailable != true)
        Toggle("Promos Before and Between Episodes", isOn: $episodePromos)
            .accessibilityIdentifier("Settings.episodePromos")
            .disabled(isAvailable != true)

        if isAvailable == nil {
            ProgressView("Checking for Projectionist Promos…")
        } else if isAvailable == false {
            Text("Projectionist Promos is required for promotional playback. Make sure the plugin is installed and reachable on your Jellyfin server.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("Settings.promoPluginRequired")
            Button("Check Again") {
                availability.retry()
            }
        }
    }
}

@MainActor @Observable
final class PromoPlaybackAvailability {
    struct CheckID: Equatable {
        let session: SessionLease
        let retry: UUID
    }

    private var retryID = UUID()
    private var activeCheck: UUID?
    private var result: (session: SessionLease, available: Bool)?

    func checkID(for session: SessionStore) -> CheckID {
        CheckID(session: session.lease, retry: retryID)
    }

    func result(for session: SessionStore) -> Bool? {
        guard session.isActive, result?.session == session.lease else { return nil }
        return result?.available
    }

    func reset() {
        activeCheck = nil
        result = nil
    }

    func retry() {
        reset()
        retryID = UUID()
    }

    func check(in session: SessionStore) async {
        guard !Task.isCancelled, session.isActive else { return }
        let check = UUID()
        activeCheck = check
        result = nil
        let provider = session.mediaProvider as? any PromoProviding
        let available = await provider?.isPromoSelectionAvailable() ?? false
        guard !Task.isCancelled, session.isActive, activeCheck == check else { return }
        result = (session.lease, available)
    }
}
