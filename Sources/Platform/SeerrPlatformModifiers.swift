import SwiftUI

extension View {
    @ViewBuilder func gusSeerrHideButtonStyle() -> some View {
        #if os(macOS)
            buttonStyle(.link)
        #elseif os(visionOS)
            buttonStyle(.borderless).controlSize(.regular)
        #else
            self
        #endif
    }

    @ViewBuilder func gusSeerrConnectionSheetSizing() -> some View {
        #if os(macOS)
            // The scrollable setup pages have no intrinsic height for a fitted sheet.
            frame(minWidth: 400, idealWidth: 480, minHeight: 360, idealHeight: 520)
                .presentationSizing(.fitted)
        #elseif os(visionOS)
            frame(idealWidth: 520, idealHeight: 360)
                .presentationSizing(.fitted)
        #else
            self
        #endif
    }

    @ViewBuilder func gusSeerrSetupTitle() -> some View {
        #if os(iOS)
            if DeviceIdentity.usesIPadPresentation {
                navigationBarTitleDisplayMode(.inline)
            } else {
                self
            }
        #else
            self
        #endif
    }

    @ViewBuilder func gusSeerrSetupHeading() -> some View {
        #if os(iOS)
            if DeviceIdentity.usesIPadPresentation {
                frame(maxWidth: .infinity).multilineTextAlignment(.center)
            } else {
                self
            }
        #else
            self
        #endif
    }

    /// Native large buttons add their own vertical insets around the label.
    @ViewBuilder func gusSeerrActionLabelSizing() -> some View {
        #if os(iOS)
            frame(minHeight: DeviceIdentity.usesIPadPresentation ? 26 : 44)
        #else
            frame(minHeight: 44)
        #endif
    }

    @ViewBuilder func seerrSetupKeyboardDismissal() -> some View {
        #if os(visionOS)
            self
        #else
            scrollDismissesKeyboard(.interactively)
        #endif
    }

    @ViewBuilder func seerrSetupFieldStyle() -> some View {
        #if os(iOS)
            if DeviceIdentity.usesIPadPresentation {
                textFieldStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 15)
                    .frame(minHeight: 50)
                    .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 16))
            } else {
                textFieldStyle(.roundedBorder)
            }
        #elseif os(tvOS)
            self
        #else
            textFieldStyle(.roundedBorder)
        #endif
    }

    @ViewBuilder func seerrHiddenRowSeparator() -> some View {
        #if os(tvOS)
            self
        #else
            listRowSeparator(.hidden)
        #endif
    }

    @ViewBuilder func seerrFormStyle() -> some View {
        #if os(visionOS)
            formStyle(.automatic)
        #else
            formStyle(.grouped)
        #endif
    }
}

extension ToolbarItemPlacement {
    static var seerrSecondaryAction: ToolbarItemPlacement {
        #if os(tvOS)
            .automatic
        #else
            .secondaryAction
        #endif
    }
}

/// Keep the established phone and other-platform heading alignment.
@MainActor
extension HorizontalAlignment {
    static var gusSeerrSetupHeading: HorizontalAlignment {
        #if os(iOS)
            DeviceIdentity.usesIPadPresentation ? .center : .leading
        #else
            .leading
        #endif
    }
}

extension View {
    @ViewBuilder func gusSeerrSearch(text: Binding<String>, isPresented: Binding<Bool>, isFocused: FocusState<Bool>.Binding, enabledOnTV: Bool, suggestions: [String], suggestionsInResults: Bool) -> some View {
        #if os(tvOS)
            if enabledOnTV {
                gusTVSearchCompletions(suggestions, inResults: suggestionsInResults) { text.wrappedValue = $0 }
                    .searchable(text: text, prompt: Text("Search Seerr"))
            } else {
                self
            }
        #else
            gusSearchable(text: text, isPresented: isPresented, isFocused: isFocused, prompt: Text("Search Discover"))
                .searchSuggestions {
                    ForEach(suggestions, id: \.self) { value in
                        Text(verbatim: value)
                            .accessibilityIdentifier("Seerr.suggestion." + value)
                            .searchCompletion(value)
                    }
                }
        #endif
    }

    @ViewBuilder func gusTVRequestReview(title: SeerrTitle) -> some View {
        #if os(tvOS)
            HStack(alignment: .center, spacing: 80) {
                VStack(alignment: .leading, spacing: 24) {
                    SeerrArtworkView(path: title.posterPath).frame(width: 240)
                    Text(title.displayTitle).font(.title.bold())
                    Text(title.seerrIdentityDescription).foregroundStyle(.secondary)
                    Text("Seerr").font(.headline).foregroundStyle(.secondary)
                }.frame(width: 500, alignment: .leading)
                self.frame(maxWidth: 1000)
            }
            .padding(64).frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVRequestArtwork() -> some View {
        #if os(tvOS)
            frame(width: 160)
        #else
            frame(width: 64)
        #endif
    }
}
