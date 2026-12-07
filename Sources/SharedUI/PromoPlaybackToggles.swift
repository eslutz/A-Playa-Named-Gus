import SwiftUI

struct PromoPlaybackToggles: View {
    let session: SessionStore
    @AppStorage private var moviePromos: Bool
    @AppStorage private var episodePromos: Bool
    @State private var isAvailable: Bool?
    @State private var checkID = 0

    init(session: SessionStore) {
        self.session = session
        let scope = session.references.scope
        _moviePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.movieStart, scope: scope))
        _episodePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.episodeStart, scope: scope))
    }

    var body: some View {
        Toggle("Promos Before Movies", isOn: $moviePromos)
            .accessibilityIdentifier("Settings.moviePromos")
            .disabled(isAvailable != true)
            .task(id: checkID) { await checkAvailability() }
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
                checkID += 1
            }
        }
    }

    private func checkAvailability() async {
        isAvailable = nil
        let provider = session.mediaProvider as? any PromoProviding
        let available = await provider?.isPromoSelectionAvailable() ?? false
        guard !Task.isCancelled, session.isActive else { return }
        isAvailable = available
    }
}
