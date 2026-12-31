import CryptoKit
import Foundation

enum PINResult: Equatable {
    case ok, wrong, locked
    /// No PIN has been chosen yet.
    case unset
    /// Diffuse keeps it, can't be asked, and this device has no copy to check against.
    case unreachable
}

/// PINs this device can check by itself: ones made without a Diffuse that keeps them, and a
/// salted copy of each one Diffuse has accepted here, for when it can't be reached.
enum ProfilePINs {
    private static let tries = 5
    private static let lock: TimeInterval = 5 * 60

    private static func account(_ key: String) -> String { "pin:" + key }
    private static func failsKey(_ key: String) -> String { "pinFails:" + key }
    private static func untilKey(_ key: String) -> String { "pinLockedUntil:" + key }

    private static func hash(_ pin: String, salt: String) -> String {
        Data(SHA256.hash(data: Data((salt + pin).utf8))).base64EncodedString()
    }

    static func save(_ pin: String, for key: String) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
        Keychain.save(salt + ":" + hash(pin, salt: salt), account: account(key))
        clearFailures(key)
    }

    static func check(_ pin: String, for key: String) -> PINResult {
        let parts = Keychain.read(account: account(key))?.split(separator: ":").map(String.init) ?? []
        guard parts.count == 2 else { return .unset }
        let defaults = UserDefaults.standard
        if Date().timeIntervalSince1970 < defaults.double(forKey: untilKey(key)) { return .locked }
        if hash(pin, salt: parts[0]) == parts[1] {
            clearFailures(key)
            return .ok
        }
        let fails = defaults.integer(forKey: failsKey(key)) + 1
        defaults.set(fails < tries ? fails : 0, forKey: failsKey(key))
        if fails >= tries { defaults.set(Date().timeIntervalSince1970 + lock, forKey: untilKey(key)) }
        return .wrong
    }

    static func delete(_ key: String) {
        Keychain.delete(account: account(key))
        clearFailures(key)
    }

    private static func clearFailures(_ key: String) {
        UserDefaults.standard.removeObject(forKey: failsKey(key))
        UserDefaults.standard.removeObject(forKey: untilKey(key))
    }
}
