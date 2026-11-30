import SwiftUI
#if os(macOS)
    import AppKit
#elseif os(iOS) || os(visionOS)
    import UIKit
#endif

#if os(iOS)
    /// Tracks the key window for routing requests to the focused iPad scene.
    struct SceneKeyWindowReader: UIViewRepresentable {
        var didFocus: () -> Void

        func makeUIView(context _: Context) -> Probe {
            let view = Probe()
            view.didFocus = didFocus
            return view
        }

        func updateUIView(_ view: Probe, context _: Context) {
            view.didFocus = didFocus
        }

        final class Probe: UIView {
            var didFocus: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                NotificationCenter.default.removeObserver(self)
                guard let window else { return }
                NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey), name: UIWindow.didBecomeKeyNotification, object: window)
                if window.isKeyWindow {
                    windowBecameKey()
                }
            }

            @objc private func windowBecameKey() {
                Task { @MainActor [weak self] in self?.didFocus?() }
            }
        }
    }
#endif

/// Checks whether the browsing window can safely present the consent prompt.
@MainActor final class IntelligenceWindowAnchor {
    #if os(macOS)
        weak var view: NSView?
        var canPresent: Bool {
            guard let window = view?.window else { return false }
            return window.isKeyWindow && window.attachedSheet == nil && NSApp.modalWindow == nil
        }
    #elseif os(iOS) || os(visionOS)
        weak var view: UIView?
        var canPresent: Bool {
            guard let window = view?.window, window.isKeyWindow else { return false }
            // The system search controller can remain active after a search submit.
            var presented = window.rootViewController?.presentedViewController
            while let search = presented as? UISearchController {
                presented = search.presentedViewController
            }
            return presented == nil
        }
    #else
        var canPresent: Bool {
            true
        }
    #endif
}

#if os(macOS)
    struct IntelligenceWindowReader: NSViewRepresentable {
        let anchor: IntelligenceWindowAnchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {}
    }
#elseif os(iOS) || os(visionOS)
    struct IntelligenceWindowReader: UIViewRepresentable {
        let anchor: IntelligenceWindowAnchor
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            anchor.view = view
            return view
        }

        func updateUIView(_ uiView: UIView, context: Context) {}
    }
#else
    struct IntelligenceWindowReader: View {
        let anchor: IntelligenceWindowAnchor
        var body: some View {
            EmptyView()
        }
    }
#endif
