import Foundation
import OSLog

enum AccountPersistenceError: LocalizedError {
    case credentialWrite
    case accountIndexRead
    case accountIndexWrite

    var errorDescription: String? {
        switch self {
        case .credentialWrite: String(localized: "Couldn’t save your sign-in securely.")
        case .accountIndexRead: String(localized: "Couldn’t read your saved accounts.")
        case .accountIndexWrite: String(localized: "Couldn’t save your account changes.")
        }
    }
}

/// Codable + `FileManager` persistence for the known-servers and known-users lists.
///
/// Replaces Swiftfin's CoreStore/Defaults stack with plain JSON files in Application
/// Support. Access tokens are *not* stored here — see `KeychainStore`.
///
/// The default directory is user-domain storage: separate macOS login accounts and tvOS
/// current-user profiles each get their own known-server and known-user lists.
struct ServerStore {
    private let logger = Logger(category: .serverStore)
    private let directory: URL

    static let shared = ServerStore()

    init() {
        self.init(directory: Self.defaultDirectory())
    }

    init(applicationSupportDirectory: URL) {
        self.init(directory: AppStorageLocation.appDirectory(applicationSupportDirectory: applicationSupportDirectory))
    }

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func defaultDirectory() -> URL {
        AppStorageLocation.appDirectory()
    }

    private var serversURL: URL {
        directory.appendingPathComponent("servers.json")
    }

    private var usersURL: URL {
        directory.appendingPathComponent("users.json")
    }

    struct AccountIndex: Codable {
        var servers: [ServerConnection]
        var users: [StoredUser]
        var credentialSlots: [String: String]
        var lastSessionAccount: String?
    }

    private var indexURL: URL {
        directory.appendingPathComponent("accounts-v2.json")
    }

    func loadAccountIndex() throws -> AccountIndex? {
        do {
            return try loadRequiredIfPresent(AccountIndex.self, from: indexURL)
        } catch {
            throw AccountPersistenceError.accountIndexRead
        }
    }

    func loadAccountState(legacyLastAccount: String?) throws -> AccountIndex {
        if let index = try loadAccountIndex() {
            return index
        }
        do {
            return try AccountIndex(
                servers: loadRequiredIfPresent([ServerConnection].self, from: serversURL) ?? [],
                users: loadRequiredIfPresent([StoredUser].self, from: usersURL) ?? [],
                credentialSlots: [:],
                lastSessionAccount: legacyLastAccount
            )
        } catch {
            throw AccountPersistenceError.accountIndexRead
        }
    }

    func saveAccountIndex(_ index: AccountIndex) throws {
        do {
            let data = try JSONEncoder().encode(index)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            throw AccountPersistenceError.accountIndexWrite
        }
    }

    private func loadRequiredIfPresent<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    // MARK: - Servers

    func loadServers() -> [ServerConnection] {
        (try? loadAccountState(legacyLastAccount: nil))?.servers ?? []
    }

    func saveServers(_ servers: [ServerConnection]) {
        save(servers, to: serversURL)
    }

    // MARK: - Users

    func loadUsers() -> [StoredUser] {
        (try? loadAccountState(legacyLastAccount: nil))?.users ?? []
    }

    func saveUsers(_ users: [StoredUser]) {
        save(users, to: usersURL)
    }

    // MARK: - Private

    private func save<T: Encodable>(_ value: T, to url: URL) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            logger.error("Failed to write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .private)")
        }
    }
}
