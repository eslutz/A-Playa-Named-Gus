import SwiftUI

struct LibraryGridView: View {
    @Environment(RootNavigationState.self) private var navigationState
    @Environment(SessionStore.self) private var session
    @StoredContentPolicy private var contentPolicy
    let scope: LibraryGridScope
    private var searchResults: RelatedSearchResults?
    @State private var localStore: LibraryStore?
    private var store: LibraryStore? {
        searchResults?.pages ?? localStore
    }

    private var showsList: Bool {
        get { navigationState.libraryListModes[scope.storeIdentity, default: false] }
        nonmutating set { navigationState.libraryListModes[scope.storeIdentity] = newValue }
    }

    private var showsPhotoAlbums: Bool {
        get { navigationState.photoAlbumModes[scope.storeIdentity, default: false] }
        nonmutating set { navigationState.photoAlbumModes[scope.storeIdentity] = newValue }
    }

    private var photoAlbumsSelection: Binding<Bool> {
        Binding(get: { showsPhotoAlbums }, set: { showsPhotoAlbums = $0 })
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    init(library: MediaItem) {
        scope = .library(library)
    }

    init(scope: LibraryGridScope, searchResults: RelatedSearchResults? = nil) {
        self.searchResults = searchResults
        self.scope = scope
    }

    private var isPhotos: Bool {
        switch scope {
        case let .library(item): item.collectionType == .photos
        case let .category(category): category == .photos
        case .photoLibrary: true
        case .musicLibrary, .latest, .related: false
        }
    }

    private var collectionFormat: CollectionFormat? {
        switch scope {
        case .category(.movies): .movies
        case let .library(item) where item.collectionType == .movies: .movies
        case .category(.books): .books
        case .category(.audiobooks): .audiobooks
        case let .library(item) where item.collectionType == .books: .all // A library may contain both book formats.
        default: nil
        }
    }

    private var isMusic: Bool {
        switch scope {
        case let .library(item): item.collectionType == .music
        case let .category(category): category == .music
        case .musicLibrary: true
        case .photoLibrary, .latest, .related: false
        }
    }

    private var emptyCover: LibraryCover? {
        switch scope {
        case .category(.music), .musicLibrary: .music
        case .category(.photos), .photoLibrary: .photos
        case let .library(library): LibraryCover(library: library)
        default: nil
        }
    }

    private var usesMusicLayout: Bool {
        #if os(iOS)
            isMusic && (widthClass == .compact || DeviceIdentity.usesIPadPresentation)
        #else
            false
        #endif
    }

    private var effectiveScope: LibraryGridScope {
        #if os(iOS)
            if usesMusicLayout {
                return .musicLibrary(parentID: scope.parentID)
            }
            if isPhotos, widthClass == .compact || DeviceIdentity.usesIPadPresentation {
                return .photoLibrary(parentID: scope.parentID, albums: showsPhotoAlbums)
            }
        #endif
        return scope
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ContentSpacing.section) {
                #if os(tvOS)
                    if searchResults == nil {
                        // Sort, Filter and Collections sit in one focus row of titled
                        // capsules under the title. They open the same native menus.
                        VStack(alignment: .leading, spacing: ContentSpacing.card) {
                            Text(scope.title).font(.largeTitle.bold())
                                .accessibilityAddTraits(.isHeader)
                            HStack(spacing: ContentSpacing.card) {
                                if let store {
                                    LibraryTVFilterBar(store: store).disabled(store.isLoading)
                                }
                                if let collectionFormat {
                                    collectionsLink(collectionFormat)
                                }
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .focusSection()
                        }
                        .padding(.bottom, 24)
                    }
                #endif
                if let target = scope.relatedSearch {
                    Label(target.kind.title, systemImage: target.kind.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("Library.relatedKind")
                }
                #if os(tvOS)
                    if searchResults != nil, let collectionFormat {
                        collectionsLink(collectionFormat)
                    }
                #else
                    if let collectionFormat {
                        collectionsLink(collectionFormat)
                    }
                #endif
                if let store, store.scope == effectiveScope, store.matchesRestriction {
                    if let message = store.refreshError {
                        VStack(spacing: 8) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Try Again") { Task { await store.load() } }
                        }
                    }
                    if store.items.isEmpty, store.state == .idle || store.state == .loading {
                        BrowseGridPlaceholder(list: showsList)
                    } else {
                        LoadingStateView(
                            state: store.state, isEmpty: store.items.isEmpty && !store.canLoadMore,
                            emptyTitle: String(localized: "Empty Library"), emptySymbol: "rectangle.on.rectangle",
                            emptyArtwork: emptyCover?.image, retryAction: { Task { await store.load() } }
                        ) {
                            grid(store)
                        }
                    }
                } else {
                    BrowseGridPlaceholder(list: showsList)
                }
            }
            .gusTVPagePadding()
            .frame(maxWidth: PageContentMetrics.maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .gusTVBrowseViewport()
        .navigationTitle(scope.title)
        .gusTVDetailTitle(showsNavigationBar: searchResults != nil)
        .toolbar {
            #if os(tvOS)
                if searchResults != nil, let store {
                    ToolbarItem { LibraryFilterMenu(store: store).disabled(store.isLoading) }
                }
            #else
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsList.toggle()
                    } label: {
                        Label(showsList ? "Grid" : "List", systemImage: showsList ? "square.grid.2x2" : "list.bullet")
                    }
                    .accessibilityIdentifier("Library.displayMode")
                    .gusIPadIconOnly()
                    .gusIPhoneOrIPadOnly()
                }
                if let store {
                    ToolbarItem { LibraryFilterMenu(store: store).disabled(store.isLoading) }
                }
            #endif
        }
        .modifier(BookSeriesManagement(store: store))
        .safeAreaInset(edge: .top) {
            if isPhotos {
                Picker("Photos", selection: photoAlbumsSelection) {
                    Text("All Photos").tag(false)
                    Text("Albums").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 24).padding(.vertical, 8)
                .background(.background)
                .gusIPhoneOrIPadOnly()
            }
        }
        .task(id: effectiveScope.storeIdentity + contentPolicy.revision) {
            let pages = navigationState.libraryStore(for: effectiveScope, session: session, searchResults: searchResults)
            if searchResults == nil {
                localStore = pages
                await pages.loadIfNeeded()
            } else if pages.state == .loading {
                // An adaptive layout can replace the owner while its first page is still loading.
                await pages.load(superseding: true)
            } else if pages.state == .idle || !pages.matchesRestriction {
                await pages.loadIfNeeded()
            }
        }
        .gusVisibleContent(.library(searchResults?.storeKey ?? effectiveScope.storeIdentity), isLoading: store?.isLoading ?? true)
        .searchResultsScroll(viewport: searchResults?.viewport, anchor: searchResults.map { Bindable($0).scrollAnchor } ?? navigationState.scrollBinding(for: "library:" + scope.storeIdentity))
        .lookToScroll()
        .refreshable { await store?.load() }
    }

    private func collectionsLink(_ format: CollectionFormat) -> some View {
        NavigationLink(value: GusRoute.collections(.init(scope: session.references.scope, format: format, movieLibraryID: format == .movies ? scope.parentID : nil))) {
            Label("Collections", systemImage: "rectangle.stack")
        }
        .accessibilityIdentifier("Library.collections")
    }

    @ViewBuilder private func grid(_ store: LibraryStore) -> some View {
        if scope.groupsBookSeries {
            BookShelfView(store: store, showsList: showsList)
            if store.isLoadingNextPage {
                ProgressView().accessibilityLabel("Loading series")
            }
        } else if usesMusicLayout {
            musicContent(store)
        } else if showsList {
            LazyVStack(spacing: 0) {
                ForEach(store.items, id: \.id) { item in
                    MediaItemNavigationLink(item: item) { MediaLibraryRow(item: item) }
                        .buttonStyle(.plain)
                        .navigationLinkIndicatorVisibility(.visible)
                        .mediaItemContextMenu(item: item)
                        .id(ItemRef(item: item).id)
                        .task { await store.loadMoreIfNeeded(currentItem: item) }
                    Divider()
                }
                if let error = store.pageError {
                    Text(error).foregroundStyle(.secondary)
                }
                if store.canLoadMore {
                    Button("Continue Searching") { Task { await store.continueSearching() } }
                        .disabled(store.isLoadingNextPage).frame(minHeight: 44)
                }
                if store.isLoadingNextPage {
                    ProgressView()
                }
            }
            .scrollTargetLayout()
        } else {
            posterGrid(store)
        }
    }

    private func musicContent(_ store: LibraryStore) -> some View {
        let albums = store.items.filter { $0.type == .musicAlbum }
        let artists = store.items.filter { $0.type == .musicArtist }
        return VStack(alignment: .leading, spacing: ContentSpacing.section) {
            AdaptiveStack(horizontalMinimumWidth: 360 + 32 + 240, horizontalAlignment: .top, horizontalSpacing: 32, verticalSpacing: 24, prefersVertical: !usesMusicColumns || artists.isEmpty) { horizontal in
                musicAlbums(albums, store: store)
                    .frame(minWidth: horizontal ? 360 : nil, maxWidth: .infinity, alignment: .leading)
                if !artists.isEmpty {
                    musicArtists(artists, store: store)
                        .frame(width: horizontal ? 240 : nil, alignment: .leading)
                }
            }
            if let error = store.pageError {
                Text(error).foregroundStyle(.secondary)
            }
            if store.canLoadMore {
                Button("Continue Searching") { Task { await store.continueSearching() } }
                    .disabled(store.isLoadingNextPage).frame(minHeight: 44)
            }
            if store.isLoadingNextPage {
                ProgressView()
            }
        }
        .scrollTargetLayout()
    }

    private var usesMusicColumns: Bool {
        #if os(iOS)
            DeviceIdentity.usesIPadPresentation && widthClass == .regular && !dynamicTypeSize.isAccessibilitySize
        #else
            false
        #endif
    }

    private func musicAlbums(_ albums: [MediaItem], store: LibraryStore) -> some View {
        VStack(alignment: .leading, spacing: ContentSpacing.card) {
            if usesMusicColumns {
                Text("Albums").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            }
            if showsList {
                LazyVStack(spacing: 0) {
                    ForEach(albums, id: \.id) { album in
                        musicRow(album, subtitle: musicSubtitle(album), store: store)
                    }
                }
            } else {
                LazyVGrid(columns: PosterGrid.columns, alignment: .leading, spacing: PosterGrid.rowSpacing) {
                    ForEach(albums, id: \.id) { album in
                        NavigationLink(value: GusRoute.item(.init(item: album))) {
                            PosterCard(title: album.displayTitle, subtitle: musicSubtitle(album), statusItem: album, imageURL: session.mediaProvider.primaryImageURL(for: album, context: .posterGrid), aspectRatio: 1, placeholderSymbol: "music.note", fallbackURLs: session.mediaProvider.artworkURLs(for: album, request: .init(role: .square, maxWidth: 360)))
                        }
                        .posterNavigationStyle()
                        .mediaItemContextMenu(item: album)
                        .id(ItemRef(item: album).id)
                        .task { await store.loadMoreIfNeeded(currentItem: album) }
                    }
                }
            }
        }
    }

    private func musicArtists(_ artists: [MediaItem], store: LibraryStore) -> some View {
        VStack(alignment: .leading, spacing: usesMusicColumns ? 16 : 24) {
            if !artists.isEmpty {
                Text("Artists").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(artists, id: \.id) { artist in
                        musicRow(artist, subtitle: nil, store: store)
                    }
                }
            }
        }
    }

    private func musicSubtitle(_ album: MediaItem) -> String? {
        let fields = [album.albumArtist ?? album.artists.first, album.productionYear.map(String.init)].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    private func musicRow(_ item: MediaItem, subtitle: String?, store: LibraryStore) -> some View {
        NavigationLink(value: GusRoute.item(.init(item: item))) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayTitle).foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.visible)
        .mediaItemContextMenu(item: item)
        .id(ItemRef(item: item).id)
        .task { await store.loadMoreIfNeeded(currentItem: item) }
    }

    private func posterGrid(_ store: LibraryStore) -> some View {
        LazyVGrid(columns: PosterGrid.columns, alignment: .leading, spacing: PosterGrid.rowSpacing) {
            ForEach(store.items, id: \.id) { item in
                MediaItemNavigationLink(item: item) { PosterCard(item: item, imageURL: session.mediaProvider.primaryImageURL(for: item, context: .posterGrid), fallbackURLs: session.mediaProvider.artworkURLs(for: item, request: .init(role: .poster, maxWidth: 360))) }
                    .id(ItemRef(item: item).id)
                    .posterNavigationStyle()
                    .mediaItemContextMenu(item: item)
                    .gusTVFocus(id: ItemRef(item: item).id, section: searchResults?.storeKey ?? "library:" + scope.storeIdentity, ids: store.items.map { ItemRef(item: $0).id }, initial: item.id == store.items.first?.id, item: item)
                    .task { await store.loadMoreIfNeeded(currentItem: item) }
            }
            if let error = store.pageError {
                Text(error).foregroundStyle(.secondary)
            }
            if store.canLoadMore {
                Button("Continue Searching") { Task { await store.continueSearching() } }.disabled(store.isLoadingNextPage).frame(minHeight: 44)
            }
            if store.isLoadingNextPage {
                ProgressView().gridCellColumns(PosterGrid.columns.count).frame(maxWidth: .infinity).padding(.vertical)
            }
        }
        .scrollTargetLayout()
        .tvFocusSection()
    }
}

#if os(tvOS)
    /// Titled Sort and Filter capsules for the TV library header. Each shows its
    /// current choice and opens the same picker as the shared filter menu.
    private struct LibraryTVFilterBar: View {
        let store: LibraryStore

        var body: some View {
            Menu {
                Picker("Sort", selection: LibraryFilterMenu.sortSelection(store)) {
                    ForEach(LibrarySortOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                Label(store.filter.sort.title, systemImage: "arrow.up.arrow.down")
            }
            .accessibilityLabel("Sort")
            .accessibilityValue(store.filter.sort.title)
            .accessibilityIdentifier("Library.sort")

            Menu {
                Picker("Filter", selection: LibraryFilterMenu.statusSelection(store)) {
                    ForEach(LibraryStatusFilter.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                Label(store.filter.status.title, systemImage: store.filter.hasActiveFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            }
            .accessibilityLabel("Filter")
            .accessibilityValue(store.filter.status.title)
            .accessibilityIdentifier("Library.filter")
        }
    }
#endif

private struct LibraryFilterMenu: View {
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    let store: LibraryStore

    private var filterSymbol: String {
        store.filter.hasActiveFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
    }

    var body: some View {
        Menu {
            Picker("Sort", selection: sortSelection) {
                ForEach(LibrarySortOption.allCases) { option in
                    Text(option.title)
                        .tag(option)
                }
            }

            Picker("Filter", selection: statusSelection) {
                ForEach(LibraryStatusFilter.allCases) { option in
                    Text(option.title)
                        .tag(option)
                }
            }
        } label: {
            GusToolbarLabel("Filter", systemImage: filterSymbol, tvSystemImage: "line.3.horizontal.decrease")
                .accessibilityValue(store.filter.hasActiveFilter ? String(localized: "Active") : "")
        }
        .gusIPadIconOnly()
        .gusTVToolbarIcon()
        .accessibilityLabel("Filter")
        .accessibilityValue(store.filter.hasActiveFilter ? String(localized: "Active") : "")
    }

    private var sortSelection: Binding<LibrarySortOption> {
        Self.sortSelection(store)
    }

    private var statusSelection: Binding<LibraryStatusFilter> {
        Self.statusSelection(store)
    }

    static func sortSelection(_ store: LibraryStore) -> Binding<LibrarySortOption> {
        Binding {
            store.filter.sort
        } set: { sort in
            var filter = store.filter
            filter.sort = sort
            Task { await store.applyFilter(filter) }
        }
    }

    static func statusSelection(_ store: LibraryStore) -> Binding<LibraryStatusFilter> {
        Binding {
            store.filter.status
        } set: { status in
            var filter = store.filter
            filter.status = status
            Task { await store.applyFilter(filter) }
        }
    }
}
