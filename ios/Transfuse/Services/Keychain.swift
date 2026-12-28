import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Session tokens live in the Keychain, one per server URL. On Linux (ios/Checks) an in-memory
/// store stands in, since there is no Keychain.
enum Keychain {
    private static let service = "ca.zedtel.transfuse.server"

    #if canImport(Security)
    static func save(_ value: String, account: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Every sign-in and key this app has kept.
    static func deleteAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
    #else
    nonisolated(unsafe) private static var memory: [String: String] = [:]
    private static let lock = NSLock()

    static func deleteAll() {
        lock.lock(); defer { lock.unlock() }
        memory = [:]
    }
    static func save(_ value: String, account: String) { lock.lock(); memory[account] = value; lock.unlock() }
    static func read(account: String) -> String? { lock.lock(); defer { lock.unlock() }; return memory[account] }
    static func delete(account: String) { lock.lock(); memory[account] = nil; lock.unlock() }
    #endif
}

/// The name Jellyfin and the servers show for this device.
enum DeviceInfo {
    @MainActor static var name: String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        ProcessInfo.processInfo.hostName
        #endif
    }
}
