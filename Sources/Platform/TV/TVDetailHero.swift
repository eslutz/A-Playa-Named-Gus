import SwiftUI

extension View {
    @ViewBuilder func gusTVDetailHero<Controls: View>(item: MediaItem, backdropURL: URL?, @ViewBuilder controls: @escaping () -> Controls) -> some View {
        #if os(tvOS)
            TVDetailHero(item: item, backdropURL: backdropURL, controls: controls)
        #else
            self
        #endif
    }

    /// Home's header and backdrop follow the focused card, as in the TV app.
    /// `fallback` is shown until a card with media takes focus.
    @ViewBuilder func gusTVHomeFeature(fallback: MediaItem?) -> some View {
        #if os(tvOS)
            modifier(TVHomeFeature(fallback: fallback))
        #else
            self
        #endif
    }
}

#if os(tvOS)
    /// Independent TV composition; AVKit playback and shared detail actions remain native.
    /// Title, metadata and synopsis sit over full-bleed art; the primary action and the
    /// round secondary actions share one row beneath them.
    private struct TVDetailHero<Controls: View>: View {
        @Environment(SessionStore.self) private var session
        let item: MediaItem
        let backdropURL: URL?
        @ViewBuilder let controls: () -> Controls

        var body: some View {
            VStack(alignment: .leading, spacing: 28) {
                Spacer(minLength: 220)
                VStack(alignment: .leading, spacing: 12) {
                    if item.type == .episode, let seriesName = item.seriesName?.trimmedNilIfEmpty {
                        Text(seriesName)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(item.displayTitle)
                            .font(.largeTitle.bold())
                            .lineLimit(2)
                            .frame(maxWidth: 1200, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        TVTitleTreatment(item: item)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    HeroMetadataRow(item: item, foreground: .secondary)
                    TVFormatBadges(item: item)
                }
                if let overview = item.overview?.trimmedNilIfEmpty {
                    DetailSynopsis(title: item.displayTitle, overview: overview, identifier: "Detail.heroOverview", focusItem: item)
                        .frame(maxWidth: 1100, alignment: .leading)
                        .focusSection()
                }
                controls()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusSection()
            }
            .padding(.horizontal, TVLayoutMetrics.sideMargin)
            .padding(.top, 64)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, minHeight: 940, alignment: .bottomLeading)
            .background {
                GeometryReader { geometry in
                    AsyncPoster(url: backdropURL, placeholderSymbol: item.artworkPlaceholderSymbol, fallbackURLs: session.mediaProvider.artworkURLs(for: item, request: .init(role: item.type == .episode ? .episodeStill : .backdrop, maxWidth: 1920)))
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .overlay { TVArtworkScrim() }
                        .accessibilityHidden(true)
                }
                .accessibilityHidden(true)
            }
        }
    }

    /// Darkens the leading and bottom edges so text stays legible over any artwork,
    /// then fades into the page canvas.
    private struct TVArtworkScrim: View {
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let canvas = colorScheme == .dark ? Color.black : Color.white
            ZStack {
                LinearGradient(stops: [.init(color: canvas.opacity(0.85), location: 0), .init(color: canvas.opacity(0.45), location: 0.4), .init(color: .clear, location: 0.72)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: canvas.opacity(0.7), location: 0.78), .init(color: canvas, location: 1)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    /// The server's logo artwork when the item has one, otherwise the title text.
    /// The text holds the space while the logo loads and remains if it fails.
    struct TVTitleTreatment: View {
        @Environment(SessionStore.self) private var session
        let item: MediaItem
        var maxHeight: CGFloat = 170
        var font: Font = .largeTitle.bold()
        @State private var logoFailed = false

        var body: some View {
            if !logoFailed, let url = session.mediaProvider.artworkURLs(for: item, request: .init(role: .logo, maxWidth: 1000)).first {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 820, maxHeight: maxHeight, alignment: .bottomLeading)
                            .shadow(color: .black.opacity(0.45), radius: 16)
                            .accessibilityLabel(Text(item.displayTitle))
                            .accessibilityAddTraits(.isHeader)
                    case .failure:
                        title.onAppear { logoFailed = true }
                    default:
                        title.opacity(0)
                    }
                }
            } else {
                title
            }
        }

        private var title: some View {
            Text(item.displayTitle)
                .font(font)
                .lineLimit(2)
                .frame(maxWidth: 1200, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Format badges read from the item's first media source.
    struct TVFormatBadges: View {
        let item: MediaItem

        var body: some View {
            let badges = MediaFormatBadge.badges(for: item)
            if !badges.isEmpty {
                HStack(spacing: 10) {
                    ForEach(badges, id: \.self) { badge in
                        badge.label
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary))
                    }
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Shared state for Home's focus-driven header.
    @MainActor @Observable final class TVHomeFeatureModel {
        var item: MediaItem?
    }

    private struct TVHomeFeature: ViewModifier {
        @Environment(SessionStore.self) private var session
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FocusedValue(\.gusTVMedia) private var focusedMedia
        @State private var model = TVHomeFeatureModel()
        let fallback: MediaItem?

        private var shown: MediaItem? {
            model.item ?? fallback
        }

        func body(content: Content) -> some View {
            content
                .environment(model)
                .background(alignment: .top) {
                    if let item = shown {
                        TVHomeBackdrop(url: session.mediaProvider.backdropImageURL(for: item, maxWidth: 1920))
                            .id(ItemRef(item: item).id)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: shown.map { ItemRef(item: $0).id })
                // Wait for focus to settle so fast swipes don't flash each backdrop.
                .task(id: focusedMedia.map { ItemRef(item: $0).id }) {
                    guard let focusedMedia else { return }
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    model.item = focusedMedia
                }
        }
    }

    private struct TVHomeBackdrop: View {
        let url: URL?

        var body: some View {
            GeometryReader { geometry in
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.width * 9 / 16)
                .clipped()
                .overlay { TVArtworkScrim() }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }

    /// The title, metadata and synopsis of Home's focused card. It repeats what the
    /// focused card already announces, so it stays out of the accessibility tree.
    struct TVHomeFeatureHeader: View {
        @Environment(TVHomeFeatureModel.self) private var model: TVHomeFeatureModel?
        let fallback: MediaItem?

        var body: some View {
            let item = model?.item ?? fallback
            VStack(alignment: .leading, spacing: 14) {
                Spacer(minLength: 0)
                if let item {
                    if item.type == .episode {
                        Text(item.seriesName ?? item.displayTitle).font(.largeTitle.bold()).lineLimit(1)
                        Text([item.episodeLocator, item.name].compactMap { $0 }.joined(separator: " · "))
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        TVTitleTreatment(item: item, maxHeight: 130)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        HeroMetadataRow(item: item, foreground: .secondary)
                        TVFormatBadges(item: item)
                    }
                    if let overview = item.overview?.trimmedNilIfEmpty {
                        Text(overview)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .frame(maxWidth: 1000, alignment: .leading)
                    }
                }
            }
            .id(item.map { ItemRef(item: $0).id })
            .frame(maxWidth: .infinity, minHeight: 380, maxHeight: 380, alignment: .bottomLeading)
            .accessibilityHidden(true)
        }
    }
#endif

/// Video and audio format labels, as the TV app shows them beside the metadata.
enum MediaFormatBadge: Hashable {
    case uhd
    case hd
    case dolbyVision
    case hdr
    case dolbyAtmos
    case surround71
    case surround51
    case subtitles

    @ViewBuilder var label: some View {
        switch self {
        case .uhd: Text(verbatim: "4K")
        case .hd: Text(verbatim: "HD")
        case .dolbyVision: Text("Dolby Vision")
        case .hdr: Text("HDR")
        case .dolbyAtmos: Text("Dolby Atmos")
        case .surround71: Text(verbatim: "7.1")
        case .surround51: Text(verbatim: "5.1")
        case .subtitles: Text(verbatim: "CC").accessibilityLabel(Text("Subtitles"))
        }
    }

    static func badges(for item: MediaItem) -> [MediaFormatBadge] {
        guard let streams = item.mediaSources.first?.mediaStreams, !streams.isEmpty else { return [] }
        var badges: [MediaFormatBadge] = []
        if let video = streams.first(where: { $0.type == .video }) {
            if (video.width ?? 0) >= 3800 || (video.height ?? 0) >= 2100 {
                badges.append(.uhd)
            } else if (video.width ?? 0) >= 1280 || (video.height ?? 0) >= 720 {
                badges.append(.hd)
            }
            let description = [video.videoRange, video.profile, video.displayTitle, video.codecTag].compactMap { $0?.lowercased() }.joined(separator: " ")
            if description.contains("dolby vision") || description.contains("dovi") || description.contains("dvhe") || description.contains("dvh1") {
                badges.append(.dolbyVision)
            } else if video.videoRange?.uppercased() == "HDR" {
                badges.append(.hdr)
            }
        }
        if let audio = streams.first(where: { $0.type == .audio && $0.isDefault == true }) ?? streams.first(where: { $0.type == .audio }) {
            let description = [audio.profile, audio.displayTitle, audio.title].compactMap { $0?.lowercased() }.joined(separator: " ")
            if description.contains("atmos") {
                badges.append(.dolbyAtmos)
            } else if (audio.channels ?? 0) >= 8 {
                badges.append(.surround71)
            } else if (audio.channels ?? 0) >= 6 {
                badges.append(.surround51)
            }
        }
        if streams.contains(where: { $0.type == .subtitle }) {
            badges.append(.subtitles)
        }
        return badges
    }
}
