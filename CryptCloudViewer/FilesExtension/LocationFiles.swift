//
//  LocationFiles.swift
//  FilesExtension
//

import FileProvider
import Foundation
import RemoteCloud
import UniformTypeIdentifiers
import os

/// The files of one location for the system: reads and changes them in the location, and keeps the journal.
actor LocationFiles {
    private static let log = Logger(subsystem: "info.lithium03.ccViewer.FilesExtension", category: "files")
    
    // The system can make several extension objects for a location; they must not have a journal each.
    private static let lock = NSLock()
    private static var open: [String: LocationFiles] = [:]
    
    static func files(of domain: NSFileProviderDomain) -> LocationFiles {
        lock.withLock {
            let id = domain.identifier.rawValue
            if let files = open[id] {
                return files
            }
            let files = LocationFiles(domain: domain)
            open[id] = files
            return files
        }
    }
    
    /// One file at a time, for all locations: the system ends the extension at about 20 MB of memory
    private static let transfers = Semaphore(value: 1)
    
    private let domain: NSFileProviderDomain
    private let manager: NSFileProviderManager?
    private var openJournal: FileJournal?
    private var isReadOnly: Bool?
    
    private init(domain: NSFileProviderDomain) {
        self.domain = domain
        manager = NSFileProviderManager(for: domain)
    }
    
    // MARK: - journal
    
    private static let directory = URL.applicationSupportDirectory.appending(path: "Files", directoryHint: .isDirectory)
    
    private func journal() throws -> FileJournal {
        if let openJournal {
            return openJournal
        }
        var directory = Self.directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        
        let shared = Set(FilesAccess.sharedLocations.map(FilesAccess.domainIdentifier(for:)))
        if shared.contains(domain.identifier.rawValue) {
            for old in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            where !shared.contains(where: { old.hasPrefix($0) }) {
                // a location that is not shown any more
                try? FileManager.default.removeItem(at: directory.appending(path: old))
            }
        }
        
        let file = directory.appending(path: "\(domain.identifier.rawValue).sqlite")
        do {
            openJournal = try FileJournal(path: file.path)
        }
        catch {
            // the system reads everything again when it meets another journal
            Self.log.error("a new journal: \(String(describing: error))")
            for ending in ["", "-journal", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: file.path + ending)
            }
            openJournal = try FileJournal(path: file.path)
        }
        return openJournal!
    }
    
    // MARK: - location
    
    private func location(again: Bool = false) async throws -> String {
        // also when the device was not unlocked since its start: the system tries again later
        guard let name = await FilesAccess.location(domain: domain.identifier.rawValue, again: again) else {
            throw NSFileProviderError(.serverUnreachable)
        }
        if isReadOnly == nil || again {
            isReadOnly = await FilesAccess.isReadOnly(name)
        }
        return name
    }
    
    private func storage() async throws -> (name: String, storage: any RemoteStorage) {
        let name = try await location()
        guard let storage = await CloudFactory.shared.storageList.get(name) else { throw NSFileProviderError(.serverUnreachable) }
        return (name, storage)
    }
    
    private func forWriting() async throws -> (name: String, storage: any RemoteStorage) {
        let result = try await storage()
        guard isReadOnly == false else { throw CocoaError(.fileWriteNoPermission) }
        return result
    }
    
    private func item(_ node: FileNode) -> FileItem {
        FileItem(node, isReadOnly: isReadOnly ?? false)
    }
    
    private func remoteId(of folder: String) throws -> String {
        guard folder != "" else { return "" }
        guard let node = try journal().node(folder), node.folder else { throw NSFileProviderError(.noSuchItem) }
        return node.remoteId
    }
    
    // MARK: - listing
    
    private var listedAt: [String: Date] = [:]
    private var listing: [String: Task<Void, Error>] = [:]
    /// counts the changes made from here to what is in a folder
    private var edits: [String: Int] = [:]
    
    /// Makes sure that what is known about a folder is not older than that
    private func refresh(_ folder: String, olderThan age: TimeInterval) async throws {
        if let date = listedAt[folder], -date.timeIntervalSinceNow < age {
            return
        }
        if let task = listing[folder] {
            return try await task.value
        }
        let task = Task { try await list(folder) }
        listing[folder] = task
        defer {
            listing[folder] = nil
        }
        try await task.value
    }
    
    private func list(_ folder: String) async throws {
        for _ in 0..<3 {
            let before = edits[folder] ?? 0
            let items = try await contents(of: folder)
            // a listing that was on its way during a change can show the folder without it
            guard edits[folder] ?? 0 == before else { continue }
            let isChanged = try journal().setChildren(of: folder, to: items)
            listedAt[folder] = Date()
            if isChanged {
                signal()
            }
            return
        }
        throw NSFileProviderError(.serverUnreachable)
    }
    
    private func contents(of folder: String) async throws -> [RemoteFile] {
        let name = try await location()
        let remoteId = try remoteId(of: folder)
        if remoteId != "", await CloudFactory.shared.data.getData(storage: name, fileId: remoteId) == nil,
           let parent = try journal().node(folder)?.parent {
            // the framework needs to know the folder to find its content
            try await refresh(parent, olderThan: 0)
        }
        var items = await FilesAccess.list(location: name, folder: remoteId)
        if items == nil, await FilesAccess.needsSignIn(name) {
            // the app may have a newer sign-in
            _ = try await location(again: true)
            items = await FilesAccess.list(location: name, folder: remoteId)
            if items == nil, await FilesAccess.needsSignIn(name) {
                throw NSFileProviderError(.notAuthenticated)
            }
        }
        guard let items else {
            // it may be gone
            if let parent = try journal().node(folder)?.parent {
                try await refresh(parent, olderThan: 5)
                _ = try self.remoteId(of: folder)
            }
            throw NSFileProviderError(.serverUnreachable)
        }
        return items.compactMap(Self.file)
    }
    
    private static func file(_ item: RemoteDataDTO) -> RemoteFile? {
        guard let id = item.id, let name = item.name else { return nil }
        return RemoteFile(remoteId: id, name: name, folder: item.folder, size: item.size, date: item.mdate, hash: item.hashstr == "" ? nil : item.hashstr)
    }
    
    /// Tells the system that it should ask for changes
    private func signal() {
        manager?.signalEnumerator(for: .workingSet) { error in
            if let error {
                Self.log.error("signal: \(String(describing: error))")
            }
        }
    }
    
    // MARK: - for the enumerators
    
    enum Container {
        case folder(String)
        /// everything that is known: what the system calls the working set
        case all
    }
    
    func items(of container: Container, after id: String?, limit: Int) async throws -> (items: [FileItem], last: String?) {
        var folder: String?
        if case .folder(let id) = container {
            folder = id
        }
        if let folder, id == nil {
            try await refresh(folder, olderThan: 5)
        }
        else {
            _ = try await location()
        }
        let nodes = try journal().items(of: folder, after: id ?? "", limit: limit)
        return (nodes.map(item), nodes.count < limit ? nil : nodes.last?.id)
    }
    
    /// nil: the system has to read everything again
    func changes(in container: Container, since anchor: Data, limit: Int) async throws -> (updated: [FileItem], removed: [String], anchor: Data, isLast: Bool)? {
        switch container {
        case .folder(let folder):
            try await refresh(folder, olderThan: 5)
        case .all:
            _ = try await location()
            for folder in try journal().recentFolders(8) {
                do {
                    try await refresh(folder, olderThan: 60)
                }
                catch let error as NSFileProviderError where error.code == .notAuthenticated {
                    throw error
                }
                catch let error as NSFileProviderError where error.code == .noSuchItem {
                    continue
                }
                catch {
                    // the others would fail as well
                    break
                }
            }
        }
        guard let changes = try journal().changes(since: anchor, limit: limit) else { return nil }
        return (changes.updated.map(item), changes.removed, changes.anchor, changes.isLast)
    }
    
    func anchor() throws -> Data {
        try journal().anchor
    }
    
    func item(for identifier: NSFileProviderItemIdentifier) async throws -> FileItem {
        _ = try await location()
        if identifier == .rootContainer {
            return .root(name: domain.displayName, isReadOnly: isReadOnly ?? false)
        }
        guard let node = try journal().node(identifier.rawValue) else { throw NSFileProviderError(.noSuchItem) }
        return item(node)
    }
    
    // MARK: - reading
    
    func fetch(_ id: String, progress: Progress) async throws -> (URL, FileItem) {
        guard let known = try journal().node(id), !known.folder else { throw NSFileProviderError(.noSuchItem) }
        try await refresh(known.parent, olderThan: 60)
        guard let node = try journal().node(id) else { throw NSFileProviderError(.noSuchItem) }
        guard let manager else { throw NSFileProviderError(.serverUnreachable) }
        let name = try await location()
        let url = try manager.temporaryDirectoryURL().appending(path: UUID().uuidString)
        do {
            try await Self.transfer(progress) {
                try await Self.download(location: name, file: node.remoteId, to: url, progress: progress)
            }
        }
        catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        // some services tell the size of a file only when it is read
        if let item = await CloudFactory.shared.data.getData(storage: name, fileId: node.remoteId), let file = Self.file(item),
           file.size != node.size, let current = try journal().node(id) {
            return (url, self.item(try journal().replace(current, with: file, parent: current.parent)))
        }
        return (url, item(node))
    }
    
    private static func transfer(_ progress: Progress, _ work: () async throws -> Void) async throws {
        while await transfers.wait(timeout: .seconds(1)) == .timeout {
            if progress.isCancelled {
                throw CancellationError()
            }
        }
        defer {
            Task { await transfers.signal() }
        }
        try await work()
    }
    
    private static func download(location: String, file: String, to url: URL, progress: Progress) async throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: url)
        defer {
            try? handle.close()
        }
        guard let stream = await FilesAccess.open(location: location, file: file) else { throw NSFileProviderError(.serverUnreachable) }
        defer {
            Task { await stream.release() }
        }
        let size = stream.size
        progress.totalUnitCount = max(size, 1)
        var position: Int64 = 0
        while position < size {
            guard !progress.isCancelled else { throw CancellationError() }
            guard let data = try await stream.read(position: position, length: Int(min(256 * 1024, size - position))), !data.isEmpty else {
                throw NSFileProviderError(.serverUnreachable)
            }
            try handle.write(contentsOf: data)
            position += Int64(data.count)
            progress.completedUnitCount = position
        }
    }
    
    // MARK: - changes
    
    func create(_ template: NSFileProviderItem, contents: URL?, mayExist: Bool, progress: Progress) async throws -> FileItem? {
        let isFolder = template.contentType?.conforms(to: .directory) ?? false
        guard template.contentType != .symbolicLink, template.contentType != .aliasFile else { throw CocoaError(.featureUnsupported) }
        let (_, storage) = try await forWriting()
        let parent = FileItem.id(template.parentItemIdentifier), name = template.filename
        try await refresh(parent, olderThan: 5)
        let folderId = try remoteId(of: parent)
        
        if let existing = try journal().child(of: parent, named: name) {
            let size = contents.flatMap(Self.size) ?? template.documentSize??.int64Value
            if mayExist, existing.folder == isFolder, isFolder || size == nil || size == existing.size {
                return item(existing)
            }
            throw NSError.fileProviderErrorForCollision(with: item(existing))
        }
        // The system has a name without content from an earlier time, and the location does not have it
        if mayExist, !isFolder, contents == nil {
            return nil
        }
        
        let file: RemoteFile
        if isFolder {
            guard let id = await storage.mkdir(parentId: folderId, newname: name) else { throw await failure() }
            file = await stored(id, fallback: RemoteFile(remoteId: id, name: name, folder: true, size: 0))
        }
        else {
            file = try await upload(contents, as: name, to: folderId, progress: progress)
        }
        edits[parent, default: 0] += 1
        return item(try journal().add(file, parent: parent, uploaded: !isFolder))
    }
    
    /// - Returns: the item, and whether the system has to read its content again
    func modify(_ id: String, to template: NSFileProviderItem, base: NSFileProviderItemVersion, fields: NSFileProviderItemFields, contents: URL?,
                progress: Progress) async throws -> (FileItem, fetch: Bool) {
        let isRenamed = fields.contains(.filename), isMoved = fields.contains(.parentItemIdentifier), isWritten = fields.contains(.contents)
        guard let known = try journal().node(id) else { throw NSFileProviderError(.noSuchItem) }
        guard isRenamed || isMoved || isWritten else {
            _ = try await location()
            return (item(known), false)
        }
        _ = try await forWriting()
        try await refresh(known.parent, olderThan: 5)
        guard var node = try journal().node(id) else { throw NSFileProviderError(.noSuchItem) }
        
        let parent = isMoved ? FileItem.id(template.parentItemIdentifier) : node.parent
        let name = isRenamed ? template.filename : node.name
        if parent != node.parent || name != node.name {
            if parent != node.parent {
                try await refresh(parent, olderThan: 5)
                _ = try remoteId(of: parent)
            }
            if let other = try journal().child(of: parent, named: name, except: id) {
                throw NSError.fileProviderErrorForCollision(with: item(other))
            }
            var needsName = name != node.name
            if needsName, try parent == node.parent || journal().child(of: parent, named: node.name, except: id) != nil {
                // before the move, where it would meet another one of its old name
                node = try await rename(node, to: name)
                needsName = false
            }
            if parent != node.parent {
                node = try await move(node, to: parent)
            }
            if needsName {
                node = try await rename(node, to: name)
            }
        }
        
        guard isWritten, !node.folder else {
            return (item(node), false)
        }
        guard base.contentVersion == FileItem.contentVersion(node) else {
            // Someone else has changed the file. Theirs keeps the name, and this one is stored next to it.
            let folder = try remoteId(of: node.parent)
            let copy = FileJournal.shownName(node.name, taken: try names(in: node.parent))
            let file = try await upload(contents, as: copy, to: folder, progress: progress)
            edits[node.parent, default: 0] += 1
            _ = try journal().add(file, parent: node.parent, uploaded: true)
            signal()
            return (item(node), true)
        }
        return (item(try await write(contents, over: node, progress: progress)), false)
    }
    
    func delete(_ id: String, base: NSFileProviderItemVersion, isRecursive: Bool) async throws {
        guard let known = try journal().node(id) else { return }
        let (_, storage) = try await forWriting()
        try await refresh(known.parent, olderThan: 5)
        guard let node = try journal().node(id) else { return }
        if node.folder {
            if !isRecursive {
                try await refresh(id, olderThan: 0)
                guard try journal().items(of: id, after: "", limit: 1).isEmpty else { throw NSFileProviderError(.directoryNotEmpty) }
            }
        }
        else if base.contentVersion != FileItem.contentVersion(node) {
            throw NSError.fileProviderErrorForRejectedDeletion(of: item(node))
        }
        guard await storage.delete(fileId: node.remoteId) else { throw await failure() }
        edits[node.parent, default: 0] += 1
        try journal().remove(id)
    }
    
    private func names(in folder: String) throws -> Set<String> {
        Set(try journal().children(of: folder).map(\.name))
    }
    
    private func rename(_ node: FileNode, to name: String) async throws -> FileNode {
        let (_, storage) = try await forWriting()
        guard let id = await storage.rename(fileId: node.remoteId, newname: name) else { throw await failure() }
        return try await take(id, of: node, name: name, parent: node.parent)
    }
    
    private func move(_ node: FileNode, to parent: String) async throws -> FileNode {
        let (_, storage) = try await forWriting()
        let from = try remoteId(of: node.parent), to = try remoteId(of: parent)
        guard let id = await storage.move(fileId: node.remoteId, fromParent: from, toParent: to) else { throw await failure() }
        edits[node.parent, default: 0] += 1
        return try await take(id, of: node, name: node.remoteName, parent: parent)
    }
    
    /// Takes over what became of an item, and keeps its id
    private func take(_ remoteId: String, of node: FileNode, name: String, parent: String) async throws -> FileNode {
        let fallback = RemoteFile(remoteId: remoteId, name: name, folder: node.folder, size: node.size, date: node.date, hash: node.hash)
        let file = await stored(remoteId, fallback: fallback)
        edits[parent, default: 0] += 1
        return try journal().replace(node, with: file, parent: parent)
    }
    
    private func stored(_ remoteId: String, fallback: RemoteFile) async -> RemoteFile {
        guard let name = try? await location(), let item = await CloudFactory.shared.data.getData(storage: name, fileId: remoteId) else { return fallback }
        return Self.file(item) ?? fallback
    }
    
    /// Replaces the content of a file. The old one is deleted only when the new one is stored.
    private func write(_ contents: URL?, over node: FileNode, progress: Progress) async throws -> FileNode {
        let (_, storage) = try await forWriting()
        let folder = try remoteId(of: node.parent)
        let interim = FileJournal.shownName(node.name, taken: try names(in: node.parent))
        var file = try await upload(contents, as: interim, to: folder, progress: progress)
        guard await storage.delete(fileId: node.remoteId) else {
            let error = await failure()
            _ = await storage.delete(fileId: file.remoteId)
            throw error
        }
        // When this fails the file has the other name, which the system then shows
        if let id = await storage.rename(fileId: file.remoteId, newname: node.remoteName) {
            file.remoteId = id
            file.name = node.remoteName
            file = await stored(id, fallback: file)
        }
        edits[node.parent, default: 0] += 1
        return try journal().replace(node, with: file, parent: node.parent, uploaded: true)
    }
    
    private static func size(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
    }
    
    private func upload(_ contents: URL?, as name: String, to folder: String, progress: Progress) async throws -> RemoteFile {
        let (_, storage) = try await forWriting()
        // the framework deletes what it has sent, and this file belongs to the system
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: copy)
        }
        if let contents {
            try FileManager.default.copyItem(at: contents, to: copy)
        }
        else {
            try Data().write(to: copy)
        }
        let size = Self.size(copy) ?? 0
        var id: String?
        try await Self.transfer(progress) {
            id = try await storage.upload(parentId: folder, uploadname: name, target: copy) { done, total in
                guard !progress.isCancelled else { throw CancellationError() }
                progress.totalUnitCount = max(total, 1)
                progress.completedUnitCount = min(done, total)
            }
        }
        guard let id else { throw progress.isCancelled ? CancellationError() : await failure() }
        return await stored(id, fallback: RemoteFile(remoteId: id, name: name, folder: false, size: size, date: Date()))
    }
    
    /// The framework does not tell why something did not work. The system tries again after these.
    private func failure() async -> Error {
        if let name = try? await location(), await FilesAccess.needsSignIn(name) {
            return NSFileProviderError(.notAuthenticated)
        }
        return NSFileProviderError(.serverUnreachable)
    }
}
