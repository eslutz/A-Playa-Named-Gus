import JellyfinAPI
import SwiftUI

/// Session status glance (feature 1 of the brief) plus sign-out: active server,
/// signed-in user, and a live connection check.
struct WatchSettingsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(SessionStore.self) private var session

    @State private var connectionState: ConnectionState = .checking
    @AppStorage(MediaItem.seriesProgressKey) private var showSeriesProgress = false
    @State private var rememberPlaybackTracks = false
    @State private var promoAvailability = PromoPlaybackAvailability()

    private enum ConnectionState {
        case checking
        case online
        case offline
    }

    var body: some View {
        List {
            Section("Session") {
                LabeledContent("Server", value: session.server.name)
                LabeledContent("User", value: session.user.name)
                HStack {
                    Text("Connection")
                    Spacer()
                    switch connectionState {
                    case .checking:
                        ProgressView()
                    case .online:
                        Label("Online", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green) // watchOS has no UIColor.systemGreen; .green is the platform-correct semantic color
                            .labelStyle(.titleAndIcon)
                    case .offline:
                        Label("Offline", systemImage: "wifi.slash")
                            .foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                    }
                }
            }

            Section("Siri and Shortcuts") {
                Toggle("Use Personal History for Suggestions", isOn: Binding(
                    get: { session.systemSurfacePreferences.personalHistoryEnabled },
                    set: { session.setPersonalHistoryEnabled($0) }
                ))
                Toggle("Show Titles on the Watch Face", isOn: Binding(
                    get: { session.systemSurfacePreferences.showsLockScreenTitles },
                    set: { session.setShowsLockScreenTitles($0) }
                )).disabled(!session.systemSurfacePreferences.personalHistoryEnabled)
            }

            Section("Appearance") {
                Toggle("Show Series Progress", isOn: $showSeriesProgress)
            }

            Section {
                PromoPlaybackToggles(session: session, availability: promoAvailability)
                    .id(session.lease)
                Toggle("Remember Episode Tracks for This Account", isOn: $rememberPlaybackTracks)
                    .onChange(of: rememberPlaybackTracks) { _, enabled in
                        PlaybackTrackMemory.shared.setEnabled(enabled, scope: session.references.scope)
                    }
            } header: {
                Text("Playback")
            } footer: {
                Text("Saved on this Apple Watch for this Jellyfin account. Choices apply to later episodes in the same series.")
            }

            Section {
                Button("Sign Out", role: .destructive) {
                    Task { await appModel.signOut() }
                }
            }

            if #available(watchOS 27, *) {
                IntelligenceSettingsSection()
            }

            Section("About") {
                LabeledContent("Version", value: DeviceIdentity.appVersion)
            }
        }
        .task(id: promoAvailability.checkID(for: session)) {
            await promoAvailability.check(in: session)
        }
        .onDisappear { promoAvailability.reset() }
        .navigationTitle("Settings")
        .task {
            rememberPlaybackTracks = PlaybackTrackMemory.shared.isEnabled(scope: session.references.scope)
            await checkConnection()
        }
    }

    private func checkConnection() async {
        connectionState = .checking
        do {
            _ = try await session.client.send(Paths.getPublicSystemInfo)
            connectionState = .online
        } catch {
            connectionState = .offline
        }
    }
}
