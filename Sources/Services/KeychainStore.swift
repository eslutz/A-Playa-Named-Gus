import Foundation
import OSLog
import Security

protocol TokenStore {
    func token(for credential: SessionCredential) -> String?
    func token(account: String) -> String?
    func setToken(_ token: String, for credential: SessionCredential)
    func setToken(_ token: String, account: String)
    func deleteToken(for credential: SessionCredential)
    func deleteToken(account: String)
    func storeToken(_ token: String, account: String) throws
}

extension TokenStore {
    func storeToken(_ token: String, account: String) throws {
        setToken(token, account: account)
        guard self.token(account: account) == token else { throw AccountPersistenceError.credentialWrite }
    }
}

/// Thin wrapper over the Security framework for storing Jellyfin access tokens.
///
/// Replaces Swiftfin's KeychainSwift dependency with direct `SecItem*` calls. Tokens are
/// stored as `kSecClassGenericPassword` items, accounted by `SessionCredential.account`,
/// accessible after first unlock. No keychain access group is used (keeps signing simple
/// across platforms).
///
/// On tvOS, A Playa Named Gus relies on current-user Keychain scoping so Apple TV profiles keep separate
/// Jellyfin tokens. Do not add `kSecUseUserIndependentKeychain` for these token items.
struct KeychainStore {
    private let service = "dev.ericslutz.gus.tokens"
    private let logger = Logger(category: .keychain)

    static let shared = KeychainStore()

    // MARK: - Read

    func token(for credential: SessionCredential) -> String? {
        token(account: credential.account)
    }

    func token(account: String) -> String? {
        readToken(query: baseQuery(account: account))
    }

    private func readToken(query baseQuery: [String: Any]) -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            if status != errSecItemNotFound {
                logger.error("Keychain read failed: \(status, privacy: .public)")
            }
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Write

    func setToken(_ token: String, for credential: SessionCredential) {
        setToken(token, account: credential.account)
    }

    func setToken(_ token: String, account: String) {
        do { try storeToken(token, account: account) }
        catch { logger.error("Keychain write failed") }
    }

    func storeToken(_ token: String, account: String) throws {
        let data = Data(token.utf8)
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            logger.error("Keychain write failed: \(status, privacy: .public)")
            throw AccountPersistenceError.credentialWrite
        }
    }

    // MARK: - Delete

    func deleteToken(for credential: SessionCredential) {
        deleteToken(account: credential.account)
    }

    func deleteToken(account: String) {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        if status != errSecSuccess, status != errSecItemNotFound {
            logger.error("Keychain delete failed: \(status, privacy: .public)")
        }
    }

    // MARK: - Private

    private func baseQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
            // Use the data-protection keychain on macOS, matching iOS semantics.
            query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}

extension KeychainStore: TokenStore {}
