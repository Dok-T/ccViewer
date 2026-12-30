//
//  UnionStorage.swift
//  RemoteCloud
//
//  Several folders shown as one, after rclone's union: https://rclone.org/union/
//  Reading takes the first folder that has the file ("ff"), changes go to all copies ("epall"), and new files go to
//  the first folder that may be written to: how much space is free is not known for every storage.
//

import AuthenticationServices
import Foundation
import SwiftUI

struct UnionSetupView: View {
    struct Choice: Identifiable {
        let id = UUID()
        var member: UnionMember
        var path: String
    }
    
    /// lets the user choose a folder
    let choose: () async -> Choice?
    let callback: ([UnionMember]) async -> Void
    let onDismiss: () -> Void
    
    @State private var choices: [Choice] = []
    @State private var message: String?
    @State private var visible = false
    @State private var choosing = false
    @State private var ok = false
    
    var body: some View {
        ZStack {
            Form {
                Section {
                    ForEach($choices) { $choice in
                        VStack(alignment: .leading) {
                            Text(verbatim: choice.path)
                            Toggle("Read only", isOn: $choice.member.readOnly)
                        }
                    }
                    .onMove { choices.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { choices.remove(atOffsets: $0) }
                    Button("Add a folder") {
                        add()
                    }
                    .disabled(choosing)
                } header: {
                    HStack {
                        Text("Folders")
                        Spacer()
                        if !choices.isEmpty {
                            EditButton()
                                .textCase(nil)
                        }
                    }
                } footer: {
                    if let message {
                        Text(verbatim: message)
                            .foregroundStyle(.red)
                    } else {
                        Text("Two folders or more are shown as one. When a name is in several of them, the first folder wins. New files go to the first folder that is not read only.")
                    }
                }
                Button("Connect") {
                    ok = true
                    Task {
                        await callback(choices.map(\.member))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(choices.count < 2 || choosing)
            }
            .disabled(ok)
            
            if ok {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .navigationTitle(Text(verbatim: CloudFactory.getServiceDisplayName(service: .Union)))
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            // the folder selection covers this view
            if ok || choosing { return }
            onDismiss()
        }
    }
    
    private func add() {
        choosing = true
        message = nil
        Task {
            if let choice = await choose() {
                if choices.contains(where: { overlap($0.member, choice.member) }) {
                    message = String(localized: "This folder, or one around it or inside it, is already in the list.")
                } else {
                    choices.append(choice)
                }
            }
            // back here, or gone together with the selection
            for _ in 0..<20 where !visible {
                try? await Task.sleep(for: .milliseconds(100))
            }
            choosing = false
            if !visible {
                onDismiss()
            }
        }
    }
    
    private func overlap(_ a: UnionMember, _ b: UnionMember) -> Bool {
        guard a.storage == b.storage else { return false }
        return a.fileId == "" || b.fileId == "" || a.fileId == b.fileId
            || BaseID.splitChain(a.chain).contains(b.fileId) || BaseID.splitChain(b.chain).contains(a.fileId)
    }
}

public class UnionStorage: LayeredStorage {
    private var members: [UnionMember] = []
    
    private let lock = NSLock()
    /// where the items of the folders seen so far are, by the id of their row
    private var known: [String: [UnionItem.Copy]] = [:]
    
    override var baseStorages: [String] {
        members.reduce(into: []) { if !$0.contains($1.storage) { $0.append($1.storage) } }
    }
    
    public override func getStorageType() -> CloudStorages {
        return .Union
    }
    
    public override init(name: String) async {
        await super.init(name: name)
        service = CloudFactory.getServiceName(service: .Union)
        do {
            if let data = try await CloudFactory.shared.readKeyChain(key: "\(name)_union") {
                members = (try? JSONDecoder().decode([UnionMember].self, from: data)) ?? []
                baseRootUnreadable = members.isEmpty
            }
        } catch {
            baseRootUnreadable = true
        }
    }
    
    private func save() async -> Bool {
        guard let name = storageName, let data = try? JSONEncoder().encode(members) else { return false }
        return await setKeyChain(key: "\(name)_union", value: String(decoding: data, as: UTF8.self))
    }
    
    public override func auth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void, webAuthenticationSession: WebAuthenticationSession, selectItem: @escaping () async -> (String, String)?) async -> Bool {
        await withCheckedContinuation { authContinuation in
            Task {
                let presented = await withCheckedContinuation { continuation in
                    callback(UnionSetupView(choose: {
                        guard let (storage, fileId) = await selectItem() else { return nil }
                        let item = await CloudFactory.shared.data.getData(storage: storage, fileId: fileId)
                        let member = UnionMember(storage: storage, fileId: fileId, chain: await Self.traceRoot(storage: storage, fileId: fileId), readOnly: false)
                        return .init(member: member, path: item?.path ?? "\(storage):/")
                    }, callback: { members in
                        self.members = members
                        authContinuation.resume(returning: await self.save())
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
            _ = await delKeyChain(key: "\(name)_union")
        }
        await super.logout()
    }
    
    override func baseWasRenamed(from old: String, to new: String) async {
        for i in members.indices {
            members[i].fileId = BaseID.renaming(members[i].fileId, from: old, to: new)
            members[i].chain = BaseID.joinChain(BaseID.splitChain(members[i].chain).map { BaseID.renaming($0, from: old, to: new) })
            if members[i].storage == old {
                members[i].storage = new
            }
        }
        forget()
        _ = await save()
    }
    
    // MARK: - the storages below
    
    public override func backingLocation() async -> BackingLocation? {
        nil
    }
    
    public override func connectionSummary() async -> LocationConnectionSummary {
        var paths: [String] = []
        for member in members {
            paths.append(await CloudFactory.shared.data.getData(storage: member.storage, fileId: member.fileId)?.path ?? "\(member.storage):/")
        }
        return LocationConnectionSummary(path: paths.joined(separator: "\n"))
    }
    
    public override func cancel() async {
        cancelTime = Date(timeIntervalSinceNow: 0.1)
        await withTaskGroup(of: Void.self) { group in
            for name in baseStorages {
                group.addTask {
                    await self.base(name)?.cancel()
                }
            }
        }
    }
    
    private func firstBase(where condition: (RemoteStorageBase) async -> Bool) async -> RemoteStorageBase? {
        for name in baseStorages {
            if let s = await base(name), await condition(s) {
                return s
            }
        }
        return nil
    }
    
    public override var canReauth: Bool {
        get async {
            await firstBase { await $0.canReauth } != nil
        }
    }
    
    public override func needsReauth() async -> Bool {
        await firstBase { await $0.needsReauth() } != nil
    }
    
    public override func reauth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void, webAuthenticationSession: WebAuthenticationSession) async -> ReauthResult {
        var chosen = await firstBase { s in
            guard await s.canReauth else { return false }
            return await s.needsReauth()
        }
        if chosen == nil {
            chosen = await firstBase { await $0.canReauth }
        }
        guard let chosen else { return .failed(String(localized: "This location cannot sign in again.")) }
        return await chosen.reauth(callback: callback, webAuthenticationSession: webAuthenticationSession)
    }
    
    // MARK: - listing
    
    private func forget() {
        lock.withLock { known.removeAll() }
    }
    
    private func merged(_ folders: [UnionItem.Copy]) async -> [UnionItem] {
        var contents: [(member: Int, items: [LayerItem])] = []
        for folder in folders {
            contents.append((folder.member, await items(in: members[folder.member].storage, folder: folder.item.id)))
        }
        return UnionItem.merge(contents)
    }
    
    /// the id of the row for an item
    private func rowId(_ item: UnionItem) -> String {
        BaseID.make(storage: members[item.copies[0].member].storage, id: item.first.id)
    }
    
    override func arranged(folder fileId: String) async -> [ListedItem] {
        let items = await merged(await copies(of: fileId))
        lock.withLock {
            for item in items {
                known[rowId(item)] = item.copies
            }
        }
        return items.map { item in
            let storage = members[item.copies[0].member].storage
            return ListedItem(id: rowId(item), name: item.first.name, folder: item.first.folder, size: item.first.size, date: item.first.date,
                              baseStorage: storage, baseId: item.first.id)
        }
    }
    
    /// Where an item is in the folders of the union, the shown copy first
    private func copies(of fileId: String) async -> [UnionItem.Copy] {
        if fileId == "" {
            return members.indices.map { .init(member: $0, item: LayerItem(id: members[$0].fileId, name: "", folder: true, size: 0)) }
        }
        if let copies = lock.withLock({ known[fileId] }) {
            return copies
        }
        guard let parent = await parent(of: fileId) else { return [] }
        _ = await arranged(folder: parent)
        if let copies = lock.withLock({ known[fileId] }) {
            return copies
        }
        // the local database lost what is in the folders below
        _ = await listMembers(await copies(of: parent))
        _ = await arranged(folder: parent)
        return lock.withLock { known[fileId] } ?? []
    }
    
    /// true when every folder could be read
    private func listMembers(_ folders: [UnionItem.Copy]) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for folder in folders {
                let member = members[folder.member]
                group.addTask {
                    if folder.item.id != "", await CloudFactory.shared.data.getData(storage: member.storage, fileId: folder.item.id) == nil {
                        await Self.recover(storage: member.storage, chain: member.chain)
                    }
                    return await self.base(member.storage)?.listConfirmed(fileId: folder.item.id) ?? false
                }
            }
            return await group.reduce(true) { $0 && $1 }
        }
    }
    
    override func listChildren(fileId: String, path: String) async {
        let all = await listMembers(await copies(of: fileId))
        await show(fileId)
        if all {
            noteListed(fileId)
        }
    }
    
    // MARK: - reading
    
    override func readFile(fileId: String, start: Int64?, length: Int64?) async throws -> Data? {
        let copies = await copies(of: fileId)
        guard let first = copies.first else {
            return try await super.readFile(fileId: fileId, start: start, length: length)
        }
        // another copy helps when the first storage does not answer. It has to be the same file as far as one can see.
        var failure: Error?
        for copy in copies where copy.item.size == first.item.size {
            do {
                if let data = try await base(members[copy.member].storage)?.read(fileId: copy.item.id, start: start, length: length) {
                    return data
                }
            } catch let error as CancellationError {
                throw error
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        return nil
    }
    
    // MARK: - changes
    
    private func isWritable(_ copies: [UnionItem.Copy]) -> Bool {
        !copies.isEmpty && copies.allSatisfy { !members[$0.member].readOnly }
    }
    
    /// Where a folder is in one of the folders of the union; it is made there if need be.
    private func folder(_ fileId: String, in member: Int) async -> String? {
        if let copy = await copies(of: fileId).first(where: { $0.member == member }) {
            return copy.item.id
        }
        guard let row = await CloudFactory.shared.data.getData(storage: storageName ?? "", fileId: fileId),
              let name = row.name, let parent = row.parent, let above = await folder(parent, in: member) else { return nil }
        return await base(members[member].storage)?.mkdir(parentId: above, newname: name)
    }
    
    private func newItemsFolder(_ fileId: String) async -> (member: Int, id: String)? {
        if let copy = await copies(of: fileId).first(where: { !members[$0.member].readOnly }) {
            return (copy.member, copy.item.id)
        }
        guard let member = members.firstIndex(where: { !$0.readOnly }), let id = await folder(fileId, in: member) else { return nil }
        return (member, id)
    }
    
    /// Shows a folder after a change in it, and finds the row for what was changed.
    private func show(_ folder: String, find member: Int, id: String) async -> String? {
        forget()
        await show(folder)
        return lock.withLock {
            known.first { $0.value.contains { $0.member == member && $0.item.id == id } }?.key
        }
    }
    
    public override func makeFolder(parentId: String, parentPath: String, newname: String) async -> String? {
        guard let place = await newItemsFolder(parentId),
              let id = await base(members[place.member].storage)?.mkdir(parentId: place.id, newname: newname) else { return nil }
        return await show(parentId, find: place.member, id: id)
    }
    
    override func deleteItem(fileId: String) async -> Bool {
        let copies = await copies(of: fileId)
        // a copy that stays would show up again
        guard fileId != "", isWritable(copies), let parent = await parent(of: fileId) else { return false }
        var done = true
        for copy in copies {
            let deleted = await base(members[copy.member].storage)?.delete(fileId: copy.item.id) ?? false
            done = done && deleted
        }
        forget()
        await show(parent)
        return done
    }
    
    override func renameItem(fileId: String, newname: String) async -> String? {
        let copies = await copies(of: fileId)
        guard fileId != "", isWritable(copies), let parent = await parent(of: fileId) else { return nil }
        let ids = await changeAll(copies.map(\.item.id)) { index, id in
            await self.base(self.members[copies[index].member].storage)?.rename(fileId: id, newname: newname)
        } back: { index, id in
            await self.base(self.members[copies[index].member].storage)?.rename(fileId: id, newname: copies[index].item.name)
        }
        guard let ids else {
            forget()
            await show(parent)
            return nil
        }
        return await show(parent, find: copies[0].member, id: ids[0])
    }
    
    override func changeTime(fileId: String, newdate: Date) async -> String? {
        let copies = await copies(of: fileId)
        guard fileId != "", isWritable(copies), let parent = await parent(of: fileId) else { return nil }
        var first: String?
        for (index, copy) in copies.enumerated() {
            let id = await base(members[copy.member].storage)?.chagetime(fileId: copy.item.id, newdate: newdate)
            if index == 0 {
                first = id
            }
        }
        let shown = await show(parent, find: copies[0].member, id: first ?? copies[0].item.id)
        return first == nil ? nil : shown
    }
    
    override func moveItem(fileId: String, fromParentId: String, toParentId: String) async -> String? {
        let copies = await copies(of: fileId)
        guard fileId != "", isWritable(copies) else { return nil }
        // each copy stays in its folder of the union
        var ways: [(from: String, to: String)] = []
        for copy in copies {
            guard let row = await CloudFactory.shared.data.getData(storage: members[copy.member].storage, fileId: copy.item.id),
                  let to = await folder(toParentId, in: copy.member) else { return nil }
            ways.append((row.parent ?? "", to))
        }
        let ids = await changeAll(copies.map(\.item.id)) { index, id in
            await self.base(self.members[copies[index].member].storage)?.move(fileId: id, fromParent: ways[index].from, toParent: ways[index].to)
        } back: { index, id in
            await self.base(self.members[copies[index].member].storage)?.move(fileId: id, fromParent: ways[index].to, toParent: ways[index].from)
        }
        forget()
        await show(fromParentId)
        guard let ids else {
            await show(toParentId)
            return nil
        }
        return await show(toParentId, find: copies[0].member, id: ids[0])
    }
    
    override public func targetIsMovable(srcFileId: String, dstFileId: String) async -> Bool {
        let copies = await copies(of: srcFileId)
        guard isWritable(copies) else { return false }
        let targets = await self.copies(of: dstFileId)
        for copy in copies {
            guard let target = targets.first(where: { $0.member == copy.member }) else { continue }
            guard await base(members[copy.member].storage)?.targetIsMovable(srcFileId: copy.item.id, dstFileId: target.item.id) == true else { return false }
        }
        return true
    }
    
    override func uploadFile(parentId: String, uploadname: String, target: URL, progress: ((Int64, Int64) async throws -> Void)? = nil) async throws -> String? {
        defer {
            try? FileManager.default.removeItem(at: target)
        }
        // a file that is there is replaced where it is, in all its copies
        let old = await merged(await copies(of: parentId)).filter { !$0.first.folder && $0.first.name == uploadname }.flatMap(\.copies)
        var places: [(member: Int, id: String)] = []
        if old.isEmpty {
            guard let place = await newItemsFolder(parentId) else { throw LayerError.readOnly }
            places = [place]
        } else {
            guard isWritable(old) else { throw LayerError.readOnly }
            for copy in old where !places.contains(where: { $0.member == copy.member }) {
                guard let id = await folder(parentId, in: copy.member) else { return nil }
                places.append((copy.member, id))
            }
        }
        var first: String?
        for (index, place) in places.enumerated() {
            // the upload removes the file it gets
            var file = target
            if index < places.count - 1 {
                file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.copyItem(at: target, to: file)
            }
            let count = Int64(places.count)
            let id = try await base(members[place.member].storage)?.upload(parentId: place.id, uploadname: uploadname, target: file) { done, size in
                try await progress?(done + size * Int64(index), size * count)
            }
            guard let id else { return nil }
            if index == 0 {
                first = id
            }
        }
        guard let first else { return nil }
        return await show(parentId, find: places[0].member, id: first)
    }
}
