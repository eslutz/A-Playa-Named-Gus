import Foundation
import Testing

/// Repository settings that App Review, Xcode Cloud and the build rely on.
@Suite("Repository policy")
struct RepositoryPolicyTests {
    private func text(_ path: String) throws -> String {
        try String(contentsOf: RepositoryTestFixtures.url(for: path), encoding: .utf8)
    }

    private func lines(_ path: String) throws -> Set<String> {
        try Set(text(path).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) })
    }

    @Test("The privacy manifest declares the required-reason APIs Gus uses")
    func privacyManifestReasons() throws {
        let data = try Data(contentsOf: RepositoryTestFixtures.url(for: "Resources/PrivacyInfo.xcprivacy"))
        let manifest = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let entries = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasons: [String: [String]] = [:]
        for entry in entries {
            let type = try #require(entry["NSPrivacyAccessedAPIType"] as? String)
            reasons[type] = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
        }
        #expect(reasons["NSPrivacyAccessedAPICategoryDiskSpace"]?.contains("E174.1") == true)
        #expect(reasons["NSPrivacyAccessedAPICategoryUserDefaults"]?.contains("CA92.1") == true)
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
    }

    @Test("Swift strict concurrency stays complete")
    func strictConcurrency() throws {
        #expect(try lines("Config/Shared.xcconfig").contains("SWIFT_STRICT_CONCURRENCY = complete"))
    }

    @Test("The global architecture override builds Apple Silicon only")
    func appleSiliconOnly() throws {
        let config = try lines("Config/Architecture.xcconfig")
        #expect(config.contains("ARCHS = arm64"))
        #expect(config.contains("EXCLUDED_ARCHS = x86_64 x86_64h i386"))
        // Physical Watch SDKs keep the ARM variants watchOS requires.
        #expect(config.contains("ARCHS[sdk=watchos*] = $(ARCHS_STANDARD)"))
    }

    #if os(iOS)
        @Test("The CarPlay scene delegate named in Info.plist exists")
        func carPlaySceneDelegateExists() {
            #expect(NSClassFromString("Gus.GusCarPlaySceneDelegate") != nil)
        }
    #endif
}
