import SwiftUI

struct RecentSearchesView: View {
    @Environment(SessionStore.self) private var session
    @State private var confirmsClear = false
    let onSelect: (SearchHistoryEntry) -> Void

    var body: some View {
        let history = session.searchHistory
        let entries = history.entries
        if entries.isEmpty {
            ContentUnavailableView("Search Library", systemImage: "magnifyingglass")
        } else {
            #if os(tvOS)
                tvRecentChips(entries, history: history)
            #else
                recentList(entries, history: history)
            #endif
        }
    }

    #if os(tvOS)
        /// Recent searches as one row of capsules under the keyboard, with Clear
        /// Search History at the end of the row.
        private func tvRecentChips(_ entries: [SearchHistoryEntry], history: SearchHistoryStore) -> some View {
            VStack(alignment: .leading, spacing: ContentSpacing.card) {
                Text("Recent Searches")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ContentSpacing.card) {
                        ForEach(entries) { entry in
                            Button { onSelect(entry) } label: { chipLabel(entry) }
                                .accessibilityIdentifier("Search.recent." + entry.id)
                                .contextMenu {
                                    Button("Remove from History", systemImage: "trash", role: .destructive) { history.remove(entry) }
                                }
                                .accessibilityAction(named: "Remove from History") { history.remove(entry) }
                        }
                        Button("Clear Search History", systemImage: "trash", role: .destructive) { confirmsClear = true }
                            .accessibilityIdentifier("Search.clearRecent")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.vertical, ContentSpacing.section)
                }
                .scrollClipDisabled()
            }
            .focusSection()
            .gusTVPagePadding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .alert("Clear Search History?", isPresented: $confirmsClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear Search History", role: .destructive) { history.clear() }
            }
        }

        @ViewBuilder private func chipLabel(_ entry: SearchHistoryEntry) -> some View {
            switch entry {
            case let .typed(text):
                Label(text, systemImage: "magnifyingglass")
            case let .natural(text):
                Label { Text(verbatim: text) } icon: { Image(systemName: "text.magnifyingglass") }
                    .accessibilityValue(Text("Natural Language"))
            case let .related(search):
                Label(search.name, systemImage: search.kind.systemImage)
                    .accessibilityValue(Text(search.kind.title))
            }
        }
    #endif

    private func recentList(_ entries: [SearchHistoryEntry], history: SearchHistoryStore) -> some View {
        Group {
            List {
                Section {
                    ForEach(entries) { entry in
                        Button { onSelect(entry) } label: {
                            switch entry {
                            case let .typed(text):
                                Label(text, systemImage: "magnifyingglass")
                            case let .natural(text):
                                Label {
                                    VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                                        Text(verbatim: text)
                                        Text("Natural Language").font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: "text.magnifyingglass") }
                            case let .related(search):
                                Label {
                                    VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                                        Text(search.name)
                                        Text(search.kind.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: search.kind.systemImage) }
                            }
                        }
                        .accessibilityIdentifier("Search.recent." + entry.id)
                        .contextMenu {
                            Button("Remove from History", systemImage: "trash", role: .destructive) { history.remove(entry) }
                        }
                        .accessibilityAction(named: "Remove from History") { history.remove(entry) }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            history.remove(entries[index])
                        }
                    }
                } header: {
                    Text("Recent Searches")
                } footer: {
                    #if os(visionOS)
                        Button("Clear Search History") { confirmsClear = true }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("Search.clearRecent")
                            .padding(.top, ContentSpacing.group)
                    #endif
                }
                #if !os(visionOS)
                    Button("Clear Search History", role: .destructive) { confirmsClear = true }
                        .accessibilityIdentifier("Search.clearRecent")
                #endif
            }
            #if os(visionOS)
            .frame(maxWidth: 560)
            .padding(.horizontal, ContentSpacing.section)
            .frame(maxWidth: .infinity)
            #endif
            .alert("Clear Search History?", isPresented: $confirmsClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear Search History", role: .destructive) { history.clear() }
            }
        }
    }
}

struct SearchResultsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(RootNavigationState.self) private var root
    @Environment(SessionStore.self) private var session
    let store: SearchStore

    let searchState: SectionSearchState

    private var usesList: Bool {
        searchState.showsList || dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        LoadingStateView(
            state: store.state,
            isEmpty: store.results.isEmpty && !store.canLoadMore,
            emptyTitle: String(localized: "No Results"),
            emptySymbol: "magnifyingglass",
            retryAction: { Task { await store.search(store.query) } }
        ) {
            ScrollView {
                #if os(tvOS)
                    TVSearchCompletionRows()
                    if usesList {
                        resultGrid
                    } else {
                        groupedResults
                    }
                #else
                    resultGrid
                #endif
            }
            .gusVisibleContent(.search(RootNavigationState.searchID), isLoading: store.state.isLoading || store.isRefreshing || store.isLoadingNextPage)
            .searchResultsScroll(viewport: searchState.viewport, anchor: Bindable(searchState).scrollAnchor)
            .lookToScroll()
        }
    }

    private var resultIDs: [String] {
        store.results.map { ItemRef(item: $0).id }
    }

    private var resultGrid: some View {
        LazyVGrid(columns: usesList ? [GridItem(.flexible())] : PosterGrid.columns, alignment: .leading, spacing: usesList ? PosterGrid.spacing : PosterGrid.rowSpacing) {
            let ids = resultIDs
            ForEach(store.results, id: \.id) { item in
                resultCell(item, ids: ids)
            }
            resultFooter
        }
        .scrollTargetLayout()
        .gusTVPagePadding()
    }

    #if os(tvOS)
        /// The TV groups results by kind into rails, as the TV app does. Every card
        /// keeps one search focus section, so focus restoration and paging still
        /// follow the store's result order.
        private var groupedResults: some View {
            LazyVStack(alignment: .leading, spacing: ContentSpacing.section) {
                let ids = resultIDs
                ForEach(SearchResultSection.sections(for: store.results)) { section in
                    VStack(alignment: .leading, spacing: ContentSpacing.card) {
                        Text(section.group.title)
                            .gusPhoneRailHeading()
                            .accessibilityAddTraits(.isHeader)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: MediaRailMetrics.spacing(for: .poster)) {
                                ForEach(section.items, id: \.id) { item in
                                    resultCell(item, ids: ids)
                                        .frame(width: MediaRailMetrics.itemWidth(for: section.group == .genres ? .backdrop : .poster))
                                }
                            }
                            .scrollTargetLayout()
                            .gusTVRailPadding()
                        }
                        .scrollClipDisabled()
                        // Each rail keeps its own horizontal position, so returning from a
                        // detail can rebuild the focused card before focus restores to it.
                        .scrollPosition(id: root.scrollBinding(for: RootNavigationState.searchID + ":rail:" + store.query + ":" + section.id))
                    }
                    .id("Search.group." + section.id)
                    .tvFocusSection()
                }
                resultFooter
            }
            .scrollTargetLayout()
            .gusTVPagePadding()
        }
    #endif

    private func resultCell(_ item: MediaItem, ids: [String]) -> some View {
        resultLink(item)
            .navigationLinkIndicatorVisibility(usesList ? .visible : .automatic)
            .id(ItemRef(item: item).id)
            .posterNavigationStyle()
            .gusTVFocus(id: ItemRef(item: item).id, section: RootNavigationState.searchID, ids: ids, item: item)
            .task { await store.loadMoreIfNeeded(currentItem: item) }
    }

    @ViewBuilder private var resultFooter: some View {
        if store.isRefreshing {
            ProgressView().accessibilityLabel("Refreshing")
        }
        if let error = store.refreshError {
            VStack(spacing: ContentSpacing.group) {
                Text(error).foregroundStyle(.secondary)
                Button("Try Again") { Task { await store.search(store.query) } }
                    .disabled(store.isRefreshing)
            }
        } else if let error = store.pageError {
            Text(error).foregroundStyle(.secondary)
        }
        if store.canLoadMore {
            Button("Continue Searching") { Task { await store.continueSearching() } }
                .disabled(store.isLoadingNextPage)
                .frame(minHeight: 44)
        }
        if store.isLoadingNextPage {
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func resultLink(_ item: MediaItem) -> some View {
        if item.type == .genre {
            MediaItemNavigationLink(item: item, searchQuery: store.query) {
                VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                    Label(item.displayTitle, systemImage: "tag")
                        .font(.headline)
                    Text("Genre").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("Search.genre." + (item.id ?? ""))
        } else {
            MediaItemNavigationLink(item: item, searchQuery: store.query) {
                if usesList {
                    MediaLibraryRow(item: item)
                } else {
                    PosterCard(item: item, imageURL: session.mediaProvider.primaryImageURL(for: item, context: .posterGrid), fallbackURLs: session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 360)))
                }
            }
            .mediaItemContextMenu(item: item)
            .accessibilityIdentifier("Search.result." + ItemRef(item: item).id)
        }
    }
}

/// A kind of search result, in the order the TV shows its rails.
enum SearchResultGroup: CaseIterable, Hashable {
    case genres, movies, series, episodes, music, books, collections, other

    init(_ type: MediaItemType?) {
        switch type {
        case .genre: self = .genres
        case .movie, .trailer: self = .movies
        case .series, .season: self = .series
        case .episode: self = .episodes
        case .audio, .musicAlbum, .musicArtist, .playlist: self = .music
        case .book, .audioBook: self = .books
        case .boxSet: self = .collections
        default: self = .other
        }
    }

    var title: String {
        switch self {
        case .genres: String(localized: "Genres")
        case .movies: String(localized: "Movies")
        case .series: String(localized: "Series")
        case .episodes: String(localized: "Episodes")
        case .music: String(localized: "Music")
        case .books: String(localized: "Books")
        case .collections: String(localized: "Collections")
        case .other: String(localized: "Other")
        }
    }
}

/// One rail of search results. Items keep the store's order within their group.
struct SearchResultSection: Identifiable {
    let group: SearchResultGroup
    let items: [MediaItem]

    var id: String {
        String(describing: group)
    }

    static func sections(for items: [MediaItem]) -> [SearchResultSection] {
        let buckets = Dictionary(grouping: items) { SearchResultGroup($0.type) }
        return SearchResultGroup.allCases.compactMap { group in
            buckets[group].map { SearchResultSection(group: group, items: $0) }
        }
    }
}

extension View {
    @ViewBuilder func searchResultsScroll(viewport: SearchResultsViewport?, anchor: Binding<String?>) -> some View {
        #if os(tvOS)
            scrollPosition(id: anchor)
        #else
            if let viewport {
                modifier(SearchResultsScrollRestoration(viewport: viewport))
                    .id(ObjectIdentifier(viewport))
            } else {
                scrollPosition(id: anchor)
            }
        #endif
    }
}

#if !os(tvOS)
    private struct SearchResultsScrollRestoration: ViewModifier {
        @Environment(RootNavigationState.self) private var navigation
        let viewport: SearchResultsViewport
        @State private var position = ScrollPosition()
        @State private var isOnscreen = false
        @State private var pendingDistance: CGFloat?

        private struct Geometry: Equatable {
            let distanceFromTop: CGFloat
            let contentHeight: CGFloat
        }

        private var showsResults: Bool {
            navigation.showsSearchResults(viewport)
        }

        func body(content: Content) -> some View {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: Geometry.self) {
                    // ScrollPosition measures from the top including the native toolbar inset.
                    Geometry(distanceFromTop: $0.contentOffset.y + $0.contentInsets.top, contentHeight: $0.contentSize.height)
                } action: { old, new in
                    guard isOnscreen, showsResults else { return }
                    if let pendingDistance {
                        if abs(pendingDistance - new.distanceFromTop) < 1 {
                            self.pendingDistance = nil
                        } else if old.contentHeight != new.contentHeight {
                            // Lazy rows can grow after the first layout clamps the offset.
                            position.scrollTo(y: pendingDistance)
                        }
                    } else {
                        viewport.distanceFromTop = new.distanceFromTop
                    }
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting {
                        pendingDistance = nil
                    }
                }
                .onAppear {
                    isOnscreen = true
                    restore()
                }
                .onDisappear { isOnscreen = false }
                .onChange(of: showsResults) { _, shown in
                    if shown {
                        restore()
                    }
                }
        }

        private func restore() {
            guard isOnscreen, showsResults, let distance = viewport.distanceFromTop else { return }
            pendingDistance = distance
            position.scrollTo(y: distance)
        }
    }
#endif

/// The global search keeps its loaded pages when this surface is temporarily hidden.
struct OwnedSearchResults: View {
    @Environment(SessionStore.self) private var session
    let state: SectionSearchState
    @State private var store: SearchStore?
    @State private var owner = UUID()

    var body: some View {
        Group {
            if state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView("Search Library", systemImage: "magnifyingglass")
            } else if let store {
                SearchResultsView(store: store, searchState: state)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if let store {
                state.retain(store, owner: owner)
            } else {
                store = state.acquireStore(session: session, owner: owner)
            }
        }
        .onDisappear {
            state.release(owner: owner)
        }
        .onChange(of: state.text) { _, _ in state.updateQuery() }
    }
}
