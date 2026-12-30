//
//  FilesAccess.swift
//  RemoteCloud
//

import CryptoKit
import Foundation
import Security

/// What the app shares with its extension for the Files app: the sign-ins of the locations that the user turned on
/// there and of the locations below them, and nothing else. All of it is in the keychain, in the group of the app group.
public enum FilesAccess {
    /// true in the extension, false in the app
    public static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    
    /// The app, also when this is its extension
    static let appBundle: Bundle = {
        guard isExtension else { return .main }
        // CryptCloudViewer.app/PlugIns/FilesExtension.appex
        return Bundle(url: Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? .main
    }()
    
    // MARK: - app group
    
    private static let standardGroup = "group.info.lithium03.ccViewer"
    private static let groupEntitlement = "com.apple.security.application-groups"
    
    /// The app group of the app and its extension, nil when this copy was signed without one.
    /// Whoever signs the app with another account has to give the group another name.
    public static let group: String? = {
        let names = [standardGroup] + (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []) + profileGroups()
        // the app and the extension must find the same one
        return names.sorted { ($0.contains(standardGroup) ? 0 : 1, $0) < ($1.contains(standardGroup) ? 0 : 1, $1) }
            .first { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    }()
    
    static var container: URL? {
        group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }
    
    /// A copy from the App Store has no such file
    private static func profileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let profile = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any] else { return [] }
        return entitlements[groupEntitlement] as? [String] ?? []
    }
    
    // MARK: - what is shared
    
    struct Shared: Codable, Equatable {
        /// name -> service, with the locations below the chosen ones
        var locations: [String: String] = [:]
        var chosen: [String] = []
    }
    
    private static let account = "filesLocations"
    private static let lock = NSLock()
    private static var known: Shared?
    
    /// The extension reads it each time: the app may have changed it.
    static var shared: Shared {
        lock.withLock {
            if !isExtension, let known { return known }
            guard let group else { return Shared() }
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrAccount as String: account,
                                        kSecAttrAccessGroup as String: group,
                                        kSecReturnData as String: true]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            let value = (result as? Data).flatMap { try? JSONDecoder().decode(Shared.self, from: $0) } ?? Shared()
            if status == errSecSuccess || status == errSecItemNotFound {
                known = value
            }
            return value
        }
    }
    
    /// Where a new keychain item belongs. nil: with the other items of the app.
    static func accessGroup(for key: String) -> String? {
        guard let group, shared.locations.keys.contains(where: { key.hasPrefix("\($0)_") }) else { return nil }
        return group
    }
    
    /// The locations that are shared now
    public static var sharedLocations: Set<String> {
        Set(shared.chosen)
    }
    
    /// The identifier of a location in the Files app. The system writes it to its log, so it does not hold the name.
    public static func domainIdentifier(for location: String) -> String {
        SHA256.hash(data: Data(location.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    
    // MARK: - in the app
    
    /// The locations that the extension can open. Not Local, which the Files app shows without it, nor folders of other
    /// apps and Google Drive, whose access cannot be given to the extension.
    /// nil when the locations are not known now.
    public static func usableLocations() async -> Set<String>? {
        await CloudFactory.shared.loaded()
        guard !CloudFactory.shared.listIsUnreadable else { return nil }
        let storages = await CloudFactory.shared.storageList.get()
        return Set(storages.keys.filter { layers(of: $0, in: storages) != nil })
    }
    
    /// The location and all below it, nil when one of them cannot be used in the extension
    private static func layers(of name: String, in storages: [String: RemoteStorage]) -> Set<String>? {
        var found: Set<String> = []
        var open = [name]
        while let next = open.popLast() {
            guard found.insert(next).inserted else { continue }
            guard let storage = storages[next] else { return nil }
            switch storage.getStorageType() {
            case .Local, .Files, .GoogleDrive:
                return nil
            default:
                break
            }
            if let child = storage as? ChildStorage {
                guard !child.baseStorages.isEmpty else { return nil }
                open += child.baseStorages
            }
        }
        return found
    }
    
    /// Gives the extension the sign-ins of these locations, and takes back those of all others. Has to be called again
    /// after a change of the locations or of the password of one.
    /// - Returns: false when that did not work completely
    public static func share(_ chosen: Set<String>) async -> Bool {
        guard !isExtension, let group else { return chosen.isEmpty }
        await CloudFactory.shared.loaded()
        guard !CloudFactory.shared.listIsUnreadable else { return false }
        let storages = await CloudFactory.shared.storageList.get()
        var value = Shared()
        for name in chosen.sorted() {
            guard let layers = layers(of: name, in: storages) else { continue }
            value.chosen.append(name)
            for layer in layers {
                value.locations[layer] = storages[layer].map { CloudFactory.getServiceName(service: $0.getStorageType()) }
            }
        }
        // from now on new items go to the right group
        let before = shared
        lock.withLock { known = value }
        
        var worked = true
        for (name, storage) in storages {
            guard let child = storage as? ChildStorage else { continue }
            if value.locations[name] != nil {
                worked = await child.saveDerivedKey() && worked
            }
            else if before.locations[name] != nil {
                await child.deleteDerivedKey()
            }
        }
        worked = moveItems(of: value, in: group, names: Array(storages.keys)) && worked
        KnownHostsManager.share(!value.chosen.isEmpty)
        return save(value, in: group) && worked
    }
    
    private static func save(_ value: Shared, in group: String) -> Bool {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrAccount as String: account,
                                   kSecAttrAccessGroup as String: group]
        guard !value.chosen.isEmpty else {
            let status = SecItemDelete(item as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let new = item.merging([kSecValueData as String: data,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
    
    /// Puts each item of a shared location into the group, and all others back
    private static func moveItems(of value: Shared, in group: String, names: [String]) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return status == errSecItemNotFound }
        var worked = true
        var ownGroup: String?
        for item in items {
            guard let key = item[kSecAttrAccount as String] as? String, key != account,
                  let current = item[kSecAttrAccessGroup as String] as? String else { continue }
            // the names of two locations can start the same: "a" and "a_b"
            let owner = names.filter { key.hasPrefix("\($0)_") }.max { $0.count < $1.count }
            let isShared = owner.map { value.locations[$0] != nil } ?? false
            guard isShared != (current == group) else { continue }
            if !isShared, ownGroup == nil {
                ownGroup = defaultGroup()
            }
            guard let target = isShared ? group : ownGroup else {
                worked = false
                continue
            }
            worked = move(key, from: current, to: target) && worked
        }
        return worked
    }
    
    private static func move(_ key: String, from: String, to: String) -> Bool {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrAccount as String: key]
        let source = item.merging([kSecAttrAccessGroup as String: from]) { $1 }
        let status = SecItemUpdate(source as CFDictionary, [kSecAttrAccessGroup as String: to] as CFDictionary)
        if status == errSecSuccess {
            return true
        }
        // the one that is there already is the one that both have used
        if status == errSecDuplicateItem {
            return SecItemDelete(source as CFDictionary) == errSecSuccess
        }
        return false
    }
    
    /// The group of the items that are saved without one: the system tells it only for an item
    private static func defaultGroup() -> String? {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrAccount as String: "filesLocationsProbe"]
        SecItemDelete(item as CFDictionary)
        var result: CFTypeRef?
        let new = item.merging([kSecValueData as String: Data([0]), kSecReturnAttributes as String: true]) { $1 }
        guard SecItemAdd(new as CFDictionary, &result) == errSecSuccess else { return nil }
        SecItemDelete(item as CFDictionary)
        return (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }
    
    // MARK: - in the extension
    
    /// The location with this identifier, nil when it is not shared (any more).
    /// - Parameter again: read the sign-ins again, as they did not work
    public static func location(domain: String, again: Bool = false) async -> String? {
        guard let name = shared.chosen.first(where: { domainIdentifier(for: $0) == domain }) else { return nil }
        await CloudFactory.shared.loaded()
        if again {
            await CloudFactory.shared.initializeDatabase()
        }
        else if await CloudFactory.shared.storageList.get(name) == nil {
            await CloudFactory.shared.initializeDatabase()
        }
        return await CloudFactory.shared.storageList.get(name) == nil ? nil : name
    }
    
    /// true when files of this location can only be read
    public static func isReadOnly(_ location: String) async -> Bool {
        let storages = await CloudFactory.shared.storageList.get()
        guard let storage = storages[location] else { return true }
        switch storage.getStorageType() {
        case .HTTP, .InternetArchive:
            return true
        case .Union:
            return false
        default:
            break
        }
        for base in (storage as? ChildStorage)?.baseStorages ?? [] {
            if await isReadOnly(base) {
                return true
            }
        }
        return false
    }
    
    /// The service refuses the sign-in of the location, or of one below it. Only a sign-in in the app helps.
    public static func needsSignIn(_ location: String) async -> Bool {
        await CloudFactory.shared.storageList.get(location)?.needsReauth() ?? false
    }
    
    /// To read a file from start to end
    public static func open(location: String, file: String) async -> RemoteStream? {
        guard let storage = await CloudFactory.shared.storageList.get(location), let item = await storage.get(fileId: file) else { return nil }
        let stream = await item.open()
        if storage is ChildStorage {
            // the stream below it reads ahead already
            (stream as? SlotStream)?.readAhead = 0
        }
        return stream
    }
    
    /// Lists a folder now. nil when it could not be read.
    public static func list(location: String, folder: String) async -> [RemoteDataDTO]? {
        guard let storage = await CloudFactory.shared.storageList.get(location) as? RemoteStorageBase,
              await storage.listConfirmed(fileId: folder) else { return nil }
        return await CloudFactory.shared.data.listData(storage: location, parentID: folder)
    }
}
