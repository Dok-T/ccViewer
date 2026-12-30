//
//  ChunkerStorage.swift
//  RemoteCloud
//
//  Large files in several parts, in the format of rclone's chunker: https://rclone.org/chunker/
//

import AuthenticationServices
import CryptoKit
import Foundation
import SwiftUI

struct ChunkerSettings: Codable, Equatable {
    var chunkSize: Int64 = 2 << 30
    var pattern = ChunkFormat.defaultPattern
    var startFrom = 1
    /// a small file with the size and the hash next to the parts ("simplejson"); without it, meta_format is "none"
    var metadata = true
}

struct ChunkerSetupView: View {
    let callback: (ChunkerSettings) async -> Void
    let onDismiss: () -> Void
    
    @State private var settings = ChunkerSettings()
    @State private var ok = false
    
    private static let sizes: [Int64] = [50 << 20, 100 << 20, 250 << 20, 500 << 20, 1 << 30, 2 << 30, 4 << 30]
    
    private var usable: Bool {
        ChunkFormat(pattern: settings.pattern, startFrom: settings.startFrom) != nil
    }
    
    var body: some View {
        ZStack {
            Form {
                Section {
                    Picker("Split files larger than", selection: $settings.chunkSize) {
                        ForEach(Self.sizes, id: \.self) { size in
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: size, countStyle: .binary))
                        }
                    }
                } footer: {
                    Text("Large files are uploaded in parts of this size and shown as one file. rclone reads them with its chunker.")
                }
                Section {
                    TextField("Name of the parts", text: $settings.pattern)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Stepper(value: $settings.startFrom, in: 0...1) {
                        Text("Number of the first part: \(settings.startFrom)")
                    }
                    Toggle("Keep a file with size and hash", isOn: $settings.metadata)
                } header: {
                    Text("Same as in rclone")
                } footer: {
                    if usable {
                        Text("Change these only if your rclone configuration has other values.")
                    } else {
                        Text("The name starts with * and has the number as one group of #, for example *.rclone_chunk.###")
                            .foregroundStyle(.red)
                    }
                }
                Button("Select root folder") {
                    ok = true
                    Task {
                        await callback(settings)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!usable)
            }
            .disabled(ok)
            
            if ok {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .navigationTitle(Text(verbatim: CloudFactory.getServiceDisplayName(service: .Chunker)))
        .onDisappear {
            if ok { return }
            onDismiss()
        }
    }
}

public class ChunkerStorage: LayeredStorage {
    private var settings = ChunkerSettings()
    private var format = ChunkFormat()!
    
    private let lock = NSLock()
    /// split files by the id of their row
    private var known: [String: ChunkedFile] = [:]
    /// metadata files that were read and fit their parts, with the size they tell
    private var checked: [String: Int64] = [:]
    
    public override func getStorageType() -> CloudStorages {
        return .Chunker
    }
    
    public override init(name: String) async {
        await super.init(name: name)
        service = CloudFactory.getServiceName(service: .Chunker)
        if let text = await getKeyChain(key: "\(name)_chunker"), let saved = try? JSONDecoder().decode(ChunkerSettings.self, from: Data(text.utf8)) {
            use(saved)
        }
    }
    
    private func use(_ settings: ChunkerSettings) {
        guard let format = ChunkFormat(pattern: settings.pattern, startFrom: settings.startFrom) else { return }
        self.settings = settings
        self.format = format
    }
    
    public override func auth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void, webAuthenticationSession: WebAuthenticationSession, selectItem: @escaping () async -> (String, String)?) async -> Bool {
        await withCheckedContinuation { authContinuation in
            Task {
                let presented = await withCheckedContinuation { continuation in
                    callback(ChunkerSetupView(callback: { settings in
                        self.use(settings)
                        guard let text = try? JSONEncoder().encode(settings),
                              await super.auth(callback: callback, webAuthenticationSession: webAuthenticationSession, selectItem: selectItem) else {
                            authContinuation.resume(returning: false)
                            return
                        }
                        let saved = await self.setKeyChain(key: "\(self.storageName ?? "")_chunker", value: String(decoding: text, as: UTF8.self))
                        authContinuation.resume(returning: saved)
                    }, onDismiss: {
                        authContinuation.resume(returning: false)
                    }), continuation)
                }
                guard presented else {
                    authContinuation.resume(returning: false)
                    return
                }
            }
        }
    }
    
    public override func logout() async {
        if let name = storageName {
            _ = await delKeyChain(key: "\(name)_chunker")
        }
        await super.logout()
    }
    
    override func baseWasRenamed(from old: String, to new: String) async {
        await super.baseWasRenamed(from: old, to: new)
        forget()
    }
    
    // MARK: - listing
    
    /// where a folder of this storage is
    private func place(of folder: String) -> (storage: String, id: String) {
        folder == "" ? (baseRootStorage, baseRootFileId) : BaseID.split(folder)
    }
    
    private func files(in folder: (storage: String, id: String)) async -> [ChunkedFile] {
        ChunkedFile.join(await items(in: folder.storage, folder: folder.id), format: format, metadata: settings.metadata)
    }
    
    private func forget() {
        lock.withLock { known.removeAll() }
    }
    
    override func arranged(folder fileId: String) async -> [ListedItem] {
        forget()
        let place = place(of: fileId)
        return await files(in: place).map { file in
            ListedItem(id: BaseID.make(storage: place.storage, id: file.item.id), name: file.item.name, folder: file.item.folder,
                       size: file.item.size, date: file.item.date, baseStorage: place.storage, baseId: file.item.id)
        }
    }
    
    override func listChildren(fileId: String, path: String) async {
        await recoverBaseRootIfNeeded()
        let place = place(of: fileId)
        guard let s = await base(place.storage) else { return }
        let listed = await s.listConfirmed(fileId: place.id)
        await show(fileId)
        if listed {
            noteListed(fileId)
        }
    }
    
    /// What a row of this storage is made of
    private func file(_ fileId: String) async -> ChunkedFile? {
        if let file = lock.withLock({ known[fileId] }) {
            return file
        }
        let place = BaseID.split(fileId)
        guard let row = await CloudFactory.shared.data.getData(storage: place.storage, fileId: place.id) else { return nil }
        let found = await files(in: (place.storage, row.parent ?? "")).first { $0.item.id == place.id }
        if let found {
            lock.withLock { known[fileId] = found }
        }
        return found
    }
    
    // MARK: - reading
    
    override func readFile(fileId: String, start: Int64?, length: Int64?) async throws -> Data? {
        guard let file = await file(fileId), !file.parts.isEmpty else {
            return try await super.readFile(fileId: fileId, start: start, length: length)
        }
        guard let s = await base(BaseID.split(fileId).storage) else { return nil }
        try await check(file, on: s)
        var data = Data()
        for piece in file.pieces(start: start ?? 0, length: length) {
            guard let part = try await s.read(fileId: piece.part.id, start: piece.start, length: piece.length), part.count >= piece.length else {
                return nil
            }
            data.append(part.prefix(Int(piece.length)))
        }
        return data
    }
    
    /// The metadata tells the size and the number of parts: a part more or less, or one cut off, does not go unnoticed.
    private func check(_ file: ChunkedFile, on s: RemoteStorageBase) async throws {
        guard let main = file.metadata, lock.withLock({ checked[main.id] }) != file.item.size else { return }
        guard let data = try await s.read(fileId: main.id) else { throw URLError(.badServerResponse) }
        guard let metadata = ChunkMetadata(data), metadata.size == file.item.size, metadata.parts == file.parts.count else {
            throw LayerError.incomplete
        }
        lock.withLock { checked[main.id] = metadata.size }
    }
    
    // MARK: - changes
    
    public override func makeFolder(parentId: String, parentPath: String, newname: String) async -> String? {
        let place = place(of: parentId)
        guard let id = await base(place.storage)?.mkdir(parentId: place.id, newname: newname) else { return nil }
        await show(parentId)
        return BaseID.make(storage: place.storage, id: id)
    }
    
    override func deleteItem(fileId: String) async -> Bool {
        let place = BaseID.split(fileId)
        guard place.id != "", let s = await base(place.storage), let parent = await parent(of: fileId), let file = await file(fileId) else { return false }
        // the metadata last: as long as it is there, the file can be deleted again
        var done = true
        for item in file.files.reversed() where done {
            done = await s.delete(fileId: item.id)
        }
        await show(parent)
        return done
    }
    
    override func renameItem(fileId: String, newname: String) async -> String? {
        let place = BaseID.split(fileId)
        guard place.id != "", format.parse(newname) == nil,
              let s = await base(place.storage), let parent = await parent(of: fileId), let file = await file(fileId) else { return nil }
        let files = file.files
        let first = files.count - file.parts.count
        func name(_ index: Int) -> String {
            file.parts.isEmpty || index < first ? newname : format.name(of: newname, index: index - first)
        }
        let ids = await changeAll(files.map(\.id)) { index, id in
            await s.rename(fileId: id, newname: name(index))
        } back: { index, id in
            await s.rename(fileId: id, newname: files[index].name)
        }
        await show(parent)
        return ids.map { BaseID.make(storage: place.storage, id: $0[0]) }
    }
    
    override func changeTime(fileId: String, newdate: Date) async -> String? {
        let place = BaseID.split(fileId)
        guard place.id != "", let s = await base(place.storage), let parent = await parent(of: fileId) else { return nil }
        let id = await s.chagetime(fileId: place.id, newdate: newdate)
        await show(parent)
        return id.map { BaseID.make(storage: place.storage, id: $0) }
    }
    
    override func moveItem(fileId: String, fromParentId: String, toParentId: String) async -> String? {
        let place = BaseID.split(fileId)
        let from = self.place(of: fromParentId)
        let to = self.place(of: toParentId)
        guard place.id != "", let s = await base(place.storage), let file = await file(fileId) else { return nil }
        let ids = await changeAll(file.files.map(\.id)) { _, id in
            await s.move(fileId: id, fromParent: from.id, toParent: to.id)
        } back: { _, id in
            await s.move(fileId: id, fromParent: to.id, toParent: from.id)
        }
        await show(fromParentId)
        await show(toParentId)
        return ids.map { BaseID.make(storage: place.storage, id: $0[0]) }
    }
    
    // MARK: - upload
    
    override func uploadFile(parentId: String, uploadname: String, target: URL, progress: ((Int64, Int64) async throws -> Void)? = nil) async throws -> String? {
        defer {
            try? FileManager.default.removeItem(at: target)
        }
        guard format.parse(uploadname) == nil else { throw LayerError.partName }
        let place = place(of: parentId)
        guard let s = await base(place.storage) else { return nil }
        let size = (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        let old = await files(in: place).first { !$0.item.folder && $0.item.name == uploadname }
        
        let id: String
        // without metadata files, rclone gives small files the name of a part too
        if try size > settings.chunkSize || !settings.metadata || looksLikeMetadata(target, size: size) {
            id = try await uploadParts(of: target, size: size, name: uploadname, folder: place.id, to: s, over: old, progress: progress)
        } else {
            guard let new = try await s.upload(parentId: place.id, uploadname: uploadname, target: target, progress: progress) else { return nil }
            id = new
            // what is left of a split file it replaces
            if let old, !old.parts.isEmpty {
                for item in old.files where item.id != new {
                    _ = await s.delete(fileId: item.id)
                }
            }
        }
        await show(parentId)
        return BaseID.make(storage: place.storage, id: id)
    }
    
    /// Such a file alone would be taken for the metadata of a split file. In a part, it is not.
    private func looksLikeMetadata(_ file: URL, size: Int64) throws -> Bool {
        guard size <= ChunkMetadata.largest else { return false }
        return ChunkMetadata(try Data(contentsOf: file)) != nil
    }
    
    /// Like rclone: the parts get their names, and the file its metadata, after the last part has arrived.
    private func uploadParts(of target: URL, size: Int64, name: String, folder: String, to s: RemoteStorageBase, over old: ChunkedFile?, progress: ((Int64, Int64) async throws -> Void)?) async throws -> String {
        let mark = ChunkFormat.newUploadMark()
        var ids: [String] = []
        do {
            let source = try FileHandle(forReadingFrom: target)
            defer { try? source.close() }
            var hash = Insecure.MD5()
            var sent: Int64 = 0
            repeat {
                try Task.checkCancellation()
                let length = min(settings.chunkSize, size - sent)
                let part = try copyPart(from: source, length: length, hash: &hash)
                let before = sent
                let id = try await s.upload(parentId: folder, uploadname: format.name(of: name, index: ids.count, upload: mark), target: part) { done, _ in
                    try await progress?(before + min(done, length), size)
                }
                guard let id else { throw URLError(.badServerResponse) }
                ids.append(id)
                sent += length
            } while sent < size
            // from here on the old file is gone if something fails, as with rclone: both use the same names
            for item in old?.files.reversed() ?? [] {
                guard await s.delete(fileId: item.id) else { throw URLError(.badServerResponse) }
            }
            for index in ids.indices {
                guard let id = await s.rename(fileId: ids[index], newname: format.name(of: name, index: index)) else {
                    throw URLError(.badServerResponse)
                }
                ids[index] = id
            }
            guard settings.metadata else { return ids[0] }
            let md5 = hash.finalize().map { String(format: "%02x", $0) }.joined()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try ChunkMetadata(size: size, parts: ids.count, md5: md5).encoded().write(to: file)
            guard let id = try await s.upload(parentId: folder, uploadname: name, target: file) else { throw URLError(.badServerResponse) }
            return id
        } catch {
            // in a task of its own: after a cancel, requests from this one would end at once
            await Task { [ids] in
                for id in ids {
                    _ = await s.delete(fileId: id)
                }
            }.value
            throw error
        }
    }
    
    private func copyPart(from source: FileHandle, length: Int64, hash: inout Insecure.MD5) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            var left = length
            while left > 0 {
                let count = try autoreleasepool {
                    guard let data = try source.readPart(upToCount: Int(min(left, 4 << 20))), !data.isEmpty else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    hash.update(data: data)
                    try output.write(contentsOf: data)
                    return data.count
                }
                left -= Int64(count)
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return file
    }
}
