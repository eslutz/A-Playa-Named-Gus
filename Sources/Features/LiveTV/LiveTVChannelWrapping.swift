#if os(tvOS)
    import SwiftUI

    enum LiveTVEnd: Hashable {
        case first, last

        var opposite: Self {
            self == .first ? .last : .first
        }
    }

    extension LiveTVGuideProgram {
        static func nearest(to time: Date, in programs: [Self]) -> Self? {
            if let match = programs.first(where: { $0.start <= time && time < $0.end }) {
                return match
            }
            func distance(_ program: Self) -> TimeInterval {
                min(abs(program.start.timeIntervalSince(time)), abs(program.end.timeIntervalSince(time)))
            }
            return programs.min { distance($0) < distance($1) }
        }
    }

    private extension ScrollGeometry {
        var liveY: CGFloat {
            contentOffset.y + contentInsets.top
        }

        var liveX: CGFloat {
            max(0, contentOffset.x + contentInsets.leading)
        }

        var liveLimit: CGFloat {
            max(0, contentSize.height + contentInsets.top + contentInsets.bottom - containerSize.height)
        }
    }

    struct LiveTVChannelWrapping: ViewModifier {
        let ids: [String]
        @Binding var jump: LiveTVEnd?
        var timeline = false
        let enabled: Bool
        var focus: (LiveTVEnd) -> Void

        @State private var position = ScrollPosition(idType: String.self)
        @State private var geometry: ScrollGeometry?
        @State private var anchor: String?

        func body(content: Content) -> some View {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { old, new in
                    geometry = new
                    if old.containerSize != new.containerSize || old.contentInsets != new.contentInsets {
                        cancel()
                    }
                }
                .onChange(of: position.viewID(type: String.self)) { _, id in
                    if let id {
                        anchor = id
                    }
                }
                .onChange(of: ids) { _, updated in
                    cancel()
                    guard let anchor, let first = updated.first else { return }
                    let retained = updated.contains(anchor) ? anchor : first
                    self.anchor = retained
                    position.scrollTo(id: retained)
                }
                .onChange(of: enabled) { _, active in
                    if !active {
                        cancel()
                    }
                }
                .onDisappear {
                    cancel()
                }
                .task(id: jump) {
                    guard let jump else { return }
                    defer {
                        if !Task.isCancelled {
                            self.jump = nil
                        }
                    }
                    guard enabled, ids.count > 1, let initial = geometry else { return }
                    if timeline {
                        position.scrollTo(x: initial.liveX, y: jump == .first ? 0 : initial.liveLimit)
                    } else {
                        position.scrollTo(edge: jump == .first ? .top : .bottom)
                    }
                    // Wait for layout at the destination before requesting focus.
                    // Lazy stacks can refine their estimated height as rows appear.
                    for _ in 0 ..< 12 {
                        await Task.yield()
                        guard !Task.isCancelled, let current = geometry else { return }
                        let target: CGFloat = jump == .first ? 0 : current.liveLimit
                        if abs(current.liveY - target) <= 1 {
                            break
                        }
                        if timeline, current.liveLimit != initial.liveLimit {
                            position.scrollTo(x: initial.liveX, y: target)
                        }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                    guard !Task.isCancelled else { return }
                    anchor = jump == .first ? ids.first : ids.last
                    focus(jump)
                }
                .modifier(TVGuideSwiftUIPaging(isEnabled: enabled, preservesHorizontalPosition: timeline, position: $position, jump: $jump))
        }

        private func cancel() {
            jump = nil
        }
    }

    extension View {
        func liveTVJumpActions(_ jump: Binding<LiveTVEnd?>) -> some View {
            accessibilityAction(named: "Jump to First Channel") { jump.wrappedValue = .first }
                .accessibilityAction(named: "Jump to Last Channel") { jump.wrappedValue = .last }
        }
    }

    struct LiveTVRowNavigation: ViewModifier {
        let first: Bool
        let last: Bool
        @Binding var jump: LiveTVEnd?
        let isFocused: Bool
        @FocusState private var boundary: LiveTVEnd?

        func body(content: Content) -> some View {
            content
                .liveTVJumpActions($jump)
                .overlay(alignment: .top) {
                    if first {
                        edge(.first)
                    }
                }
                .overlay(alignment: .bottom) {
                    if last {
                        edge(.last)
                    }
                }
                .onChange(of: boundary) { _, end in
                    if let end {
                        jump = end.opposite
                    }
                }
        }

        /// Give the native directional focus engine a destination just beyond
        /// the outer button without intercepting horizontal navigation.
        private func edge(_ end: LiveTVEnd) -> some View {
            Color.clear
                .frame(height: 2)
                .offset(y: end == .first ? -2 : 2)
                .focusable(first != last && (isFocused || boundary == end))
                .focusEffectDisabled()
                .focused($boundary, equals: end)
                .accessibilityHidden(true)
        }
    }
#endif
