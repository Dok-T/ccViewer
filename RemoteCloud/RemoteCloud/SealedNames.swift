//
//  SealedNames.swift
//  RemoteCloud
//

import CryptoKit
import Foundation
import Security

/// Encrypts the names of the files in encrypted folders before they reach the local database, so that the
/// database does not tell what the folder keeps from the service. The key is in the keychain of this device.
///
/// The nonce is derived from the text, so a text always gives the same result: a path can be searched for.
/// Names get the id of their item mixed in, so that equal names are not seen as equal.
final class NameSealer: @unchecked Sendable {
    /// replaced only by the tests
    static var shared = NameSealer(loadKey: keychainKey, saveKey: saveKeychainKey)

    /// starts every sealed text; no file name starts with this control character
    static let mark = "\u{2}1:"

    enum KeyState {
        case found, missing
        /// the keychain cannot be read now (device not unlocked since its start)
        case unavailable
    }

    private let lock = NSLock()
    private let loadKey: () -> (KeyState, Data?)
    private let saveKey: (Data) -> Bool
    private var locations: Set<String> = []
    private var keys: (text: SymmetricKey, nonce: SymmetricKey)?

    init(loadKey: @escaping () -> (KeyState, Data?), saveKey: @escaping (Data) -> Bool) {
        self.loadKey = loadKey
        self.saveKey = saveKey
    }

    // MARK: - which locations

    /// From now on the names of this location are sealed when they are saved.
    func protect(_ location: String) {
        lock.withLock { _ = locations.insert(location) }
    }

    func protects(_ location: String) -> Bool {
        lock.withLock { locations.contains(location) }
    }

    // MARK: - key

    /// Makes the key when there is none. true: it is a new one, so what was sealed before cannot be opened any more.
    func makeKeyIfMissing() -> Bool {
        lock.withLock {
            guard keys == nil, case .missing = readKey() else { return false }
            let new = SymmetricKey(size: .bits256)
            let data = new.withUnsafeBytes { Data($0) }
            guard saveKey(data) else { return false }
            keys = Self.derived(from: data)
            return true
        }
    }

    /// with the lock held
    private func readKey() -> KeyState {
        let (state, data) = loadKey()
        if let data, data.count == 32 {
            keys = Self.derived(from: data)
            return .found
        }
        return state == .found ? .missing : state
    }

    private func currentKeys() -> (text: SymmetricKey, nonce: SymmetricKey)? {
        lock.withLock {
            if keys == nil {
                _ = readKey()
            }
            return keys
        }
    }

    private static func derived(from data: Data) -> (SymmetricKey, SymmetricKey) {
        let master = SymmetricKey(data: data)
        return (HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("names: text".utf8), outputByteCount: 32),
                HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("names: nonce".utf8), outputByteCount: 32))
    }

    // MARK: - text

    static func isSealed(_ text: String) -> Bool {
        text.hasPrefix(mark)
    }

    /// nil when there is no key at the moment. The same text with the same salt always gives the same result.
    func seal(_ text: String, salt: String = "") -> String? {
        guard let keys = currentKeys() else { return nil }
        let plain = Data(text.utf8)
        var code = HMAC<SHA256>(key: keys.nonce)
        // the length keeps salt and text apart
        code.update(data: Data("\(salt.utf8.count):\(salt)".utf8))
        code.update(data: plain)
        guard let nonce = try? AES.GCM.Nonce(data: Data(code.finalize()).prefix(12)),
              let box = try? AES.GCM.seal(plain, using: keys.text, nonce: nonce).combined else {
            return nil
        }
        return Self.mark + box.base64EncodedString()
    }

    /// The text itself when it is not sealed, nil when it was sealed with another key.
    func open(_ text: String) -> String? {
        guard Self.isSealed(text) else { return text }
        guard let keys = currentKeys(),
              let data = Data(base64Encoded: String(text.dropFirst(Self.mark.count))),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: keys.text) else {
            return nil
        }
        return String(decoding: plain, as: UTF8.self)
    }

    // MARK: - keychain

    // the extension for the Files app has a database of its own, and so a key of its own
    private static let account = FilesAccess.isExtension ? "sealedNamesKeyFiles" : "sealedNamesKey"

    private static func keychainKey() -> (KeyState, Data?) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true]
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            return (.found, result as? Data)
        case errSecItemNotFound:
            return (.missing, nil)
        default:
            return (.unavailable, nil)
        }
    }

    private static func saveKeychainKey(_ key: Data) -> Bool {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrAccount as String: account]
        SecItemDelete(item as CFDictionary)
        // playback goes on while the device is locked; the key is of no use on another device
        let new = item.merging([kSecValueData as String: key,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
