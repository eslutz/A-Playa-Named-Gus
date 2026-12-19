import SwiftUI

#if os(visionOS)
    /// Keeps short sets of choices at their intrinsic width and gives longer labels room in a menu.
    struct VisionSectionPickerStyle: ViewModifier {
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        func body(content: Content) -> some View {
            if dynamicTypeSize.isAccessibilitySize {
                content.pickerStyle(.menu)
            } else {
                ViewThatFits(in: .horizontal) {
                    content.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                    content.pickerStyle(.menu)
                }
            }
        }
    }
#endif

#if os(visionOS)
    private struct VisionLandscapeButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .contentShape([.interaction, .hoverEffect, .contextMenuPreview], .rect(cornerRadius: 14))
                .hoverEffect(.highlight)
                .opacity(configuration.isPressed ? 0.85 : 1)
        }
    }
#endif

extension View {
    @ViewBuilder func landscapeNavigationStyle() -> some View {
        #if os(visionOS)
            buttonStyle(VisionLandscapeButtonStyle())
        #else
            posterNavigationStyle()
        #endif
    }

    @ViewBuilder func visionReadingWidth() -> some View {
        #if os(visionOS)
            frame(maxWidth: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #else
            self
        #endif
    }
}

extension Scene {
    /// Menu-bar commands where SwiftUI exposes them; no-op on tvOS.
    @SceneBuilder
    func gusCommands(appModel: AppModel) -> some Scene {
        #if os(tvOS) || os(macOS)
            self
        #else
            commands {
                GusCommands(appModel: appModel)
            }
        #endif
    }
}

/// The handful of cross-platform UI tweaks. Keeping them in one place means feature views
/// stay free of `#if os(...)` noise and read like ordinary SwiftUI.
extension View {
    /// Platform-appropriate hover/focus affordance for poster artwork.
    ///
    /// - iOS: `.lift` per HIG guidance for tappable content tiles.
    /// - visionOS: a hover shape matched to the rounded artwork.
    /// - tvOS: the system highlight (lift, specular, gimbal) on the artwork alone,
    ///   so the caption below stays unboxed, as in the TV app. Pair with
    ///   `posterNavigationStyle()`, whose borderless button drives the effect.
    /// - macOS: no-op; cursor change is sufficient.
    @ViewBuilder
    /// - Parameter isEnabled: tvOS only; pass `false` when an enclosing focusable
    ///   view already draws the highlight.
    func posterHoverEffect(cornerRadius: CGFloat = 12, isEnabled: Bool = true) -> some View {
        #if os(visionOS)
            visionHoverEffect(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        #elseif os(iOS)
            hoverEffect(.lift)
        #elseif os(tvOS)
            contentShape(.hoverEffect, RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .hoverEffect(.highlight, isEnabled: isEnabled)
        #else
            self
        #endif
    }

    /// Matches visionOS hover hit-testing to the visible rounded rectangle, avoiding the
    /// oversized default focus plate on poster and form rows. No-op elsewhere.
    @ViewBuilder
    func visionHoverEffect(cornerRadius: CGFloat) -> some View {
        #if os(visionOS)
            buttonBorderShape(.roundedRectangle(radius: cornerRadius))
        #else
            self
        #endif
    }

    /// Content hover shape matching the Swiftfin visionOS PR behavior for poster-like tiles.
    @ViewBuilder
    func visionHoverEffect<S: InsettableShape>(_ shape: S) -> some View {
        #if os(visionOS)
            contentShape(.hoverEffect, shape)
                .hoverEffect()
        #else
            self
        #endif
    }

    /// TV lockups use the borderless style: the artwork carries the focus highlight
    /// (see `posterHoverEffect()`) and the caption stays below it without a platter.
    @ViewBuilder
    func posterNavigationStyle() -> some View {
        #if os(tvOS)
            buttonStyle(.borderless)
        #else
            buttonStyle(.plain)
        #endif
    }

    /// Groups related focusable controls on tvOS; no-op elsewhere.
    @ViewBuilder
    func tvFocusSection() -> some View {
        #if os(tvOS)
            focusSection()
        #else
            self
        #endif
    }

    /// Keyboard shortcuts are unavailable on tvOS; keep feature views platform-neutral.
    @ViewBuilder
    func gusKeyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        #if os(tvOS)
            self
        #else
            keyboardShortcut(key, modifiers: modifiers)
        #endif
    }

    /// Default action shortcut on keyboard platforms; no-op on tvOS.
    @ViewBuilder
    func gusDefaultActionShortcut() -> some View {
        #if os(tvOS)
            self
        #else
            keyboardShortcut(.defaultAction)
        #endif
    }

    /// Native searchable UI, avoiding presentation/focus overloads that tvOS doesn't expose.
    @ViewBuilder
    func gusSearchable(
        text: Binding<String>,
        isPresented: Binding<Bool>,
        isFocused: FocusState<Bool>.Binding,
        prompt: Text
    ) -> some View {
        #if os(tvOS)
            searchable(text: text, prompt: prompt)
        #else
            searchable(text: text, isPresented: isPresented, prompt: prompt)
                .searchFocused(isFocused)
            #if os(iOS)
                .modifier(CompactHeightSearchPlacement())
            #endif
        #endif
    }

    #if os(tvOS)
        func gusTVSearchCompletions(_ values: [String], inResults: Bool, select: @escaping @MainActor (String) -> Void) -> some View {
            modifier(TVSearchCompletionScope(values: Array(values.prefix(3)), inResults: inResults, select: select))
        }
    #endif

    /// Account identifiers must preserve the typed case on software keyboards.
    @ViewBuilder
    func gusAccountNameInput() -> some View {
        #if os(iOS)
            textInputAutocapitalization(.never)
        #else
            self
        #endif
    }

    /// URL-entry conveniences (no autocorrect/autocapitalization, URL keyboard) where
    /// the platform supports them.
    @ViewBuilder
    func urlFieldStyle() -> some View {
        #if os(iOS) || os(visionOS)
            keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        #else
            autocorrectionDisabled()
        #endif
    }
}

/// Poster grid columns, tuned per platform/idiom.
enum PosterGrid {
    /// tvOS uses the HIG's fixed six-column grid (260 pt at 40 pt gaps across the
    /// 1760 pt safe width) so every row lines up; other platforms adapt to width.
    static var columns: [GridItem] {
        #if os(tvOS)
            return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: 6)
        #else
            return [GridItem(.adaptive(minimum: minimumItemWidth, maximum: maximumItemWidth), spacing: spacing)]
        #endif
    }

    /// Wide (16:9) tiles such as library covers: the HIG's four-column TV grid.
    static var landscapeColumns: [GridItem] {
        #if os(tvOS)
            return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: 4)
        #else
            return columns
        #endif
    }

    /// Space between rows. On tvOS it leaves room for the focused artwork to lift
    /// and its caption to move down without touching the next row.
    static var rowSpacing: CGFloat {
        #if os(tvOS)
            return 72
        #else
            return spacing
        #endif
    }

    static var minimumItemWidth: CGFloat {
        #if os(tvOS)
            return 220
        #elseif os(macOS)
            return 160
        #elseif os(visionOS)
            return 180
        #else
            return 140
        #endif
    }

    static var maximumItemWidth: CGFloat {
        #if os(tvOS)
            return 260
        #elseif os(macOS)
            return 220
        #elseif os(visionOS)
            return 240
        #else
            return 220
        #endif
    }

    static var spacing: CGFloat {
        #if os(tvOS)
            return 40
        #elseif os(visionOS)
            return 28
        #elseif os(iOS)
            return ContentSpacing.card
        #else
            return 20
        #endif
    }
}

/// Keep icon actions compact while allowing larger spatial and television controls.
enum DetailActionMetrics {
    static let minimumLabelHeight: CGFloat = 44

    static var maximumSecondaryRowWidth: CGFloat {
        #if os(tvOS)
            // TV's native bordered labels include room for focused captions.
            return 800
        #elseif os(visionOS)
            return .infinity
        #else
            return maximumRowWidth
        #endif
    }

    static var maximumRowWidth: CGFloat {
        #if os(macOS)
            return 280
        #elseif os(tvOS)
            return 528
        #else
            return 320
        #endif
    }
}

struct DownloadsSearchField: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    var isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        #if os(iOS)
            if !DeviceIdentity.usesIPadPresentation {
                // The automatic bottom toolbar can overlap the tab bar on iOS 27.2.
                content.searchable(text: $text, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search Downloads"))
                    .searchFocused(isFocused)
                    .submitScope()
            } else {
                searchableContent(content)
            }
        #else
            searchableContent(content)
        #endif
    }

    private func searchableContent(_ content: Content) -> some View {
        content.gusSearchable(text: $text, isPresented: $isPresented, isFocused: isFocused, prompt: Text("Search Downloads")).submitScope()
    }
}

#if os(iOS)
    /// Keep search out of short landscape content while retaining native search behavior.
    private struct CompactHeightSearchPlacement: ViewModifier {
        @Environment(\.verticalSizeClass) private var heightClass

        func body(content: Content) -> some View {
            content.toolbar {
                if heightClass == .compact {
                    DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                }
            }
        }
    }
#endif

#if os(tvOS)
    private struct TVSearchCompletionContext {
        let values: [String]
        let scope: Namespace.ID
        let select: @MainActor (String) -> Void
    }

    private extension EnvironmentValues {
        @Entry var tvSearchCompletionContext: TVSearchCompletionContext?
    }

    private struct TVSearchCompletionScope: ViewModifier {
        @Namespace private var scope
        let values: [String]
        let inResults: Bool
        let select: @MainActor (String) -> Void

        func body(content: Content) -> some View {
            content.safeAreaInset(edge: .top, spacing: 0) {
                if !inResults {
                    TVSearchCompletionRows()
                }
            }
            .environment(\.tvSearchCompletionContext, TVSearchCompletionContext(values: values, scope: scope, select: select))
            .focusScope(scope)
        }
    }

    /// A full-width result is reachable from any column of the native TV keyboard.
    struct TVSearchCompletionRows: View {
        @Environment(\.tvSearchCompletionContext) private var context

        var body: some View {
            if let context, !context.values.isEmpty {
                VStack(spacing: 16) {
                    ForEach(context.values, id: \.self) { value in
                        Button { context.select(value) } label: {
                            Text(verbatim: value)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .prefersDefaultFocus(value == context.values.first, in: context.scope)
                        .accessibilityIdentifier("Search.completion." + value)
                    }
                }
                .padding(.horizontal).padding(.vertical, 16)
                .focusSection()
            }
        }
    }
#endif
