import SwiftUI

enum LiveTVEnd: Hashable {
    case first, last

    var opposite: Self {
        self == .first ? .last : .first
    }
}

/// Only a drag that starts at rest on an edge can wrap. Rubber banding
/// during deceleration or while arriving at the edge must never arm it.
struct LiveTVPull {
    private var origin: LiveTVEnd?
    private var distance: CGFloat = 0

    mutating func begin(y: CGFloat, limit: CGFloat, count: Int) {
        distance = 0
        origin = nil
        guard count > 1, limit > 2 else { return }
        if abs(y) <= 1 {
            origin = .first
        }
        if abs(y - limit) <= 1 {
            origin = .last
        }
    }

    mutating func move(y: CGFloat, limit: CGFloat, horizontal: CGFloat) {
        guard let origin else { return }
        let pull = origin == .first ? -y : y - limit
        if pull < distance - 3 || abs(horizontal) > max(10, pull) {
            self.origin = nil
        } else {
            distance = max(distance, pull)
        }
    }

    mutating func release() -> LiveTVEnd? {
        defer { self = Self() }
        return distance >= 44 ? origin?.opposite : nil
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
    @State private var pull = LiveTVPull()
    @State private var startX: CGFloat = 0
    @State private var idle = true
    @State private var pending: LiveTVEnd?
    @State private var anchor: String?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { old, new in
                geometry = new
                if old.containerSize != new.containerSize || old.contentInsets != new.contentInsets {
                    cancel()
                }
                pull.move(y: new.liveY, limit: new.liveLimit, horizontal: new.liveX - startX)
            }
            .onScrollPhaseChange { previous, phase, context in
                let metrics = context.geometry
                if phase == .tracking || (phase == .interacting && previous == .idle) {
                    pending = nil
                    pull = LiveTVPull()
                    if idle, enabled, jump == nil {
                        startX = metrics.liveX
                        pull.begin(y: metrics.liveY, limit: metrics.liveLimit, count: ids.count)
                    }
                }
                if previous == .interacting {
                    pending = pull.release()
                }
                idle = phase == .idle
                if idle {
                    pull = LiveTVPull()
                    if let pending {
                        jump = pending
                    }
                    pending = nil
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
                idle = true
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
        #if os(tvOS)
            .modifier(TVGuideSwiftUIPaging(isEnabled: enabled, preservesHorizontalPosition: timeline, position: $position, jump: $jump))
        #elseif os(macOS)
            .background(LiveTVWheel { direction in
                guard enabled, idle, ids.count > 1, let geometry, geometry.liveLimit > 2 else { return false }
                let atEdge = direction == .first ? geometry.liveY <= 1 : geometry.liveY >= geometry.liveLimit - 1
                if atEdge {
                    jump = direction.opposite
                }
                return atEdge
            })
        #endif
    }

    private func cancel() {
        pull = LiveTVPull()
        pending = nil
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
    #if os(tvOS)
        @FocusState private var boundary: LiveTVEnd?
    #endif

    func body(content: Content) -> some View {
        content
            .liveTVJumpActions($jump)
        #if os(macOS)
            .onKeyPress(keys: [.upArrow, .downArrow], phases: .down) { key in
                key.key == .upArrow ? move(.first, allowed: first) : move(.last, allowed: last)
            }
        #elseif os(tvOS)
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
        #endif
    }

    #if os(macOS)
        private func move(_ end: LiveTVEnd, allowed: Bool) -> KeyPress.Result {
            guard allowed, first != last else { return .ignored }
            if jump == nil {
                jump = end.opposite
            }
            return .handled
        }
    #elseif os(tvOS)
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
    #endif
}
