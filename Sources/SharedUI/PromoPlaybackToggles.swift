import SwiftUI

struct PromoPlaybackToggles: View {
    let session: SessionStore
    @AppStorage private var moviePromos: Bool
    @AppStorage private var episodePromos: Bool

    init(session: SessionStore) {
        self.session = session
        let scope = session.references.scope
        _moviePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.movieStart, scope: scope))
        _episodePromos = AppStorage(wrappedValue: false, PlaybackPreferences.promoKey(.episodeStart, scope: scope))
    }

    @State private var options = PromoOptions()
    @State private var libraries = [MediaItem]()
    @State private var pending: String?
    @State private var confirm = false
    @State private var count: Int?
    @State private var revision = UUID()
    @State private var ready = false

    var body: some View {
        NavigationLink("Promotional Playback") {
            Form {
                Section("Content Sources") {
                    Picker("Promotional Library", selection: Binding(get: { options.library ?? "" }, set: { id in
                        if id.isEmpty {
                            options.library = nil
                        } else {
                            pending = id; confirm = true
                        }
                    })) {
                        Text("None").tag("")
                        if let selected = options.library, !libraries.contains(where: { $0.id == selected }) {
                            Text("Unavailable Library").tag(selected)
                        }
                        ForEach(libraries, id: \.id) { library in
                            if let id = library.id {
                                Text(library.name ?? id).tag(id)
                            }
                        }
                    }
                    .disabled(!ready)
                    Toggle("Include Local Movie Trailers", isOn: $options.trailers)
                    if ContentRatingGate.storedPolicy().limit == .off && !ContentRatingGate.storedPolicy().hideUnrated {
                        Toggle("Allow Unrated Promotions", isOn: $options.unrated)
                    }
                    Text("Use movie trailers stored beside movies or create a dedicated Jellyfin library of any type, add videos, scan it and choose it here. Gus hides the selected library on this device even when playback is off.")
                    if let count {
                        if count < 0 {
                            Text("Unable to check promotional sources.")
                        } else {
                            Text("Eligible videos: \(count)")
                        }
                    } else {
                        ProgressView("Checking promotional sources…")
                    }
                    Button("Check Again") { revision = UUID() }
                }
                Section("Promotional Playback") {
                    Toggle("Promos Before Movies", isOn: $moviePromos)
                        .accessibilityIdentifier("Settings.moviePromos")
                    Toggle("Promos Before and Between Episodes", isOn: $episodePromos)
                        .accessibilityIdentifier("Settings.episodePromos")
                }.disabled((count ?? 0) <= 0)
                Section("Preferences") {
                    Picker("Promotions Before Movies", selection: $options.movies) {
                        ForEach(1 ... 5, id: \.self) { Text(String($0)).tag($0) }
                    }
                    Picker("Promotions Before Episodes", selection: $options.episodes) {
                        ForEach(1 ... 5, id: \.self) { Text(String($0)).tag($0) }
                    }
                    Picker("Episode Interval (minutes)", selection: $options.interval) {
                        ForEach([0, 15, 30, 45, 60, 90], id: \.self) { Text(String($0)).tag($0) }
                    }
                    Picker("Avoid Repeats (hours)", selection: $options.cooldown) {
                        ForEach([0, 12, 24, 48, 72, 168], id: \.self) { Text(String($0)).tag($0) }
                    }
                    Toggle("Prefer Matching Genres", isOn: $options.genres)
                }
            }
            .navigationTitle("Promotional Playback")
            .confirmationDialog("Use as Promotional Library?", isPresented: $confirm) {
                Button("Use Library") { options.library = pending }
            } message: {
                Text("This entire library will be hidden from normal browsing in Gus on this device. Its videos may play before movies and episodes. Other Jellyfin apps are unaffected.")
            }
            .onChange(of: options) { _, value in
                guard let native = session.mediaProvider as? JellyfinMediaProviderSession,
                      native.promoOptions != value else { return }
                let changed = native.promoOptions.library != value.library
                native.promoOptions = value
                count = nil
                revision = UUID()
                if changed {
                    UserDefaults.standard.set(UUID().uuidString, forKey: "gus.promoBrowseRevision")
                    session.browseCache.purge()
                    SpotlightIndexer.deleteIndex(serverID: session.server.id, userID: session.user.id)
                    #if os(tvOS)
                        TopShelfSnapshot.clear()
                    #elseif canImport(WidgetKit) && !os(watchOS)
                        GusWidgetSnapshot.clear(at: GusWidgetSnapshot.fileURL())
                    #endif
                    Task { await session.homeStore().refresh() }
                }
            }
            .task(id: revision) {
                guard let native = session.mediaProvider as? JellyfinMediaProviderSession else { count = -1; return }
                count = nil
                ready = false
                options = native.promoOptions
                do {
                    let views = try await native.promoLibraries()
                    try Task.checkCancellation()
                    libraries = views
                    ready = true
                    let total = try await native.refreshPromos()
                    try Task.checkCancellation()
                    count = total
                } catch {
                    if !Task.isCancelled {
                        count = -1
                    }
                }
            }
        }
    }
}
