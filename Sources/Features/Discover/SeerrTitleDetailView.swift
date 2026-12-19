import Observation
import SwiftUI

@MainActor @Observable
final class SeerrTitleDetailStore {
    let mediaType: SeerrMediaType
    let id: Int
    private(set) var title: SeerrTitle?
    private(set) var state: LoadState = .idle
    private(set) var revision: UUID?
    private(set) var restrictions: String?
    private var generation = UUID()

    init(mediaType: SeerrMediaType, id: Int) {
        self.mediaType = mediaType
        self.id = id
    }

    func invalidate() {
        generation = UUID()
        title = nil
        state = .idle
    }

    func load(store: SeerrStore) async {
        let revision = store.revision
        let restrictions = String(describing: store.restrictionRevision)
        if self.revision != revision || self.restrictions != restrictions {
            title = nil
        }
        self.revision = revision
        self.restrictions = restrictions
        generation = UUID()
        let operation = generation
        state = .loading
        defer {
            if generation == operation, Task.isCancelled {
                state = title == nil ? .idle : .loaded
            }
        }
        do {
            guard mediaType == .movie || mediaType == .tv else { throw SeerrClientError.invalidPayload }
            let result = try await store.requireClient().details(mediaType: mediaType, id: id)
            guard !Task.isCancelled, store.revision == revision, generation == operation,
                  String(describing: store.restrictionRevision) == restrictions else { return }
            guard store.admits(result) else {
                title = nil
                state = .loaded
                return
            }
            title = result
            state = .loaded
        } catch {
            guard !Task.isCancelled, store.revision == revision, generation == operation,
                  String(describing: store.restrictionRevision) == restrictions else { return }
            store.handle(error)
            guard store.revision == revision else { return }
            state = .failed(error.localizedDescription)
        }
    }
}

/// Metadata, requesting and accessible Jellyfin identity remain distinct actions.
struct SeerrTitleDetailView: View {
    let store: SeerrStore
    @State private var detail: SeerrTitleDetailStore
    @State private var requestTitle: SeerrTitle?
    @State private var confirmBlock = false
    @State private var blockDisabled = false
    @State private var confirmedBlockRequest = 0
    @State private var reportTitle: SeerrTitle?
    @State private var externalURL: URL?
    @Environment(\.openURL) private var openURL
    @StoredContentPolicy private var contentPolicy

    init(mediaType: SeerrMediaType, id: Int, store: SeerrStore) {
        self.store = store
        _detail = State(initialValue: SeerrTitleDetailStore(mediaType: mediaType, id: id))
    }

    private var accessRevision: String {
        "\(store.revision):\(contentPolicy.revision)"
    }

    private var authorizedTitle: SeerrTitle? {
        _ = contentPolicy
        guard detail.revision == store.revision, detail.restrictions == store.restrictionRevision else { return nil }
        return detail.title.flatMap { store.admits($0) ? $0 : nil }
    }

    var body: some View {
        Group {
            if detail.state == .loaded, authorizedTitle == nil {
                RestrictedContentView()
            } else {
                LoadingStateView(state: detail.state, retryAction: { Task { await detail.load(store: store) } }, preservesContent: authorizedTitle != nil) {
                    if let title = authorizedTitle {
                        content(title)
                    }
                }
            }
        }
        .nativeRefreshable { await detail.load(store: store) }
        .navigationTitle(authorizedTitle?.displayTitle ?? String(localized: "Title"))
        .toolbarTitleDisplayMode(.inline)
        .gusTVDetailTitle()
        .gusTVFocusScope()
        .task(id: accessRevision) {
            requestTitle = nil
            reportTitle = nil
            confirmBlock = false
            await detail.load(store: store)
        }
        .gusTVTask(item: $requestTitle, onDismiss: { Task { await detail.load(store: store) } }) { title in
            SeerrRequestView(title: title)
        }
        .gusTVTask(item: $reportTitle) { title in
            SeerrReportIssueView(title: title)
        }
        .alert("Open Seerr on Another Device", isPresented: Binding(get: { externalURL != nil }, set: {
            if !$0 {
                externalURL = nil
            }
        })) {
            Button("Done", role: .cancel) { externalURL = nil }
        } message: {
            if let externalURL {
                Text("Open this address in a browser and sign in to Seerr: \(externalURL.absoluteString)")
            }
        }
        .toolbar {
            #if !os(tvOS)
                ToolbarItem(placement: .primaryAction) { moreActions }
            #endif
        }
    }

    @ViewBuilder private var moreActions: some View {
        if let title = authorizedTitle, let client = store.client {
            Menu {
                if store.user?.canViewIssues == true, title.mediaInfo != nil {
                    NavigationLink {
                        SeerrIssuesView(title: title)
                    } label: { Label("Issues", systemImage: "exclamationmark.bubble") }
                }
                if store.user?.canCreateIssues == true, title.mediaInfo != nil {
                    Button("Report an Issue", systemImage: "exclamationmark.bubble") { reportTitle = title }
                }
                if store.user?.canManageBlocklist == true, title.mediaInfo?.status != .blocklisted {
                    Button("Add to Blocklist", systemImage: "hand.raised", role: .destructive) { confirmBlock = true }
                        .disabled(blockDisabled)
                }
                Button("Open in Seerr", systemImage: "arrow.up.right.square") {
                    let url = client.baseURL.appending(path: "\(detail.mediaType.rawValue)/\(title.id)")
                    openURL(url) { accepted in
                        if !accepted {
                            externalURL = url
                        }
                    }
                }
            } label: { GusToolbarLabel("More Actions", systemImage: "ellipsis") }
                .gusTVToolbarIcon()
                .accessibilityLabel("More Actions")
                .accessibilityIdentifier("Seerr.title.more")
                .confirmationDialog("Block \(title.displayTitle)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                    Button("Block \(title.displayTitle)", role: .destructive) { confirmedBlockRequest += 1 }
                } message: { Text("This prevents Seerr requests for this title for all users.") }
        }
    }

    private func content(_ title: SeerrTitle) -> some View {
        ArtworkDetailPage {
            if let backdrop = SeerrArtwork.url(path: title.backdropPath, width: "w1280") {
                DetailBackdropHeader {
                    AsyncPoster(url: backdrop, placeholderSymbol: "film", fallbackURLs: [SeerrArtwork.url(path: title.posterPath, width: "w780")].compactMap { $0 })
                } summary: { summary(title) }
            } else {
                DetailCoverHeader {
                    SeerrArtworkView(path: title.posterPath, contentMode: .fit, width: "w780")

                } summary: { summary(title) }
            }
        } sections: {
            if detail.mediaType == .tv, let seasons = title.seasons, !seasons.isEmpty {
                seasonList(title, seasons: seasons)
            }
            if let genres = title.genres, !genres.isEmpty {
                categoryLinks("Genres", items: genres, kind: detail.mediaType == .movie ? .movieGenres : .tvGenres)
            }
            if detail.mediaType == .movie, let studios = title.productionCompanies, !studios.isEmpty {
                categoryLinks("Studios", items: studios, kind: .studios)
            }
            if detail.mediaType == .tv, let networks = title.networks, !networks.isEmpty {
                categoryLinks("Networks", items: networks, kind: .networks)
            }
            if let credits = title.credits, !credits.cast.isEmpty || !credits.crew.isEmpty {
                SeerrCreditsSection(credits: credits, store: store)
            }
            if detail.mediaType == .movie, let collection = title.collection, let name = collection.name?.trimmedNilIfEmpty {
                NavigationLink(value: store.navigationRoute(.catalog(name: name, source: .collection(collection.id)))) {
                    Label(name, systemImage: "rectangle.stack")
                }
                .accessibilityIdentifier("Seerr.collection." + String(collection.id))
            }
            SeerrRelatedTitlesSection(
                heading: detail.mediaType == .movie ? String(localized: "Similar Movies") : String(localized: "Similar Series"),
                source: .similar(detail.mediaType, title.id),
                linkID: "Seerr.similar.seeAll",
                store: store
            )
            SeerrRelatedTitlesSection(
                heading: String(localized: "Recommendations"),
                source: .recommendations(detail.mediaType, title.id),
                linkID: "Seerr.recommendations.seeAll",
                store: store
            )
        }
    }

    @ViewBuilder private func summary(_ title: SeerrTitle) -> some View {
        identity(title)
        actions(title)
        if let synopsis = title.overview {
            DetailSynopsis(title: title.displayTitle, overview: synopsis)
        }
    }

    private func categoryLinks(_ heading: LocalizedStringKey, items: [SeerrCategory], kind: SeerrCategoryKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink(item.name, value: store.navigationRoute(.catalog(name: item.name, source: .category(kind, item.id))))
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 8)
            }
            .lookToScroll(.horizontal)
            .gusTVRailViewport()
        }
    }

    private func identity(_ title: SeerrTitle) -> some View {
        VStack(alignment: .leading, spacing: ContentSpacing.caption) {
            Text(title.displayTitle).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
            Text(title.seerrIdentityDescription).foregroundStyle(.secondary)
            if let certification = title.certification {
                Text(certification).font(.subheadline).foregroundStyle(.secondary)
            }
            if let runtime = title.runtime, runtime > 0 {
                Text("\(runtime) min").font(.subheadline).foregroundStyle(.secondary)
            }
            if let rating = title.voteAverage, rating > 0 {
                Text("TMDB \(rating, specifier: "%.1f")/10").font(.subheadline).foregroundStyle(.secondary)
            }
            if let availability = title.seerrAvailabilityDescription {
                Text(availability).font(.headline)
            }
        }
    }

    private func actions(_ title: SeerrTitle) -> some View {
        VStack(alignment: .leading, spacing: ContentSpacing.card) {
            if canOpenRequest(title) {
                DetailPrimaryButton(detail.mediaType == .tv ? "Request Seasons" : "Request", systemImage: "plus.circle") {
                    requestTitle = title
                }
                .accessibilityIdentifier("Seerr.request")
                .gusTVFocus(id: "request", section: "seerr-title:" + detail.mediaType.rawValue + ":" + String(title.id), ids: ["request"], initial: true)
            }
            if title.mediaInfo?.status == .available || title.mediaInfo?.status == .partiallyAvailable {
                SeerrPlaybackMatchView(title: title)
            }
            #if os(tvOS)
                moreActions.gusTVToolbarIcon()
            #endif
            SeerrBlocklistAction(title: title, confirmedRequest: confirmedBlockRequest, disabled: $blockDisabled) {
                detail.invalidate()
                Task { await detail.load(store: store) }
            }
        }
    }

    private func canOpenRequest(_ title: SeerrTitle) -> Bool {
        SeerrRequestEligibility.canOpenReview(title: title, type: detail.mediaType, user: store.user)
    }

    private func seasonList(_ title: SeerrTitle, seasons: [SeerrSeason]) -> some View {
        VStack(alignment: .leading, spacing: ContentSpacing.card) {
            Text("Seasons").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ForEach(seasons.sorted { $0.seasonNumber < $1.seasonNumber }, id: \.seasonNumber) { season in
                NavigationLink(value: store.navigationRoute(.season(seriesID: title.id, number: season.seasonNumber))) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                            Text(season.seerrName).font(.headline)
                            if let count = season.episodeCount {
                                Text("\(count) episodes").font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let availability = title.mediaInfo?.seasons?.first(where: { $0.seasonNumber == season.seasonNumber })?.status.seerrDescription {
                                Text(availability).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .navigationLinkIndicatorVisibility(.visible)
                .accessibilityIdentifier("Seerr.season." + String(season.seasonNumber))
                Divider()
            }
        }
    }
}

struct SeerrCreditsSection: View {
    let credits: SeerrCredits
    let store: SeerrStore

    private var people: [SeerrCredit] {
        var seen: Set<Int> = []
        return (credits.cast + credits.crew).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ContentSpacing.card) {
            Text("Cast & Crew").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: ContentSpacing.card) {
                    ForEach(people) { person in
                        NavigationLink(value: store.navigationRoute(.person(id: person.id, name: person.name))) {
                            VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                                SeerrArtworkView(path: person.profilePath, aspectRatio: 4.0 / 5.0, symbol: "person", width: "w185")
                                    .posterHoverEffect()
                                VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                                    Text(person.name).font(.subheadline.weight(.medium))
                                    if let role = (person.character ?? person.job)?.trimmedNilIfEmpty {
                                        Text(role).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .gusTVCardCaption()
                            }
                            .frame(width: CastCardMetrics.width)
                        }
                        .posterNavigationStyle()
                        .accessibilityIdentifier("Seerr.credit." + String(person.id))
                    }
                }
                .padding(.vertical, 8)
            }
            .lookToScroll(.horizontal)
            .gusTVRailViewport()
        }
    }
}

private struct SeerrRelatedTitlesSection: View {
    let heading: String
    let source: SeerrCatalogSource
    let linkID: String
    let store: SeerrStore
    @State private var catalog: SeerrCatalogStore?

    var body: some View {
        VStack(alignment: .leading, spacing: ContentSpacing.card) {
            if let catalog, catalog.isValid(for: store),
               !catalog.items.isEmpty || catalog.hasMore || catalog.errorMessage != nil
            {
                ShelfHeaderRow {
                    Text(heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                } accessory: {
                    if !catalog.items.isEmpty || catalog.hasMore {
                        ShelfSeeAllLink(title: heading, route: store.navigationRoute(.catalog(name: heading, source: source)))
                            .accessibilityIdentifier(linkID)
                    }
                }
                if let error = catalog.errorMessage {
                    Text(error).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await catalog.load(store: store, refresh: true) } }
                }
                if !catalog.items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: ContentSpacing.card) {
                            ForEach(catalog.items.filter { store.admits($0) }, id: \.seerrCatalogID) { item in
                                SeerrResultLink(title: item, store: store)
                                    .frame(width: MediaRailMetrics.itemWidth(for: .poster))
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .lookToScroll(.horizontal)
                    .gusTVRailViewport()
                }
            }
        }
        .task(id: "\(store.revision):\(source):\(store.restrictionRevision)") {
            let catalog = SeerrCatalogStore(source: source)
            self.catalog = catalog
            await catalog.load(store: store)
        }
    }
}

extension SeerrSeason {
    var seerrName: String {
        seasonNumber == 0 ? String(localized: "Specials") : String(localized: "Season \(seasonNumber)")
    }
}
