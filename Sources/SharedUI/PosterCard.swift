import SwiftUI

/// A poster tile: artwork on top, title (and optional subtitle) beneath.
///
/// Uses only system styling — rounded rectangle clip, Material placeholder, Dynamic Type
/// captions, and a platform-appropriate hover/focus effect — so it feels native on each OS.
struct PosterCard: View {
    @AppStorage(MediaItem.seriesProgressKey) private var showSeriesProgress = false
    let title: String
    var subtitle: String?
    var statusItem: MediaItem? = nil
    let imageURL: URL?
    var aspectRatio: CGFloat = 2.0 / 3.0
    var iPhoneAspectRatio: CGFloat? = nil
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    var alignsMixedArtwork = false
    var placeholderSymbol: String = "film"
    var fallbackURLs: [URL] = []
    var fallbackArtwork: Image?
    var onExhausted: (() async -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: ContentSpacing.group) {
            artworkSlot

            captions
        }
        #if os(visionOS)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape([.interaction, .hoverEffect], .rect(cornerRadius: 16))
        .hoverEffect(.highlight)
        #else
        .contentShape(Rectangle())
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(statusItem?.mediaAccessibility(showSeriesProgress: showSeriesProgress).value ?? "")
    }

    @ViewBuilder private var artworkSlot: some View {
        if alignsMixedArtwork {
            Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(alignment: .bottom) { artwork }
        } else {
            artwork
        }
    }

    private var artwork: some View {
        ArtworkTile(
            url: imageURL, aspectRatio: resolvedAspectRatio, placeholderSymbol: placeholderSymbol,
            fallbackURLs: fallbackURLs, fallbackArtwork: fallbackArtwork, onExhausted: onExhausted
        )
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // Status belongs to the artwork, so it lifts with the focus highlight.
        .gusTVArtworkStatus(item: statusItem)
        #if !os(visionOS)
            .posterHoverEffect()
        #endif
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: ContentSpacing.caption) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .gusTVPosterTitle()
            if let subtitle {
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(statusItem?.isBookFormat == true ? 2 : 1)
            }
            if statusItem?.userData?.isWatched == true, let title = statusItem?.completedStatusTitle {
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
        }
        .gusTVCardCaption()
    }

    private var usesIPhoneLayout: Bool {
        #if os(iOS)
            widthClass == .compact
        #else
            false
        #endif
    }

    private var resolvedAspectRatio: CGFloat {
        (usesIPhoneLayout || alignsMixedArtwork) ? iPhoneAspectRatio ?? aspectRatio : aspectRatio
    }

    private var accessibilityLabel: Text {
        if let statusItem {
            Text(statusItem.mediaAccessibility.label)
        } else if let subtitle {
            Text("\(title), \(subtitle)")
        } else {
            Text(title)
        }
    }
}

extension PosterCard {
    private static func artworkAspectRatio(for item: MediaItem) -> CGFloat {
        switch item.type {
        case .musicAlbum, .musicArtist, .audio, .audioBook: 1
        case .photo, .photoAlbum: 4.0 / 3.0
        default: 2.0 / 3.0
        }
    }

    /// Convenience initializer from a media item, choosing a sensible title/subtitle.
    init(item: MediaItem, imageURL: URL?, aspectRatio: CGFloat? = nil, alignsMixedArtwork: Bool = false, fallbackURLs: [URL] = [], onExhausted: (() async -> Void)? = nil) {
        let title: String
        let subtitle: String?

        if item.type == .episode, let series = item.seriesName {
            title = series
            subtitle = item.episodeLocator ?? item.name
        } else if item.type == .boxSet {
            title = item.displayTitle
            subtitle = String(localized: "Collection")
        } else {
            title = item.name ?? "Untitled"
            subtitle = item.bookBrowseSubtitle ?? item.yearText
        }

        self.init(
            title: title,
            subtitle: subtitle,
            imageURL: imageURL,
            aspectRatio: aspectRatio ?? 2.0 / 3.0,
            iPhoneAspectRatio: aspectRatio == nil ? Self.artworkAspectRatio(for: item) : nil,
            alignsMixedArtwork: alignsMixedArtwork,
            placeholderSymbol: item.artworkPlaceholderSymbol,
            fallbackURLs: fallbackURLs,
            onExhausted: onExhausted
        )
        statusItem = item
    }
}

/// A shelf heading with an optional See All link. On tvOS the link sits right after
/// the title, directly above the shelf's first card, so moving up from the shelf
/// lands on it; elsewhere it trails the row.
struct ShelfHeaderRow<Title: View, Accessory: View>: View {
    let title: Title
    let accessory: Accessory

    init(@ViewBuilder title: () -> Title, @ViewBuilder accessory: () -> Accessory) {
        self.title = title()
        self.accessory = accessory()
    }

    var body: some View {
        #if os(tvOS)
            HStack(spacing: 24) {
                title
                accessory
                Spacer(minLength: 0)
            }
        #else
            HStack {
                title
                Spacer()
                accessory
            }
        #endif
    }
}

/// A shelf's heading identifies its destination when navigating with VoiceOver.
struct ShelfSeeAllLink: View {
    let title: String
    let route: GusRoute

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: 4) {
                Text("See All")
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Text("See All \(title)"))
    }
}
