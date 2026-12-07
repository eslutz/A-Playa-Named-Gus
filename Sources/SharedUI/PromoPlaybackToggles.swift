import SwiftUI

struct PromoPlaybackToggles: View {
    @AppStorage private var moviePromos: Bool
    @AppStorage private var episodePromos: Bool

    init(scope: AccountScope) {
        _moviePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.movieStart, scope: scope))
        _episodePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.episodeStart, scope: scope))
    }

    var body: some View {
        Toggle("Promos Before Movies", isOn: $moviePromos)
            .accessibilityIdentifier("Settings.moviePromos")
        Toggle("Promos Before and Between Episodes", isOn: $episodePromos)
            .accessibilityIdentifier("Settings.episodePromos")
    }
}
