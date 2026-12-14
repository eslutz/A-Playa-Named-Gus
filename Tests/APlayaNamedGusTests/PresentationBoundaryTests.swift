import Foundation
import Testing

/// Keeps UIKit and AppKit presentation in Gus's documented framework adapters.
@Suite("SwiftUI presentation boundary")
struct PresentationBoundaryTests {
    /// File and symbol exceptions keep a necessary adapter from authorizing unrelated
    /// UIKit or AppKit calls in the same file. Paths are relative to `Sources/`.
    static let exceptions: [String: Set<String>] = [
        // SwiftUI's lifecycle entry point registers the background URLSession and Siri delegate.
        "App/GusApp.swift": ["UIApplicationDelegateAdaptor"],
        // Remote Now Playing must check process state before publishing.
        "App/GusRemoteNowPlayingPublisher.swift": ["UIKit", "UIApplication"],
        // CarPlay requires native templates and protected-data notifications.
        "CarPlay/CarPlaySceneDelegate.swift": ["UIKit", "UIResponder", "UIApplication", "UIImage"],
        // Readium supplies a UIKit EPUB navigator.
        "Features/Books/BookReaderView.swift": ["UIViewControllerRepresentable", "UIViewController", "UIHostingController"],
        // RealityKit uses UIKit colors for scene lighting and unlit materials.
        "Immersive/GusCinema.swift": ["UIKit", "UIColor"],
        "Immersive/Stereo3DScreen.swift": ["UIKit"],
        // AirPlay and the system volume view are supplied by AVKit and MediaPlayer.
        "Platform/AirPlayRoutePicker.swift": ["UIViewRepresentable", "NSViewRepresentable", "AVRoutePickerView"],
        "Platform/iPhonePresentation.swift": ["UIKit", "UIApplication", "UIWindowScene", "UIViewRepresentable", "MPVolumeView"],
        // UIKit delivers background URLSession completion and SiriKit intent callbacks.
        "Platform/DownloadAppDelegate.swift": ["UIKit", "UIApplication", "UIApplicationDelegate"],
        // Window routing and modal deferral need native key-window and presentation state.
        "Platform/NativeWindowReaders.swift": [
            "UIKit", "AppKit", "UIViewRepresentable", "NSViewRepresentable", "UIView", "UIWindow", "NSView", "NSApp",
            "UISearchController",
        ],
        // Unphased mouse wheels have no SwiftUI drag or elastic offset.
        "Platform/LiveTVWheel.swift": ["AppKit", "NSViewRepresentable", "NSView"],
        // MediaPlayer artwork accepts a platform image.
        "Platform/NowPlayingArtworkFactory.swift": ["AppKit", "UIKit", "NSImage", "UIImage"],
        // PDFKit owns PDF navigation, selection and gestures.
        "Platform/OfflinePDFBookView.swift": [
            "PDFView", "NSViewRepresentable", "UIViewRepresentable", "UIKeyCommand", "UIGestureRecognizer",
            "UIGestureRecognizerDelegate", "UITapGestureRecognizer",
        ],
        // AVKit owns transport, focus, PiP and spatial playback. Host the skip button in AVKit's native surfaces.
        "Platform/PlayerSurface.swift": [
            "UIViewControllerRepresentable", "NSViewRepresentable", "UIHostingController", "NSHostingView", "UIImage",
            "UIMenu", "UIAction", "UIViewController", "UIView", "UIGestureRecognizer", "UIGestureRecognizerDelegate",
            "NSView", "AVPlayerView", "AVPlayerViewController",
        ],
        "Platform/TV/TVAudioPlayerSurface.swift": [
            "UIViewControllerRepresentable", "UIHostingController", "UIImage", "UIAction", "AVPlayerViewController",
        ],
        // Group Activities and Shared with You provide their own system presentation.
        "Platform/SharePlaySharingController.swift": [
            "UIKit", "AppKit", "UIViewControllerRepresentable", "NSViewControllerRepresentable", "UIViewController",
            "NSViewController", "GroupActivitySharingController",
        ],
        "Platform/SharedWithYouSupport.swift": ["NSViewRepresentable", "UIViewRepresentable", "SWAttributionView"],
        // Live playback uses native Page Up and Page Down press events.
        "Platform/TV/TVPresentation.swift": ["UIKit", "UIPress", "UITapGestureRecognizer"],
    ]

    // A malformed fixed pattern is a test setup failure.
    // swiftlint:disable:next force_try
    private static let platformSymbol = try! NSRegularExpression(pattern: #"""
    \b(?:UIKit|AppKit|UIAction|UIActivityViewController|UIAccessibility|\#
    UIApplication(?:Delegate(?:Adaptor)?)?|UIButton|UIColor|UIDevice|UIFont|\#
    UIGestureRecognizer(?:Delegate)?|UIHostingController|UIImage(?:View)?|\#
    UIKeyCommand|UILabel|UIMenu|UINavigationController|UIPasteboard|UIPress|\#
    UIResponder|UIScreen|UIScrollView|UISearchBar|UISearchController|\#
    UITabBar(?:Controller)?|UITapGestureRecognizer|UITraitCollection|\#
    UIView(?:Controller(?:Representable)?|Representable)?|UIWindow(?:Scene)?|\#
    NSApp|NSApplication(?:Delegate(?:Adaptor)?)?|NSButton|NSColor|\#
    NSHosting(?:Controller|View)|NSImage(?:View)?|NSPasteboard|NSSharingServicePicker|\#
    NSView(?:Controller(?:Representable)?|Representable)?|NSWindow(?:Controller)?|\#
    AVPlayerView(?:Controller)?|AVRoutePickerView|GroupActivitySharingController|\#
    MPVolumeView|PDFView|SWAttributionView|WKWebView)\b|\#
    \b(?:uiColor|nsColor|uiImage|nsImage)(?=\s*:)
    """#)

    // A malformed fixed pattern is a test setup failure.
    // swiftlint:disable:next force_try
    private static let commentOrString = try! NSRegularExpression(
        pattern: #"//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\\n])*""#,
        options: .dotMatchesLineSeparators
    )

    /// Returns each platform symbol with its 1-based line, ignoring comments and literals.
    static func platformReferences(in source: String) -> [(line: Int, symbol: String)] {
        // Blank out comments and literals but keep their newlines so line numbers stay accurate.
        let code = NSMutableString(string: source)
        for match in commentOrString.matches(in: source, range: NSRange(source.startIndex..., in: source)).reversed() {
            let blanked = (code.substring(with: match.range) as NSString)
                .components(separatedBy: "\n")
                .map { String(repeating: " ", count: ($0 as NSString).length) }
                .joined(separator: "\n")
            code.replaceCharacters(in: match.range, with: blanked)
        }
        var references: [(line: Int, symbol: String)] = []
        for (index, line) in (code as String).components(separatedBy: "\n").enumerated() {
            for match in platformSymbol.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                references.append((index + 1, (line as NSString).substring(with: match.range)))
            }
        }
        return references
    }

    static func violations(path: String, source: String, exceptions: [String: Set<String>]) -> [String] {
        let allowed = exceptions[path] ?? []
        return platformReferences(in: source)
            .filter { !allowed.contains($0.symbol) }
            .map { "\(path):\($0.line): \($0.symbol) requires a documented platform exception" }
    }

    @Test("An exception allows only the adapter capability")
    func exceptionAllowsOnlyAdapterCapability() {
        let path = "Platform/RoutePicker.swift"
        let exceptions: [String: Set<String>] = [path: ["UIKit", "UIViewRepresentable", "AVRoutePickerView"]]
        #expect(Self.violations(path: path, source: "import UIKit\nlet view: AVRoutePickerView", exceptions: exceptions).isEmpty)
        let violations = Self.violations(path: path, source: "let view: UISearchBar", exceptions: exceptions)
        #expect(violations == ["\(path):1: UISearchBar requires a documented platform exception"])
    }

    @Test("Comments and strings are ignored; transitive use in feature code is rejected")
    func rejectsFeatureUseOutsideCommentsAndStrings() {
        let path = "Features/Example.swift"
        let source = "import SwiftUI\n// UIView\nlet name = \"UIKit\"\nlet search = UISearchBar()"
        #expect(Self.violations(path: path, source: source, exceptions: [:]) == [
            "\(path):4: UISearchBar requires a documented platform exception",
        ])
    }

    @Test("Gus sources use UIKit and AppKit only in documented adapters")
    func sourcesRespectBoundary() throws {
        let root = try RepositoryTestFixtures.url(for: "Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        try #require(!files.isEmpty, "No Swift source fixtures were packaged.")
        let prefix = root.standardizedFileURL.path + "/"
        var failures: [String] = []
        for file in files {
            let path = String(file.standardizedFileURL.path.dropFirst(prefix.count))
            let source = try String(contentsOf: file, encoding: .utf8)
            failures += Self.violations(path: path, source: source, exceptions: Self.exceptions)
        }
        #expect(failures.isEmpty, "\(failures.sorted().joined(separator: "\n"))")
    }
}
