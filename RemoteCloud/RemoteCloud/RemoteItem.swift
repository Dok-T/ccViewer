//
//  RemoteItem.swift
//  RemoteCloud
//
//  Created by rei6 on 2019/03/10.
//  Copyright © 2019 lithium03. All rights reserved.
//

import Foundation
import CoreData
import CloudKit
import CommonCrypto
import UIKit
import os.log

class PlaylistDocument: UIDocument {
    var userData: [(String, String, String, String)] = []
    
    convenience init(fileURL url: URL, userData: [(String, String, String, String)] = []) {
        self.init(fileURL: url)
        self.userData = userData
    }

    override func contents(forType typeName: String) throws -> Any {
        return userData.map({ "\($0.0)\0\($0.1)\0\($0.2)\0\($0.3)" }).joined(separator: "\0").data(using: .utf8)!
    }
    
    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        userData.removeAll()
        if let userContent = contents as? Data {
            let items = String(bytes: userContent, encoding: .utf8)?.components(separatedBy: "\0") ?? []
            for i in 0..<items.count/4 {
                userData.append((items[i*4], items[i*4+1], items[i*4+2], items[i*4+3]))
            }
        }
    }
}

public struct RemoteDataDTO: Sendable, Identifiable, Hashable {
    public let cdate: Date?
    public let ext: String?
    public let folder: Bool
    public let hashstr: String?
    public let id: String?
    public let mdate: Date?
    public let name: String?
    public let parent: String?
    public let parentDate: Date?
    public let path: String?
    public let size: Int64
    public let storage: String?
    public let subend: Int64
    public let subid: String?
    public let subinfo: String?
    public let substart: Int64
    public let baseStorage: String?
    public let baseId: String?
}

public class dataItems {
    public func list(storage: String, targetID: String, force: Bool = false) async -> [RemoteDataDTO] {
        guard let service = await CloudFactory.shared.storageList.get(storage) else {
            return []
        }
        if targetID == "" {
            if force {
                await service.list(fileId: "")
            }
            let items = await CloudFactory.shared.data.listData(storage: storage, parentID: "")
            if items.isEmpty, !force {
                await service.list(fileId: "")
                return await CloudFactory.shared.data.listData(storage: storage, parentID: "")
            }
            return items
        }
        if let itemdata = await getData(storage: storage, fileId: targetID) {
            if force {
                await RemoteItem.removeSubitem(storage: storage, id: targetID)
            }
            if let item = await itemdata.getItem() {
                return await item.list(force: force)
            }
            return []
        }
        else {
            let comp = targetID.components(separatedBy: "\t")
            if force {
                await service.list(fileId: comp[0])
            }
            var results = await CloudFactory.shared.data.listData(storage: storage, parentID: comp[0])
            if results.isEmpty, !force {
                await service.list(fileId: comp[0])
                results = await CloudFactory.shared.data.listData(storage: storage, parentID: comp[0])
            }
            for i in 1..<comp.count {
                results = await list(storage: storage, targetID: comp[0..<i].joined(separator: "\t"), force: force)
            }
            return results
        }
    }
    
    public func listData(storage: String, parentID: String) async -> [RemoteDataDTO] {
        let viewContext = self.backgroundContext
        return await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "parent == %@ && storage == %@", parentID, storage)
            fetchRequest.sortDescriptors = [
                NSSortDescriptor(key: "folder", ascending: false),
                NSSortDescriptor(key: "name", ascending: true)
            ]
            
            do {
                let results = try viewContext.fetch(fetchRequest)
                
                let items = results.map { result in
                    RemoteDataDTO(
                        cdate: result.cdate,
                        ext: result.ext,
                        folder: result.folder,
                        hashstr: result.hashstr,
                        id: result.id,
                        mdate: result.mdate,
                        name: result.name,
                        parent: result.parent,
                        parentDate: result.parentDate,
                        path: result.path,
                        size: result.size,
                        storage: result.storage,
                        subend: result.subend,
                        subid: result.subid,
                        subinfo: result.subinfo,
                        substart: result.substart,
                        baseStorage: result.baseStorage,
                        baseId: result.baseId,
                    )
                }
                guard NameSealer.shared.protects(storage) else { return items }
                // the database sorted these by the sealed name
                return items.sorted { ($0.folder ? 0 : 1, $0.name ?? "") < ($1.folder ? 0 : 1, $1.name ?? "") }
            } catch {
                print("Failed to fetch listData: \(error)")
                return []
            }
        }
    }
    
    // A playlist entry keeps its folder chain (the IDs from the root down to its parent folder) in its path field:
    // path + "\u{1}" + id1 + "\u{1}" + id2 ... (path + "\u{1}" for an item at the root).
    // With it a device that has not opened those folders can still find the item, by listing them from the top.
    // Older versions do not read the path field and keep it as it is.
    static let playlistChainSeparator = "\u{1}"

    // the folder chain of a playlist path field, nil for an entry made before the chain was kept
    public func playlistChain(_ field: String) -> [String]? {
        let comp = field.components(separatedBy: Self.playlistChainSeparator)
        guard comp.count > 1 else { return nil }
        return comp.dropFirst().filter { !$0.isEmpty }
    }

    public func playlistField(path: String, chain: [String]) -> String {
        let plainPath = path.components(separatedBy: Self.playlistChainSeparator).first ?? path
        return ([plainPath] + chain).joined(separator: Self.playlistChainSeparator) + (chain.isEmpty ? Self.playlistChainSeparator : "")
    }

    // The path field with the names of the locations changed: "<location>:/path", then the ids of the folder chain
    private func playlistField(_ field: String, name: (String) -> String, id: (String) -> String) -> String {
        var parts = field.components(separatedBy: Self.playlistChainSeparator)
        if let end = parts[0].range(of: ":/") {
            parts[0].replaceSubrange(..<end.lowerBound, with: name(String(parts[0][..<end.lowerBound])))
        }
        for i in parts.indices.dropFirst() {
            parts[i] = id(parts[i])
        }
        return parts.joined(separator: Self.playlistChainSeparator)
    }

    // The folder chain of an item from the parents in the local cache; nil when one of them is not cached.
    public func folderChain(storage: String, fileId: String) async -> [String]? {
        var chain: [String] = []
        var current = fileId
        for _ in 0..<256 {
            guard let data = await getData(storage: storage, fileId: current) else { return nil }
            let parent = data.parent ?? ""
            if parent.isEmpty {
                return chain.reversed()
            }
            chain.append(parent)
            current = parent
        }
        return nil
    }

    // Find a playlist item. When it is not cached here, list its folders from the top (or from the deepest one cached).
    public func getPlaylistItem(storage: String, fileId: String, field: String) async -> RemoteDataDTO? {
        if let item = await getData(storage: storage, fileId: fileId) {
            return item
        }
        guard let chain = playlistChain(field) else {
            return nil
        }
        // listing targets[j] brings targets[j+1] (or the item itself, for the last one) into the cache
        let targets = [""] + chain
        var start = 0
        for i in stride(from: chain.count - 1, through: 0, by: -1) {
            if await getData(storage: storage, fileId: chain[i]) != nil {
                start = i + 1
                break
            }
        }
        for j in start..<targets.count {
            _ = await list(storage: storage, targetID: targets[j])
        }
        if let item = await getData(storage: storage, fileId: fileId) {
            return item
        }
        // the cached listing of its folder may be old
        _ = await list(storage: storage, targetID: targets[targets.count - 1], force: true)
        return await getData(storage: storage, fileId: fileId)
    }

    public func getPlaylists() async -> [String] {
        let url: URL
        if UserDefaults.standard.bool(forKey: "cloudPlaylist"), FileManager.default.ubiquityIdentityToken != nil {
            if let playlist = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(component: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist
            }
            else {
                return []
            }
        }
        else {
            if let playlist = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist
            }
            else {
                return []
            }
        }
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false)) else {
            return []
        }
        return dirs.sorted(using: .localizedStandard)
    }
    
    public func getPlaylist(playlistName: String) async -> [(String, String, String, String)] {
        let url: URL
        if UserDefaults.standard.bool(forKey: "cloudPlaylist"), FileManager.default.ubiquityIdentityToken != nil {
            if let playlist = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(component: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return []
            }
        }
        else {
            if let playlist = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return []
            }
        }
        let playlistFile = PlaylistDocument(fileURL: url)
        guard await playlistFile.open() else {
            return []
        }
        let data = playlistFile.userData
        if playlistFile.documentState == .inConflict {
            let currentVersion = NSFileVersion.currentVersionOfItem(at: url)
            try? NSFileVersion.removeOtherVersionsOfItem(at: url)
            currentVersion?.isResolved = true
        }
        await playlistFile.close()
        let names = LocationNames()
        return data.map { item in
            (names.current(item.0), names.currentID(item.1), playlistField(item.2, name: names.current, id: names.currentID), item.3)
        }
    }
    
    public func setPlaylist(playlistName: String, items: [(String, String, String, String)]) async {
        let url: URL
        if UserDefaults.standard.bool(forKey: "cloudPlaylist"), FileManager.default.ubiquityIdentityToken != nil {
            if let playlist = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(component: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return
            }
        }
        else {
            if let playlist = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return
            }
        }
        let names = LocationNames()
        let playlistFile = PlaylistDocument(fileURL: url, userData: items.map { item in
            (names.stored(item.0), names.storedID(item.1), playlistField(item.2, name: names.stored, id: names.storedID), item.3)
        })
        await playlistFile.save(to: url, for: .forOverwriting)
        if playlistFile.documentState == .inConflict {
            let currentVersion = NSFileVersion.currentVersionOfItem(at: url)
            try? NSFileVersion.removeOtherVersionsOfItem(at: url)
            currentVersion?.isResolved = true
        }
        await playlistFile.close()
    }
    
    public func deletePlaylist(playlistName: String) async {
        let url: URL
        if UserDefaults.standard.bool(forKey: "cloudPlaylist"), FileManager.default.ubiquityIdentityToken != nil {
            if let playlist = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(component: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return
            }
        }
        else {
            if let playlist = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Playlist") {
                try? FileManager.default.createDirectory(at: playlist, withIntermediateDirectories: true)
                url = playlist.appending(component: playlistName)
            }
            else {
                return
            }
        }
        try? FileManager.default.removeItem(at: url)
    }
    
    public func getImage(storage: String, parentId: String, baseName: String) async -> RemoteDataDTO? {
        let viewContext = self.backgroundContext
        return await viewContext.perform {
            guard let results = try? RemoteData.items(in: viewContext, parent: parentId, storage: storage, name: baseName, orStartingWith: true) else {
                return nil
            }
            
            let targetExtensions = [".jpg", ".jpeg", ".png", ".tif", ".tiff", ".bmp"]
            var targetImage: RemoteData? = nil
            for ext in targetExtensions {
                if let img = results.first(where: { ($0.name ?? "").lowercased().hasSuffix(ext) }) {
                    targetImage = img
                    break
                }
            }
            
            guard let result = targetImage else {
                return nil
            }
            
            return RemoteDataDTO(
                cdate: result.cdate,
                ext: result.ext,
                folder: result.folder,
                hashstr: result.hashstr,
                id: result.id,
                mdate: result.mdate,
                name: result.name,
                parent: result.parent,
                parentDate: result.parentDate,
                path: result.path,
                size: result.size,
                storage: result.storage,
                subend: result.subend,
                subid: result.subid,
                subinfo: result.subinfo,
                substart: result.substart,
                baseStorage: result.baseStorage,
                baseId: result.baseId,
            )
        }
    }
    
    public func getData(storage: String, fileId: String) async -> RemoteDataDTO? {
        let context = self.backgroundContext
        return await context.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            if let result = (try? context.fetch(fetchRequest))?.first {
                return RemoteDataDTO(
                    cdate: result.cdate,
                    ext: result.ext,
                    folder: result.folder,
                    hashstr: result.hashstr,
                    id: result.id,
                    mdate: result.mdate,
                    name: result.name,
                    parent: result.parent,
                    parentDate: result.parentDate,
                    path: result.path,
                    size: result.size,
                    storage: result.storage,
                    subend: result.subend,
                    subid: result.subid,
                    subinfo: result.subinfo,
                    substart: result.substart,
                    baseStorage: result.baseStorage,
                    baseId: result.baseId
                )
            }
            return nil
        }
    }
    
    public func getData(path: String) async -> RemoteDataDTO? {
        let context = self.backgroundContext
        return await context.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = RemoteData.predicate(path: path)
            fetchRequest.fetchLimit = 1
            if let result = (try? context.fetch(fetchRequest))?.first {
                return RemoteDataDTO(
                    cdate: result.cdate,
                    ext: result.ext,
                    folder: result.folder,
                    hashstr: result.hashstr,
                    id: result.id,
                    mdate: result.mdate,
                    name: result.name,
                    parent: result.parent,
                    parentDate: result.parentDate,
                    path: result.path,
                    size: result.size,
                    storage: result.storage,
                    subend: result.subend,
                    subid: result.subid,
                    subinfo: result.subinfo,
                    substart: result.substart,
                    baseStorage: result.baseStorage,
                    baseId: result.baseId
                )
            }
            return nil
        }
    }
    
    public func clearAllData() async throws {
        let context = self.backgroundContext
        try await context.perform {
            let fetchRequest = NSFetchRequest<NSFetchRequestResult>(entityName: "RemoteData")
            let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest)
            batchDeleteRequest.resultType = .resultTypeObjectIDs
            
            let result = try context.execute(batchDeleteRequest) as? NSBatchDeleteResult
            let objectIDArray = result?.result as? [NSManagedObjectID] ?? []
            
            let changes = [NSDeletedObjectsKey: objectIDArray]
            NSManagedObjectContext.mergeChanges(fromRemoteContextSave: changes, into: [context])
        }
    }
    
    /// To be called at the start of the app, when the locations are known.
    func sealNames(of locations: [String]) async {
        let context = self.backgroundContext
        let isNewKey = NameSealer.shared.makeKeyIfMissing()
        if isNewKey {
            await context.perform {
                try? RemoteData.deleteSealed(in: context)
            }
        }
        guard !locations.isEmpty else { return }
        Task.detached(priority: .utility) {
            await context.perform {
                try? RemoteData.sealPlain(of: locations, in: context)
            }
        }
    }

    /// Forgets the items of all other locations
    func keepOnly(locations: [String]) async {
        let context = self.backgroundContext
        await context.perform {
            let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            request.predicate = NSPredicate(format: "NOT (storage IN %@)", locations)
            guard let items = try? context.fetch(request), !items.isEmpty else { return }
            for item in items {
                context.delete(item)
            }
            try? context.save()
        }
    }

    // MARK: - Core Data stack
    public lazy var persistentContainer = NSPersistentContainer.opened(name: "remote", inBackup: false)

    public lazy var backgroundContext = {
        let context = persistentContainer.newBackgroundContext()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        return context
    }()
}

extension NSPersistentContainer {
    /// Opens a store of the app. The app must start whatever the state of the file:
    /// - a damaged file, or one of an unknown version, is set aside as "<name>.unreadable" and a new one is made
    /// - with any other error (disk full, device not unlocked since its start) the file is left alone, and the
    ///   app works in memory until its next start
    /// `inBackup`: false for what can be fetched again. It also keeps the decrypted names out of the backups.
    static func opened(name: String, inBackup: Bool) -> NSPersistentContainer {
        let modelURL = Bundle(for: CloudFactory.self).url(forResource: name, withExtension: "momd")!
        let container = NSPersistentContainer(name: name, managedObjectModel: NSManagedObjectModel(contentsOf: modelURL)!)
        let location = container.persistentStoreDescriptions.first!.url!
        let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "", category: "Database")
        
        if var error = container.load(NSPersistentStoreDescription(url: location)) {
            os_log("%{public}@", log: log, type: .error, "store \(name): \(error)")
            var opened = false
            if error.meansUnreadableStore {
                for suffix in ["", "-wal", "-shm"] {
                    let file = URL(fileURLWithPath: location.path(percentEncoded: false) + suffix)
                    let aside = file.deletingLastPathComponent().appendingPathComponent("\(name).unreadable.sqlite\(suffix)")
                    try? FileManager.default.removeItem(at: aside)
                    try? FileManager.default.moveItem(at: file, to: aside)
                }
                if let second = container.load(NSPersistentStoreDescription(url: location)) {
                    error = second
                    os_log("%{public}@", log: log, type: .error, "new store \(name): \(error)")
                }
                else {
                    opened = true
                }
            }
            if !opened {
                let memory = NSPersistentStoreDescription()
                memory.type = NSInMemoryStoreType
                _ = container.load(memory)
            }
        }
        if !inBackup {
            for suffix in ["", "-wal", "-shm"] {
                var file = URL(fileURLWithPath: location.path(percentEncoded: false) + suffix)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? file.setResourceValues(values)
            }
        }
        return container
    }
    
    private func load(_ description: NSPersistentStoreDescription) -> NSError? {
        // overwrites what is deleted or replaced: names saved in the clear before do not stay in the file
        if description.type == NSSQLiteStoreType {
            description.setValue("ON" as NSString, forPragmaNamed: "secure_delete")
        }
        description.shouldInferMappingModelAutomatically = true
        description.shouldMigrateStoreAutomatically = true
        persistentStoreDescriptions = [description]
        var result: NSError?
        // synchronous: shouldAddStoreAsynchronously is false by default
        loadPersistentStores { _, error in
            result = error as NSError?
        }
        return result
    }
}

private extension NSError {
    var meansUnreadableStore: Bool {
        // SQLITE_CORRUPT and SQLITE_NOTADB
        if let code = userInfo[NSSQLiteErrorDomain] as? Int, [11, 26].contains(code) {
            return true
        }
        return domain == NSCocoaErrorDomain && [
            NSFileReadCorruptFileError,
            NSPersistentStoreIncompatibleVersionHashError,
            NSMigrationMissingSourceModelError,
            NSMigrationMissingMappingModelError,
            NSInferredMappingModelError,
        ].contains(code)
    }
}
