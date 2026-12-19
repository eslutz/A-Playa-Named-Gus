import SwiftUI
#if os(tvOS)
    import UIKit
#endif

/// Toolbar symbols remain native, with their full spoken names retained.
/// Other platforms keep the original Label presentation.
/// Set the accessible name on the enclosing Button or Menu as well: native
/// tvOS toolbar containers do not always promote a child image label.
struct GusToolbarLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let tvSystemImage: String?

    init(_ title: LocalizedStringKey, systemImage: String, tvSystemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.tvSystemImage = tvSystemImage
    }

    var body: some View {
        #if os(tvOS)
            Image(systemName: tvSystemImage ?? systemImage).accessibilityLabel(Text(title))
        #else
            Label(title, systemImage: systemImage)
        #endif
    }
}

extension View {
    @ViewBuilder func gusTVNativeControls() -> some View {
        #if os(tvOS)
            buttonStyle(.bordered).tint(nil)
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVRoundButtonShape() -> some View {
        #if os(tvOS)
            buttonBorderShape(.circle)
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVToolbarIcon() -> some View {
        #if os(tvOS)
            labelStyle(.iconOnly)
        #else
            self
        #endif
    }

    /// Keep TV presentation and focus divergence outside the shared feature views.
    @ViewBuilder func gusTVFocus(id: String, section: String, ids: [String], initial: Bool = false, item: MediaItem? = nil, entry: NextUpEntry? = nil, context: String? = nil) -> some View {
        #if os(tvOS)
            modifier(TVFocusModifier(id: id, section: section, ids: ids, initial: initial, item: item, entry: entry, context: context ?? section))
        #else
            self
        #endif
    }

    /// Each navigation stack and independent presentation owns its native defaults.
    @ViewBuilder func gusTVFocusScope() -> some View {
        #if os(tvOS)
            modifier(TVFocusScopeModifier())
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVBrowsingBackdrop() -> some View {
        #if os(tvOS)
            gusTVCanvas()
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVCanvas() -> some View {
        #if os(tvOS)
            modifier(TVOpaqueCanvas())
        #else
            self
        #endif
    }

    /// Read-only rails still need native focus targets so the remote can scroll to them.
    @ViewBuilder func gusTVFocusableInfo() -> some View {
        #if os(tvOS)
            accessibilityElement(children: .combine)
                .hoverEffect(.highlight)
                .focusable()
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVDetailCanvas() -> some View {
        #if os(tvOS)
            gusTVCanvas()
        #else
            self
        #endif
    }

    /// Browse pages ignore the horizontal safe area so rails can scroll to the
    /// screen edge; this inset restores the HIG's 80 pt side margin for content.
    @ViewBuilder func gusTVPagePadding() -> some View {
        #if os(tvOS)
            padding(.horizontal, TVLayoutMetrics.sideMargin).padding(.vertical, 32)
        #else
            gusPhonePagePadding()
        #endif
    }

    /// Vertical room for the focused artwork to lift; cards align with the heading.
    @ViewBuilder func gusTVRailPadding() -> some View {
        #if os(tvOS)
            padding(.vertical, 32)
        #else
            padding(.vertical, 4)
        #endif
    }

    @ViewBuilder func gusTVDetailTitle(showsNavigationBar: Bool = false) -> some View {
        #if os(tvOS)
            toolbar(showsNavigationBar ? .visible : .hidden, for: .navigationBar)
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVContentHeading(_ title: String) -> some View {
        #if os(tvOS)
            VStack(alignment: .leading, spacing: 32) {
                Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                self
            }
        #else
            self
        #endif
    }

    /// Captions sit below the artwork and step down while it is focused, so the
    /// lifted artwork never covers them.
    @ViewBuilder func gusTVCardCaption() -> some View {
        #if os(tvOS)
            modifier(TVFocusedCaption())
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVPosterTitle() -> some View {
        #if os(tvOS)
            lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        #else
            lineLimit(1)
        #endif
    }

    /// All platforms anchor progress to the artwork, never to variable-height captions.
    func gusTVArtworkStatus(item: MediaItem?, progressID: String = "") -> some View {
        modifier(ArtworkProgressModifier(item: item, progressID: progressID))
    }

    @ViewBuilder func gusTVBrowseViewport() -> some View {
        #if os(tvOS)
            ignoresSafeArea(.container, edges: .horizontal)
        #else
            self
        #endif
    }

    @ViewBuilder func gusTVRailViewport() -> some View {
        #if os(tvOS)
            scrollClipDisabled()
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
        #else
            self
        #endif
    }

    /// TV secondary actions are round icon buttons, as in the TV app; the title
    /// remains the spoken label.
    @ViewBuilder func gusDetailActionLabel() -> some View {
        #if os(tvOS)
            labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: TVLayoutMetrics.roundActionSize, height: TVLayoutMetrics.roundActionSize)
        #else
            labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: DetailActionMetrics.minimumLabelHeight)
        #endif
    }

    /// Share focus order across the primary action, common icons, overflow and synopsis.
    func gusTVDetailActionFocus(id: String, item: MediaItem, initial: Bool = false) -> some View {
        #if os(tvOS)
            modifier(TVDetailActionFocus(id: id, item: item, initial: initial))
        #else
            self
        #endif
    }
}

#if os(tvOS)
    private struct TVDetailActionsKey: EnvironmentKey {
        static let defaultValue = TVDetailActionOrder.ids
    }

    extension EnvironmentValues {
        var gusTVDetailActions: [String] {
            get { self[TVDetailActionsKey.self] }
            set { self[TVDetailActionsKey.self] = newValue }
        }
    }

    private struct TVDetailActionFocus: ViewModifier {
        @Environment(\.gusTVDetailActions) private var actions
        let id: String
        let item: MediaItem
        let initial: Bool

        func body(content: Content) -> some View {
            let ids = actions.contains(id) ? actions : actions + [id]
            content.gusTVFocus(id: id, section: "detail:" + ItemRef(item: item).id, ids: ids, initial: initial || ids.first == id, item: item)
        }
    }

    private struct TVFocusNamespaceKey: EnvironmentKey {
        static var defaultValue: Namespace.ID? {
            nil
        }
    }

    private extension EnvironmentValues {
        var gusTVFocusNamespace: Namespace.ID? {
            get { self[TVFocusNamespaceKey.self] }
            set { self[TVFocusNamespaceKey.self] = newValue }
        }
    }

    private struct TVFocusScopeModifier: ViewModifier {
        @Namespace private var namespace

        func body(content: Content) -> some View {
            content
                .focusScope(namespace)
                .environment(\.gusTVFocusNamespace, namespace)
        }
    }

    private struct TVFocusedMediaKey: FocusedValueKey { typealias Value = MediaItem }
    private struct TVFocusedEntryKey: FocusedValueKey { typealias Value = NextUpEntry }
    extension FocusedValues {
        var gusTVMedia: MediaItem? {
            get { self[TVFocusedMediaKey.self] }
            set { self[TVFocusedMediaKey.self] = newValue }
        }

        var gusTVEntry: NextUpEntry? {
            get { self[TVFocusedEntryKey.self] }
            set { self[TVFocusedEntryKey.self] = newValue }
        }
    }

    private struct TVFocusModifier: ViewModifier {
        @Environment(RootNavigationState.self) private var root
        @Environment(\.gusTVFocusNamespace) private var namespace
        @FocusState private var focused: Bool
        let id: String
        let section: String
        let ids: [String]
        let initial: Bool
        let item: MediaItem?
        let entry: NextUpEntry?
        let context: String

        func body(content: Content) -> some View {
            nativePreference(observedContent(content))
                .onChange(of: restorationRequest, initial: true) { _, request in
                    guard let request,
                          root.tvFocus.restorationRequest(context: context) == request,
                          prefersFocus else { return }
                    if focused {
                        // An unchanged binding will not emit another onChange.
                        rememberFocusedTarget()
                    } else {
                        // Native focus is verified separately from this request.
                        focused = true
                    }
                }
        }

        private var prefersFocus: Bool {
            root.tvFocus.restoredID(section: section, context: context, ids: ids, initial: initial) == id
        }

        private var restorationRequest: UUID? {
            prefersFocus ? root.tvFocus.restorationRequest(context: context) : nil
        }

        @ViewBuilder private func nativePreference<FocusContent: View>(_ content: FocusContent) -> some View {
            if let namespace {
                content
                    .prefersDefaultFocus(prefersFocus, in: namespace)
            } else {
                content
            }
        }

        private func observedContent(_ content: Content) -> some View {
            content
                .focused($focused)
                .focusedValue(\.gusTVMedia, item)
                .focusedValue(\.gusTVEntry, entry)
                .onChange(of: focused) { _, value in
                    guard value else { return }
                    rememberFocusedTarget()
                }
        }

        private func rememberFocusedTarget() {
            guard let index = ids.firstIndex(of: id) else { return }
            if root.tvFocus.remember(id: id, index: index, section: section, context: context, ids: ids) {
                root.scrollAnchors[section] = id
            }
        }
    }

#endif

#if os(tvOS)
    /// Layout values from the tvOS Human Interface Guidelines (Layout › tvOS).
    enum TVLayoutMetrics {
        static let sideMargin: CGFloat = 80
        static let captionFocusOffset: CGFloat = 16
        static let roundActionSize: CGFloat = 56

        /// Page canvas. Light uses a soft grey, because full white glares on a TV.
        static func canvas(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? .black : Color(white: 0.92)
        }
    }

    private struct TVFocusedCaption: ViewModifier {
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            // The caption moves into space it already reserves, so focus never
            // pushes it over the text that follows the card.
            content
                .offset(y: isFocused ? TVLayoutMetrics.captionFocusOffset : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isFocused)
                .padding(.bottom, TVLayoutMetrics.captionFocusOffset)
        }
    }

    private struct TVOpaqueCanvas: ViewModifier {
        @Environment(\.colorScheme) private var colorScheme

        func body(content: Content) -> some View {
            content.background {
                TVLayoutMetrics.canvas(for: colorScheme).ignoresSafeArea()
            }
        }
    }
#endif

@MainActor extension RootNavigationState {
    func restoreTVDetailFocus(item: MediaItem, openerID: String = TVDetailActionOrder.moreID) {
        #if os(tvOS)
            guard let index = TVDetailActionOrder.ids.firstIndex(of: openerID) else { return }
            let context = "detail:" + ItemRef(item: item).id
            tvFocus.requestRestoration(context: context, section: context, bookmark: TVFocusBookmark(id: openerID, index: index))
        #endif
    }
}

private struct ArtworkProgressModifier: ViewModifier {
    @AppStorage(MediaItem.seriesProgressKey) private var showSeriesProgress = false
    let item: MediaItem?
    let progressID: String

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let progress = item?.cardProgress(showSeriesProgress: showSeriesProgress) {
                ProgressView(value: progress)
                    .tint(.white)
                #if os(visionOS)
                    .progressViewStyle(.linear)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                #else
                    .padding(8)
                    .background(.black.opacity(0.65), in: Capsule())
                #endif
                    .padding(12)
                    .accessibilityLabel("Playback progress")
                    .accessibilityIdentifier(progressID)
            }
        }
    }
}

#if os(tvOS)
    enum TVPageDirection: CaseIterable {
        case up, down

        var step: Int {
            self == .up ? -1 : 1
        }

        var pressType: UIPress.PressType {
            self == .up ? .pageUp : .pageDown
        }
    }

    enum TVLiveChannelNavigation {
        static func adjacentChannel(
            to currentID: String, direction: TVPageDirection, in channels: [MediaItem],
            provider: MediaProviderKind, policy: ContentRatingGate.Policy
        ) -> MediaItem? {
            var seen = Set<String>()
            let eligible = channels.filter { channel in
                guard let id = channel.id, channel.type == .liveChannel, channel.providerKind == provider,
                      policy.admits(channel) else { return false }
                return seen.insert(id).inserted
            }
            guard let current = eligible.firstIndex(where: { $0.id == currentID }) else { return nil }
            let target = current - direction.step
            guard eligible.indices.contains(target) else { return nil }
            return eligible[target]
        }
    }

    final class TVPagePressRecognizer: UITapGestureRecognizer {
        let direction: TVPageDirection

        init(direction: TVPageDirection, target: Any, action: Selector) {
            self.direction = direction
            super.init(target: target, action: action)
            allowedPressTypes = [NSNumber(value: direction.pressType.rawValue)]
            allowedTouchTypes = []
        }
    }

    struct TVGuideSwiftUIPaging: ViewModifier {
        let isEnabled: Bool
        var preservesHorizontalPosition = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Binding var position: ScrollPosition
        @Binding var jump: LiveTVEnd?
        @State private var geometry: ScrollGeometry?

        func body(content: Content) -> some View {
            content
                .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                    self.geometry = geometry
                }
                .pageCommand(value: Binding(get: { 0 }, set: page), in: -1 ... 1)
        }

        private func page(_ direction: Int) {
            guard isEnabled, let geometry else { return }
            let insets = geometry.contentInsets
            let viewport = max(0, geometry.containerSize.height - insets.top - insets.bottom)
            let y = geometry.contentOffset.y + insets.top
            let lastPage = max(0, geometry.contentSize.height - viewport)
            let target = min(max(y + CGFloat(direction) * viewport, 0), lastPage)
            guard lastPage > 2, jump == nil else { return }
            if direction < 0, y <= 1 {
                jump = .last
                return
            }
            if direction > 0, y >= lastPage - 1 {
                jump = .first
                return
            }
            withAnimation(reduceMotion ? nil : .default) {
                if preservesHorizontalPosition {
                    position.scrollTo(x: max(0, geometry.contentOffset.x + insets.leading), y: target)
                } else {
                    position.scrollTo(y: target)
                }
            }
        }
    }
#endif
