#if os(macOS)
    import AppKit
    import SwiftUI

    /// Traditional wheel events have neither gesture phases nor elastic overscroll.
    /// Observe only the burst starting over this particular Live TV viewport.
    struct LiveTVWheel: NSViewRepresentable {
        let handle: (LiveTVEnd) -> Bool

        final class WheelView: NSView {
            var handle: ((LiveTVEnd) -> Bool)?
            private var monitor: Any?
            private var lastEvent = -Double.infinity
            private var consumed = false

            override func hitTest(_ point: NSPoint) -> NSView? {
                nil
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                }
                monitor = nil
                guard window != nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    let handled = MainActor.assumeIsolated {
                        guard let self, let window = self.window, event.window === window,
                              window.attachedSheet == nil, event.phase.isEmpty, event.momentumPhase.isEmpty,
                              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                              self.visibleRect.contains(self.convert(event.locationInWindow, from: nil))
                        else { return false }
                        if event.timestamp - self.lastEvent > 0.3 {
                            self.consumed = self.handle?(event.scrollingDeltaY > 0 ? .first : .last) == true
                        }
                        self.lastEvent = event.timestamp
                        return self.consumed
                    }
                    return handled ? nil : event
                }
            }
        }

        func makeNSView(context: Context) -> WheelView {
            WheelView()
        }

        func updateNSView(_ view: WheelView, context: Context) {
            view.handle = handle
        }
    }
#endif
