import AppIntents
import SwiftUI

#if os(iOS)
    import Intents
#endif

/// Account, known servers, sign-out, and version info.
struct SettingsView: View {
    @Environment(AppModel.self) private var appModel
    #if os(macOS)
        @Environment(MacSignOutRequest.self) private var signOutRequest
    #endif
    @Environment(RootNavigationState.self) private var navigationState
    @Environment(SessionStore.self) private var session
    @Environment(OfflineDownloadStore.self) private var downloads
    @Environment(SavedMediaStore.self) private var videoPlaylists

    #if os(iOS)
        @State private var siriAuthorization = INPreferences.siriAuthorizationStatus()
        @AppStorage("dev.ericslutz.gus.showLibrarySiriTip") private var showLibrarySiriTip = true
    #endif
    @State private var rememberPlaybackTracks = false
    @State private var showingTVAccentEditor = false
    @State private var reauthenticationServer: ServerConnection?
    @State private var switchErrorMessage: String?
    @StoredContentPolicy private var contentPolicy
    @AppStorage(ContentRatingGate.limitDefaultsKey) private var manualLimit = ContentRatingGate.Limit.off
    @AppStorage(ContentRatingGate.hideUnratedDefaultsKey) private var hideUnratedContent = false
    @AppStorage(MediaItem.seriesProgressKey) private var showSeriesProgress = false
    #if !os(visionOS)
        @AppStorage(AppearanceSetting.defaultsKey) private var appearanceRawValue = AppearanceSetting.system.rawValue
    #endif
    @AppStorage(PlaybackQuality.defaultsKey) private var playbackQualityRawValue = PlaybackQuality.maximum.rawValue
    @AppStorage(PlaybackPreferences.autoPlayNextEpisodeKey) private var autoPlayNextEpisode = true
    #if os(tvOS)
        @State private var category = TVSettingsCategory.account
    #endif

    /// The TV shows one category at a time beside its category list, as the
    /// system Settings app does; other platforms show every section.
    private func shows(_ category: TVSettingsCategory) -> Bool {
        #if os(tvOS)
            self.category == category
        #else
            true
        #endif
    }

    var body: some View {
        settingsLayout
            .task(id: session.references.scope) {
                rememberPlaybackTracks = PlaybackTrackMemory.shared.isEnabled(scope: session.references.scope)
            }
            .gusTVAccentEditor(isPresented: $showingTVAccentEditor)
            .navigationTitle("Settings")
            .task {
                downloads.load(serverID: session.server.id, userID: session.user.id)
            }
            .sheet(item: $reauthenticationServer) { server in
                NavigationStack {
                    SignInView(server: server)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") {
                                    reauthenticationServer = nil
                                }
                            }
                        }
                }
            }
            .alert(
                "Account Switch Failed",
                isPresented: Binding(
                    get: { switchErrorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            switchErrorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {
                    switchErrorMessage = nil
                }
            } message: {
                Text(switchErrorMessage ?? "")
            }
    }

    @ViewBuilder private var settingsLayout: some View {
        #if os(tvOS)
            HStack(alignment: .top, spacing: TVLayoutMetrics.sideMargin) {
                TVSettingsCategoryList(selection: $category)
                    .frame(width: 520)
                settingsForm
                    .settingsFormStyle()
                    .focusSection()
            }
        #else
            settingsForm
                .settingsFormStyle()
        #endif
    }

    private var settingsForm: some View {
        Form {
            if shows(.account) {
                accountSections
            }
            if shows(.playback) {
                playbackSection
            }
            if shows(.siri) {
                siriSection
                IntelligenceSettingsSection()
            }
            if shows(.sync) {
                syncSection
            }
            if shows(.appearance) {
                appearanceSection
                #if os(tvOS)
                    TVThemeSettingsControls { showingTVAccentEditor = true }
                #endif
            }
            if shows(.restrictions) {
                restrictionsSection
            }
            if shows(.account) {
                Section {
                    Button("Sign Out", role: .destructive) {
                        #if os(macOS)
                            signOutRequest.request(for: session)
                        #else
                            Task { await appModel.signOut() }
                        #endif
                    }
                }
            }
            if shows(.integrations) {
                Section("Integrations") {
                    NavigationLink(value: GusRoute.screen(.seerrSettings)) {
                        Label("Seerr", systemImage: "sparkles")
                    }
                }
            }
            if shows(.developer) {
                Section("Developer") {
                    NavigationLink(value: GusRoute.screen(.clientLogs)) {
                        Label("Client Logs", systemImage: "ladybug")
                    }
                }
            }
            if shows(.about) {
                Section("About") {
                    LabeledContent("Version", value: DeviceIdentity.appVersion)
                    LabeledContent("Client", value: DeviceIdentity.clientName)
                    LabeledContent("Device", value: DeviceIdentity.deviceName)
                }
            }
        }
    }

    @ViewBuilder private var accountSections: some View {
        Section("Account") {
            Button {
                navigationState.isProfilePresented = true
            } label: {
                LabeledContent("User", value: session.user.name)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("View and Edit Profile")
            .accessibilityIdentifier("Settings.profile")
            LabeledContent("Server", value: session.server.name)
            LabeledContent("Address", value: session.server.url.absoluteString)
        }

        ForEach(appModel.servers) { server in
            let users = appModel.users(on: server)
            if !users.isEmpty {
                Section {
                    ForEach(users) { user in
                        storedUserRow(user, server: server)
                    }
                } header: {
                    Text(server.name)
                }
            }
        }

        if DownloadsAvailability.isSupported, session.mediaProvider.capabilities.supportsDownloads {
            DownloadsSettingsSection(
                byteCount: downloads.totalByteCount(serverID: session.server.id, userID: session.user.id),
                isUnavailable: downloads.loadErrorMessage != nil
            )
        }
    }

    private var playbackSection: some View {
        Section {
            playbackSetting(
                title: "Streaming Quality",
                helpTitle: "About Streaming Quality",
                helpText: "Maximum lets compatible files play at original quality. Lower settings cap the streaming bitrate for constrained networks."
            ) {
                qualityPicker
            }
            Toggle("Auto-Play Next Episode", isOn: $autoPlayNextEpisode)
                .gusSwitchTint()
            PromoPlaybackToggles(session: session)
                .id(session.lease)
                .gusSwitchTint()
            #if os(iOS)
                if siriAuthorization == .notDetermined {
                    Button("Enable Siri Playback") {
                        INPreferences.requestSiriAuthorization { status in
                            Task { @MainActor in siriAuthorization = status }
                        }
                    }
                }
            #endif
            playbackSetting(
                title: "Remember Episode Tracks",
                compactTitle: "Remember Tracks",
                helpTitle: "About Remembering Episode Tracks",
                helpText: "Gus remembers the audio and subtitle choices you make for each series on this device and account. Other episodes use those choices when matching tracks are available. Turning this off clears your saved choices."
            ) {
                Toggle("Remember Episode Tracks for This Account", isOn: Binding(
                    get: { rememberPlaybackTracks },
                    set: { enabled in
                        rememberPlaybackTracks = enabled
                        PlaybackTrackMemory.shared.setEnabled(enabled, scope: session.references.scope)
                    }
                ))
                .gusSwitchTint()
                #if !os(tvOS)
                    .labelsHidden()
                #endif
                    .accessibilityIdentifier("Settings.rememberEpisodeTracks")
            }
        } header: {
            Text("Playback")
        }
    }

    private var siriSection: some View {
        Section {
            Toggle("Use Personal History for Suggestions", isOn: Binding(
                get: { session.systemSurfacePreferences.personalHistoryEnabled },
                set: { session.setPersonalHistoryEnabled($0) }
            ))
            #if os(iOS)
                Toggle("Show Titles on the Lock Screen", isOn: Binding(
                    get: { session.systemSurfacePreferences.showsLockScreenTitles },
                    set: { session.setShowsLockScreenTitles($0) }
                )).disabled(!session.systemSurfacePreferences.personalHistoryEnabled)
            #endif
            #if os(iOS) || os(visionOS)
                ShortcutsLink()
            #elseif os(macOS)
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            #endif
            #if os(iOS) && !GUS_SIRI_AI_PREVIEW
                if showLibrarySiriTip {
                    SiriTipView(intent: FindLibraryItemsIntent(), isVisible: $showLibrarySiriTip)
                }
            #endif
        } header: {
            Text("Siri and Shortcuts")
        } footer: {
            #if os(iOS)
                Text("Allow Gus to suggest recent media from this account on this device, show Next Up in widgets, and display download progress in Live Activities. System privacy settings also apply.")
            #elseif os(macOS) || os(visionOS)
                Text("Allow Gus to suggest recent media from this account on this device and show Next Up in widgets.")
            #else
                Text("Allow Gus to suggest recent media from this account on this device.")
            #endif
        }
    }

    private var syncSection: some View {
        Section("iCloud Sync") {
            #if os(iOS) || os(tvOS)
                ForYouSyncSetting()
            #endif
            SyncSettingRow(title: "Sync Gus Resume and Next Up", isOn: Binding(
                get: { videoPlaylists.syncEnabled },
                set: { videoPlaylists.syncEnabled = $0 }
            ), identifier: "Settings.resumeSync") {
                Text("Jellyfin stores playlists and collections. iCloud synchronizes Gus resume positions and Next Up state.")
                    .font(.caption)
                Text(videoPlaylists.syncStatus)
                    .accessibilityIdentifier("Settings.resumeSyncStatus")
            }
            if videoPlaylists.canRecoverDeviceChanges {
                if videoPlaylists.deviceRecoveryWasDeferred {
                    Text("Resume and Next Up changes are kept on this device.")
                } else {
                    Text("Resume and Next Up changes from this device are ready to sync.")
                    Button("Keep Changes on This Device") {
                        videoPlaylists.keepChangesOnDevice(scope: session.references.scope)
                    }
                }
                Button("Merge Changes into iCloud") {
                    videoPlaylists.mergeDeviceChanges(scope: session.references.scope)
                }
            }
        }
    }

    private var appearanceSection: some View {
        Section {
            #if !os(visionOS)
                Picker("Appearance", selection: $appearanceRawValue) {
                    ForEach(AppearanceSetting.allCases) { appearance in
                        Text(appearance.title).tag(appearance.rawValue)
                    }
                }
            #endif
            #if os(iOS)
                ThemeSettingsControls()
            #endif
            Toggle("Show Series Progress", isOn: $showSeriesProgress)
                .gusSwitchTint()
                .accessibilityIdentifier("Settings.seriesProgress")
            #if os(tvOS)
                .onChange(of: showSeriesProgress) { navigationState.home?.refreshTopShelf() }
            #endif
            NavigationLink(value: GusRoute.screen(.navigationSettings)) {
                Label("Navigation", systemImage: "list.bullet")
            }
        } header: {
            Text("Appearance")
        } footer: {
            #if !os(visionOS)
                Text("System follows your device's light and dark setting. Navigation customizes which sections appear in the main menu.")
            #endif
        }
    }

    private var restrictionsSection: some View {
        Section {
            Picker("Limit Content Ratings", selection: Binding(get: { contentPolicy.limit }, set: { manualLimit = $0 })) {
                ForEach(ContentRatingGate.Limit.allCases.filter { ($0.maximumRank ?? Int.max) <= (contentPolicy.ageCeiling.maximumRank ?? Int.max) }) { limit in
                    Text(limit.title).tag(limit)
                }
            }
            if contentPolicy.limit != .off {
                Toggle("Hide Unrated Media", isOn: Binding(get: { contentPolicy.hideUnrated }, set: { hideUnratedContent = $0 }))
                    .gusSwitchTint()
                    .disabled(contentPolicy.ageCeiling != .off)
            }
            if contentPolicy.ageCeiling != .off {
                LabeledContent("Shared Age Range Limit", value: contentPolicy.ageCeiling.title)
            }
            #if canImport(DeclaredAgeRange) && (os(iOS) || os(macOS))
                AgeRangeDefaultsButton()
            #endif
        } header: {
            Text("Content Restrictions")
        } footer: {
            Text("Hides and gates media rated above the limit. Pair with Jellyfin user permissions and Apple Screen Time for enforced parental controls.")
        }
    }

    private var qualityOptions: some View {
        ForEach(PlaybackQuality.allCases) { quality in
            Text(quality.title).tag(quality.rawValue)
        }
    }

    @ViewBuilder
    private var qualityPicker: some View {
        #if os(tvOS)
            Picker("Streaming Quality", selection: $playbackQualityRawValue) { qualityOptions }
        #else
            let quality = PlaybackQuality(rawValue: playbackQualityRawValue) ?? .maximum
            #if os(iOS)
                Picker(selection: $playbackQualityRawValue) {
                    qualityOptions
                } label: {
                    Text("Streaming Quality")
                } currentValueLabel: {
                    Text(quality.compactTitle)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityValue(quality.title)
                .accessibilityIdentifier("Settings.streamingQuality")
            #else
                Menu {
                    Picker("Streaming Quality", selection: $playbackQualityRawValue) { qualityOptions }
                        .pickerStyle(.inline)
                } label: {
                    Text(quality.compactTitle)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .accessibilityLabel("Streaming Quality")
                .accessibilityValue(quality.title)
                .accessibilityIdentifier("Settings.streamingQuality")
            #endif
        #endif
    }

    @ViewBuilder
    private func playbackSetting<Control: View>(
        title: LocalizedStringKey,
        compactTitle: LocalizedStringKey? = nil,
        helpTitle: LocalizedStringKey,
        helpText: LocalizedStringKey,
        @ViewBuilder control: () -> Control
    ) -> some View {
        #if os(tvOS)
            // The television Form focuses each cell as one remote action.
            control()
            PlaybackHelpButton(title: helpTitle, message: helpText)
        #else
            let help = PlaybackHelpButton(title: helpTitle, message: helpText)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(title).fixedSize().accessibilityHidden(true)
                    help
                    Spacer(minLength: 4)
                    control().fixedSize()
                }
                if let compactTitle {
                    HStack(spacing: 0) {
                        Text(compactTitle).fixedSize().accessibilityHidden(true)
                        help
                        Spacer(minLength: 4)
                        control().fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                    HStack(spacing: 0) {
                        Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                        help
                    }
                    control()
                }
            }
            .accessibilityElement(children: .contain)
        #endif
    }

    @ViewBuilder
    private func storedUserRow(_ user: StoredUser, server: ServerConnection) -> some View {
        let isActiveUser = session.user.id == user.id && session.user.serverID == user.serverID

        HStack {
            Label {
                VStack(alignment: .leading, spacing: ContentSpacing.caption) {
                    Text(user.name)
                    Text(server.url.host() ?? server.url.absoluteString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: isActiveUser ? "checkmark.circle.fill" : "person.circle")
            }

            Spacer()

            if isActiveUser {
                Text("Active")
                    .foregroundStyle(.secondary)
            } else if appModel.hasStoredToken(for: user) {
                Button("Switch") {
                    Task { await switchToStoredUser(user) }
                }
            } else {
                Button("Sign In Again") {
                    reauthenticationServer = server
                }
            }
        }
    }

    private func switchToStoredUser(_ user: StoredUser) async {
        do {
            try await appModel.switchToStoredUser(user)
        } catch {
            switchErrorMessage = error.localizedDescription
        }
    }
}

/// Settings categories, in the order the TV lists them.
enum TVSettingsCategory: String, CaseIterable, Identifiable {
    case account, playback, appearance, restrictions, siri, sync, integrations, developer, about

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .account: String(localized: "Account")
        case .playback: String(localized: "Playback")
        case .appearance: String(localized: "Appearance")
        case .restrictions: String(localized: "Content Restrictions")
        case .siri: String(localized: "Siri and Shortcuts")
        case .sync: String(localized: "iCloud Sync")
        case .integrations: String(localized: "Integrations")
        case .developer: String(localized: "Developer")
        case .about: String(localized: "About")
        }
    }

    var systemImage: String {
        switch self {
        case .account: "person.crop.circle"
        case .playback: "play.rectangle"
        case .appearance: "paintbrush"
        case .restrictions: "hand.raised"
        case .siri: "mic"
        case .sync: "icloud"
        case .integrations: "puzzlepiece.extension"
        case .developer: "hammer"
        case .about: "info.circle"
        }
    }
}

#if os(tvOS)
    /// The leading list of the TV Settings split view. Focusing a category shows
    /// its settings on the right, so a swipe right reaches them directly.
    private struct TVSettingsCategoryList: View {
        @Binding var selection: TVSettingsCategory
        @FocusState private var focused: TVSettingsCategory?

        var body: some View {
            List {
                ForEach(TVSettingsCategory.allCases) { category in
                    Button {
                        selection = category
                    } label: {
                        HStack {
                            Label(category.title, systemImage: category.systemImage)
                            Spacer(minLength: 0)
                            if category == selection {
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .focused($focused, equals: category)
                    .accessibilityAddTraits(category == selection ? .isSelected : [])
                    .accessibilityIdentifier("Settings.category." + category.rawValue)
                }
            }
            .focusSection()
            .onChange(of: focused) { _, category in
                if let category {
                    selection = category
                }
            }
        }
    }
#endif

private extension View {
    @ViewBuilder
    func settingsFormStyle() -> some View {
        #if os(visionOS)
            formStyle(.automatic).visionReadingWidth()
        #elseif os(iOS)
            formStyle(.grouped)
                .frame(maxWidth: DeviceIdentity.usesIPadPresentation ? 760 : .infinity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #else
            formStyle(.grouped)
        #endif
    }
}

private struct PlaybackHelpButton: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @State private var showingHelp = false

    var body: some View {
        Button { showingHelp = true } label: {
            Label(title, systemImage: "info.circle")
            #if os(tvOS)
                .labelStyle(.titleAndIcon)
            #else
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
            #endif
                .contentShape(Rectangle())
        }
        #if os(tvOS)
        .alert(title, isPresented: $showingHelp) {
            Button("OK") {}
        } message: {
            Text(message)
        }
        #else
        .buttonStyle(.borderless)
        .popover(isPresented: $showingHelp) {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 280, maxWidth: 340, alignment: .leading)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
        #endif
    }
}

private struct DownloadsSettingsSection: View {
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
        @Environment(AppNavigationModel.self) private var navigation
    #endif
    let byteCount: Int64
    let isUnavailable: Bool

    private var formattedByteCount: String {
        isUnavailable ? String(localized: "Unavailable") : ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }

    var body: some View {
        Section {
            #if os(macOS)
                Button {
                    navigation.open(.downloaded)
                    openWindow(id: GusApp.browsingWindowID)
                } label: {
                    LabeledContent("Downloaded Media", value: formattedByteCount)
                }
            #else
                NavigationLink(value: GusRoute.screen(.downloads)) {
                    LabeledContent("Downloaded Media", value: formattedByteCount)
                }
            #endif
        } header: {
            Text("Downloads")
        } footer: {
            Text("Downloads are available on iOS, iPadOS, macOS, and visionOS. tvOS is excluded because its app storage is system-purgeable.")
        }
    }
}

#if os(macOS)
    @MainActor @Observable
    final class MacSignOutRequest {
        struct Target {
            let lease: SessionLease
            let accountName: String
        }

        var target: Target?

        func request(for session: SessionStore) {
            guard session.isActive else { return }
            target = Target(lease: session.lease, accountName: session.user.name)
        }

        func confirm(_ target: Target, app: AppModel) async {
            guard app.currentSession?.lease == target.lease else { return }
            await app.signOut()
        }
    }

    struct MacSettingsRoot: View {
        @Environment(AppModel.self) private var app
        @Environment(MacSignOutRequest.self) private var signOut
        @AppStorage(AppearanceSetting.defaultsKey) private var appearance = AppearanceSetting.system.rawValue

        var body: some View {
            Group {
                if let session = app.currentSession {
                    MacAccountSettings(session: session)
                        .id(session.lease)
                } else {
                    Form {
                        Picker("Appearance", selection: $appearance) {
                            ForEach(AppearanceSetting.allCases) { value in
                                Text(value.title).tag(value.rawValue)
                            }
                        }
                        Section("About") {
                            LabeledContent("Version", value: DeviceIdentity.appVersion)
                            LabeledContent("Client", value: DeviceIdentity.clientName)
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .frame(minWidth: 530, idealWidth: 620, minHeight: 400, idealHeight: 680)
            .alert("Sign Out?", isPresented: Binding(get: { signOut.target != nil }, set: {
                if !$0 {
                    signOut.target = nil
                }
            }), presenting: signOut.target) { target in
                Button("Sign Out", role: .destructive) { Task { await signOut.confirm(target, app: app) } }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("Sign out of \(target.accountName)? Downloads and saved playback progress for this account will be removed from this Mac.")
            }
        }
    }

    private struct MacAccountSettings: View {
        let session: SessionStore
        @State private var navigation: RootNavigationState

        init(session: SessionStore) {
            self.session = session
            _navigation = State(initialValue: RootNavigationState(searchHistory: session.searchHistory))
        }

        var body: some View {
            NavigationStack {
                SettingsView().gusItemDestinations()
            }
            .sheet(isPresented: Bindable(navigation).isProfilePresented) {
                NavigationStack { UserProfileView() }
            }
            .environment(navigation)
            .environment(session)
            .environment(session.seerr)
            .gusArtworkTransport(session.artworkTransport)
        }
    }
#endif
