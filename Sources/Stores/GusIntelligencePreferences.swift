import Foundation
import Observation

/// Choices belong to this installation and Jellyfin server/user pair. Missing opt-in keys
/// mean the user hasn't answered yet. Older builds already wrote explicit Boolean choices.
@MainActor @Observable
final class GusIntelligencePreferences {
    private let defaults: UserDefaults
    private let prefix: String

    var naturalSearchEnabled: Bool {
        didSet { defaults.set(naturalSearchEnabled, forKey: prefix + ".naturalSearch") }
    }

    private(set) var cloudDecision: Bool?
    var cloudEnabled: Bool {
        get { cloudDecision == true }
        set {
            cloudDecision = newValue
            defaults.set(newValue, forKey: prefix + ".cloud")
        }
    }

    var tasteChangedAt: Date? {
        didSet { defaults.set(tasteChangedAt, forKey: prefix + ".tasteChangedAt") }
    }

    private(set) var recommendationDecision: Bool?
    var recommendationsEnabled: Bool {
        get { recommendationDecision == true }
        set {
            recommendationDecision = newValue
            defaults.set(newValue, forKey: prefix + ".recommendations")
        }
    }

    #if os(iOS)
        var forYouSyncEnabled: Bool {
            forYouSyncIdentity != nil
        }

        var forYouSyncIdentity: String? {
            didSet { defaults.set(forYouSyncIdentity, forKey: prefix + ".forYouSyncIdentity") }
        }

        var forYouSyncRevocations: [String: Date] {
            didSet { defaults.set(forYouSyncRevocations, forKey: prefix + ".forYouSyncRevocations") }
        }
    #else
        var forYouSyncEnabled: Bool {
            didSet { defaults.set(forYouSyncEnabled, forKey: prefix + ".forYouSync") }
        }
    #endif

    init(scope: AccountScope, defaults: UserDefaults = .standard) {
        let defaults = Self.storage(defaults)
        let key = Self.keyPrefix(for: scope)
        self.defaults = defaults
        self.prefix = key
        func choice(_ suffix: String) -> Bool? {
            let name = key + suffix
            return defaults.object(forKey: name) == nil ? nil : defaults.bool(forKey: name)
        }
        self.naturalSearchEnabled = choice(".naturalSearch") ?? true
        self.cloudDecision = choice(".cloud")
        self.recommendationDecision = choice(".recommendations")
        self.tasteChangedAt = defaults.object(forKey: key + ".tasteChangedAt") as? Date
        #if os(iOS)
            self.forYouSyncIdentity = defaults.string(forKey: key + ".forYouSyncIdentity")
            self.forYouSyncRevocations = defaults.dictionary(forKey: key + ".forYouSyncRevocations") as? [String: Date] ?? [:]
        #elseif os(tvOS)
            self.forYouSyncEnabled = choice(".forYouSync") ?? true
        #else
            self.forYouSyncEnabled = choice(".forYouSync") ?? false
        #endif
    }

    static func delete(scope: AccountScope, defaults: UserDefaults) {
        let defaults = storage(defaults)
        let key = keyPrefix(for: scope)
        for suffix in [".naturalSearch", ".cloud", ".recommendations", ".tasteChangedAt", ".forYouSync", ".forYouSyncIdentity", ".forYouSyncRevocations"] {
            defaults.removeObject(forKey: key + suffix)
        }
    }

    private static func storage(_ defaults: UserDefaults) -> UserDefaults {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--gus-demo-server") || args.contains("--gus-debug-preview-session"),
               let index = args.firstIndex(of: "--gus-intelligence-test-suite"), args.indices.contains(index + 1),
               let suite = UserDefaults(suiteName: args[index + 1])
            {
                return suite
            }
        #endif
        return defaults
    }

    private static func keyPrefix(for scope: AccountScope) -> String {
        let server = Data(scope.serverID.utf8).base64EncodedString()
        let user = Data(scope.userID.utf8).base64EncodedString()
        return "dev.ericslutz.gus.intelligence.\(server).\(user)"
    }
}
