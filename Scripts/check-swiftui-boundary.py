#!/usr/bin/env python3
"""Keep UIKit and AppKit presentation in Gus's documented framework adapters."""

from pathlib import Path
import re
import sys
import unittest


# File and symbol exceptions keep a necessary adapter from authorizing unrelated
# UIKit or AppKit calls in the same file.
EXCEPTIONS = {
    # SwiftUI's lifecycle entry point registers the background URLSession and Siri delegate.
    "App/GusApp.swift": "UIApplicationDelegateAdaptor",
    # Remote Now Playing must check process state before publishing.
    "App/GusRemoteNowPlayingPublisher.swift": "UIKit UIApplication",
    # CarPlay requires native templates and protected-data notifications.
    "CarPlay/CarPlaySceneDelegate.swift": "UIKit UIResponder UIApplication UIImage",
    # Readium supplies a UIKit EPUB navigator.
    "Features/Books/BookReaderView.swift": "UIViewControllerRepresentable UIViewController UIHostingController",
    # RealityKit uses UIKit colors for scene lighting and unlit materials.
    "Immersive/GusCinema.swift": "UIKit UIColor",
    "Immersive/Stereo3DScreen.swift": "UIKit",
    # AirPlay and the system volume view are supplied by AVKit and MediaPlayer.
    "Platform/AirPlayRoutePicker.swift": "UIViewRepresentable NSViewRepresentable AVRoutePickerView",
    "Platform/iPhonePresentation.swift": "UIKit UIApplication UIWindowScene UIViewRepresentable MPVolumeView",
    # UIKit delivers background URLSession completion and SiriKit intent callbacks.
    "Platform/DownloadAppDelegate.swift": "UIKit UIApplication UIApplicationDelegate",
    # Window routing and modal deferral need native key-window and presentation state.
    "Platform/NativeWindowReaders.swift": "UIKit AppKit UIViewRepresentable NSViewRepresentable UIView UIWindow NSView NSApp UISearchController",
    # MediaPlayer artwork accepts a platform image.
    "Platform/NowPlayingArtworkFactory.swift": "AppKit UIKit NSImage UIImage",
    # PDFKit owns PDF navigation, selection and gestures.
    "Platform/OfflinePDFBookView.swift": "PDFView NSViewRepresentable UIViewRepresentable UIKeyCommand UIGestureRecognizer UIGestureRecognizerDelegate UITapGestureRecognizer",
    # AVKit owns transport actions, focus, PiP lifecycle and spatial playback.
    "Platform/PlayerSurface.swift": "UIViewControllerRepresentable NSViewRepresentable UIHostingController UIImage UIMenu UIAction UIViewController UIView UIGestureRecognizer UIGestureRecognizerDelegate NSView AVPlayerView AVPlayerViewController",
    "Platform/TV/TVAudioPlayerSurface.swift": "UIViewControllerRepresentable UIHostingController UIImage UIAction AVPlayerViewController",
    # Group Activities and Shared with You provide their own system presentation.
    "Platform/SharePlaySharingController.swift": "UIKit AppKit UIViewControllerRepresentable NSViewControllerRepresentable UIViewController NSViewController GroupActivitySharingController",
    "Platform/SharedWithYouSupport.swift": "NSViewRepresentable UIViewRepresentable SWAttributionView",
    # Guide fallback pending physical-remote qualification. Playback also uses the press recognizer.
    "Platform/TV/TVPresentation.swift": "UIKit UIPress UITapGestureRecognizer UIViewRepresentable UIView UIWindow UIGestureRecognizerDelegate UIGestureRecognizer UIScrollView UIAccessibility",
}

PLATFORM_SYMBOL = re.compile(
    r"\b(?:UIKit|AppKit|UIAction|UIActivityViewController|UIAccessibility|"
    r"UIApplication(?:Delegate(?:Adaptor)?)?|UIButton|UIColor|UIDevice|UIFont|"
    r"UIGestureRecognizer(?:Delegate)?|UIHostingController|UIImage(?:View)?|"
    r"UIKeyCommand|UILabel|UIMenu|UINavigationController|UIPasteboard|UIPress|"
    r"UIResponder|UIScreen|UIScrollView|UISearchBar|UISearchController|"
    r"UITabBar(?:Controller)?|UITapGestureRecognizer|UITraitCollection|"
    r"UIView(?:Controller(?:Representable)?|Representable)?|UIWindow(?:Scene)?|"
    r"NSApp|NSApplication(?:Delegate(?:Adaptor)?)?|NSButton|NSColor|"
    r"NSHosting(?:Controller|View)|NSImage(?:View)?|NSPasteboard|NSSharingServicePicker|"
    r"NSView(?:Controller(?:Representable)?|Representable)?|NSWindow(?:Controller)?|"
    r"AVPlayerView(?:Controller)?|AVRoutePickerView|GroupActivitySharingController|"
    r"MPVolumeView|PDFView|SWAttributionView|WKWebView)\b|"
    r"\b(?:uiColor|nsColor|uiImage|nsImage)(?=\s*:)"
)
COMMENT_OR_STRING = re.compile(r'//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\\n])*"', re.DOTALL)


def platform_references(source):
    # Replace comments and literals with whitespace so source lines stay accurate.
    code = COMMENT_OR_STRING.sub(lambda match: re.sub(r"[^\n]", " ", match[0]), source)
    for line_number, line in enumerate(code.splitlines(), 1):
        for match in PLATFORM_SYMBOL.finditer(line):
            yield line_number, match[0]


def violations(path, source, exceptions):
    allowed = set(exceptions.get(path, "").split())
    return [
        f"{path}:{line}: {symbol} requires a documented platform exception"
        for line, symbol in platform_references(source)
        if symbol not in allowed
    ]


class BoundaryTests(unittest.TestCase):
    def test_allows_only_the_adapter_capability(self):
        path = "Platform/RoutePicker.swift"
        exceptions = {path: "UIKit UIViewRepresentable AVRoutePickerView"}
        self.assertEqual(violations(path, "import UIKit\nlet view: AVRoutePickerView", exceptions), [])
        self.assertEqual(len(violations(path, "let view: UISearchBar", exceptions)), 1)

    def test_rejects_feature_view_use_via_transitive_import(self):
        path = "Features/Example.swift"
        source = 'import SwiftUI\n// UIView\nlet name = "UIKit"\nlet search = UISearchBar()'
        self.assertEqual(
            violations(path, source, {}),
            [f"{path}:4: UISearchBar requires a documented platform exception"],
        )


def main():
    root = Path(__file__).resolve().parents[1] / "Sources"
    failures = []
    for source in sorted(root.rglob("*.swift")):
        path = source.relative_to(root).as_posix()
        failures.extend(violations(path, source.read_text(encoding="utf-8"), EXCEPTIONS))
    if failures:
        sys.exit("\n".join(failures))
    print("SwiftUI presentation boundary verified.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
    else:
        main()
