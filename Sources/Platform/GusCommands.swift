#if !os(tvOS)
    import SwiftUI

    /// Native menu-bar commands and keyboard shortcuts for fixed app destinations.
    @MainActor
    struct GusCommands: Commands {
        let appModel: AppModel
        @FocusedValue(RootNavigationState.self) private var searchNavigation
        #if os(macOS)
            @Environment(\.openSettings) private var openSettings
            let signOutRequest: MacSignOutRequest
        #endif

        var body: some Commands {
            #if !os(iOS)
                CommandGroup(replacing: .newItem) {}
            #endif

            CommandMenu("Navigate") {
                Button {
                    searchNavigation?.adopt(.home)
                } label: {
                    Label("Home", systemImage: "house")
                }
                .gusKeyboardShortcut("1", modifiers: .command)
                .disabled(searchNavigation == nil)

                Button {
                    searchNavigation?.focusSearch()
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .gusKeyboardShortcut("f", modifiers: .command)
                .disabled(searchNavigation == nil)

                #if !os(macOS)
                    Button {
                        searchNavigation?.adopt(.settings)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .gusKeyboardShortcut("3", modifiers: .command)
                    .disabled(searchNavigation == nil)
                #endif
            }

            CommandMenu("Account") {
                Button(role: .destructive) {
                    #if os(macOS)
                        if let session = appModel.currentSession {
                            signOutRequest.request(for: session)
                            openSettings()
                        }
                    #else
                        Task { await appModel.signOut() }
                    #endif
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .disabled(appModel.currentSession == nil)
            }
        }
    }
#endif
