//
//  FileJournal.swift
//  FilesExtension
//
//  What the Files app has been told about a location, and what has changed since.
//  It is a database and not kept in memory: the system ends the extension at about 20 MB.
//  tests/run-file-journal.sh compiles this file on Linux: it may only import Foundation and SQLite3.
//

import Foundation
import SQLite3

/// An item as a listing of the location gives it
struct RemoteFile: Equatable, Sendable {
    var remoteId: String
    var name: String
    var folder: Bool
    var size: Int64
    var date: Date?
    var hash: String?
}

/// An item as the Files app knows it
struct FileNode: Equatable, Sendable {
    /// Made here. It stays the same when the item is renamed or moved; the ids of many services do not.
    let id: String
    /// the id of the item in the location
    var remoteId: String
    /// "" is the top of the location
    var parent: String
    /// as shown: a folder of the Files app cannot hold two items of one name, or a "/" in a name
    var name: String
    var remoteName: String
    var folder: Bool
    var size: Int64
    var date: Date?
    var hash: String?
    /// counts the contents of the file
    var version = 1
    /// The content was sent from here, and no listing has shown it since. The service may give it another date.
    var uploaded = false
    
    /// changes when the content of the file does
    var contentText: String {
        folder ? "folder" : "v\(version)"
    }
    
    /// changes with everything else that is shown
    var metadataText: String {
        "\(date.map { String($0.timeIntervalSince1970) } ?? "-") \(parent)/\(name)"
    }
    
    fileprivate func hasContent(of file: RemoteFile) -> Bool {
        size == file.size && date == file.date && hash == file.hash
    }
}

/// Not for several threads at once
final class FileJournal {
    struct Failure: Error {
        let text: String
    }
    
    struct Changes {
        var updated: [FileNode] = []
        var removed: [String] = []
        /// where the next ones start
        var anchor: Data
        var isLast: Bool
    }
    
    private let db: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]
    private var revision: Int
    /// changes up to this one are not known any more
    private var oldest: Int
    /// another one after the journal was lost
    private let epoch: String
    
    private static let maxRemoved = 5000
    
    init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let handle else {
            let text = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no memory"
            sqlite3_close_v2(handle)
            throw Failure(text: text)
        }
        // Everything below may fail, for a file that is not a database for example
        let setup = """
            PRAGMA cache_size = -512;
            CREATE TABLE IF NOT EXISTS state (name TEXT PRIMARY KEY, value TEXT) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS folders (id TEXT PRIMARY KEY, listed INTEGER NOT NULL) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS nodes (id TEXT PRIMARY KEY, changed INTEGER NOT NULL, removed INTEGER NOT NULL DEFAULT 0, remoteId TEXT,
                parent TEXT, name TEXT, remoteName TEXT, folder INTEGER, size INTEGER, date REAL, hash TEXT, version INTEGER, uploaded INTEGER) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS byRemoteId ON nodes (remoteId) WHERE removed = 0;
            CREATE INDEX IF NOT EXISTS byParent ON nodes (parent, id) WHERE removed = 0;
            CREATE INDEX IF NOT EXISTS byChange ON nodes (changed, id);
            INSERT OR IGNORE INTO state VALUES ('epoch', '\(UUID().uuidString)'), ('revision', '0'), ('oldest', '0');
            """
        guard sqlite3_exec(handle, setup, nil, nil, nil) == SQLITE_OK else {
            let text = String(cString: sqlite3_errmsg(handle))
            sqlite3_close_v2(handle)
            throw Failure(text: text)
        }
        db = handle
        revision = 0
        oldest = 0
        var state: [String: String] = [:]
        var query: OpaquePointer?
        if sqlite3_prepare_v2(handle, "SELECT name, value FROM state", -1, &query, nil) == SQLITE_OK {
            while sqlite3_step(query) == SQLITE_ROW {
                state[String(cString: sqlite3_column_text(query, 0))] = String(cString: sqlite3_column_text(query, 1))
            }
        }
        sqlite3_finalize(query)
        epoch = state["epoch"] ?? ""
        revision = state["revision"].flatMap { Int($0) } ?? 0
        oldest = state["oldest"].flatMap { Int($0) } ?? 0
    }
    
    deinit {
        for statement in statements.values {
            sqlite3_finalize(statement)
        }
        sqlite3_close_v2(db)
    }
    
    // MARK: - what is known
    
    private static let columns = "id, remoteId, parent, name, remoteName, folder, size, date, hash, version, uploaded"
    
    func node(_ id: String) -> FileNode? {
        nodes("id = ? AND removed = 0", [id]).first
    }
    
    func children(of parent: String) -> [FileNode] {
        nodes("parent = ? AND removed = 0", [parent])
    }
    
    /// The next items of a folder, or of the whole location when it is nil, in the order of their ids
    func items(of parent: String?, after id: String, limit: Int) -> [FileNode] {
        if let parent {
            return nodes("parent = ? AND removed = 0 AND id > ? ORDER BY id LIMIT ?", [parent, id, limit])
        }
        return nodes("removed = 0 AND id > ? ORDER BY id LIMIT ?", [id, limit])
    }
    
    /// The item with this name in a folder. Many services and the devices do not tell "A" from "a".
    func child(of parent: String, named name: String, except id: String? = nil) -> FileNode? {
        let same = names(in: parent).filter { $0.id != id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
        return (same.first { $0.name == name } ?? same.first).flatMap { node($0.id) }
    }
    
    private func names(in parent: String) -> [(id: String, remoteId: String, name: String)] {
        rows("SELECT id, remoteId, name FROM nodes WHERE parent = ? AND removed = 0", [parent]) {
            (text($0, 0) ?? "", text($0, 1) ?? "", text($0, 2) ?? "")
        }
    }
    
    /// The folders that were looked at last
    func recentFolders(_ count: Int) -> [String] {
        rows("SELECT id FROM folders ORDER BY listed DESC LIMIT ?", [count]) { text($0, 0) ?? "" }
    }
    
    // MARK: - changes
    
    /// Takes over what a listing of a folder says
    /// - Returns: true when something is another way than before
    @discardableResult
    func setChildren(of parent: String, to files: [RemoteFile]) throws -> Bool {
        try change {
            var missing = Set(names(in: parent).map(\.id))
            var names = Set<String>()
            var seen = Set<String>()
            var isChanged = false
            // always in the same order, so that of two items with one name always the same gets the number
            for file in files.sorted(by: { ($0.name, $0.remoteId) < ($1.name, $1.remoteId) }) where seen.insert(file.remoteId).inserted {
                let old = node(remoteId: file.remoteId)
                let new = try put(file, over: old, parent: parent, name: Self.shownName(file.name, taken: names), uploaded: false)
                names.insert(new.name)
                missing.remove(new.id)
                isChanged = isChanged || new != old
            }
            for id in missing {
                try drop(id)
            }
            try run("INSERT INTO folders VALUES (?, ?) ON CONFLICT (id) DO UPDATE SET listed = excluded.listed", [parent, revision])
            return isChanged || !missing.isEmpty
        }
    }
    
    /// Takes over what became of an item that was renamed, moved or got a new content. Its id stays.
    /// - Parameters:
    ///   - before: the item as it was, as a listing may have missed it in the meantime
    ///   - uploaded: with a content that was sent from here
    func replace(_ before: FileNode, with file: RemoteFile, parent: String, uploaded: Bool = false) throws -> FileNode {
        try change {
            let id = before.id
            if before.remoteId != file.remoteId {
                // the ids of everything below may hold the old path
                for child in names(in: id) {
                    try drop(child.id)
                }
            }
            // a listing that was faster may have made another item of it
            if let other = node(remoteId: file.remoteId), other.id != id {
                try drop(other.id)
            }
            let taken = Set(names(in: parent).filter { $0.id != id }.map(\.name))
            return try put(file, over: before, isStored: node(id) == before, parent: parent, name: Self.shownName(file.name, taken: taken), uploaded: uploaded)
        }
    }
    
    /// Takes over a new item
    func add(_ file: RemoteFile, parent: String, uploaded: Bool = false) throws -> FileNode {
        try change {
            let taken = Set(names(in: parent).filter { $0.remoteId != file.remoteId }.map(\.name))
            return try put(file, over: node(remoteId: file.remoteId), parent: parent, name: Self.shownName(file.name, taken: taken), uploaded: uploaded)
        }
    }
    
    func remove(_ id: String) throws {
        try change {
            try drop(id)
        }
    }
    
    private func node(remoteId: String) -> FileNode? {
        nodes("remoteId = ? AND removed = 0", [remoteId]).first
    }
    
    private func put(_ file: RemoteFile, over old: FileNode?, isStored: Bool = true, parent: String, name: String, uploaded: Bool) throws -> FileNode {
        var new = FileNode(id: old?.id ?? UUID().uuidString, remoteId: file.remoteId, parent: parent, name: name, remoteName: file.name,
                           folder: file.folder, size: file.folder ? 0 : file.size, date: file.date, hash: file.hash)
        new.uploaded = uploaded
        if let old {
            if uploaded {
                new.version = old.version + 1
            }
            else if old.folder || old.hasContent(of: file) {
                new.version = old.version
                new.uploaded = old.uploaded
            }
            else {
                new.version = old.uploaded && old.size == file.size ? old.version : old.version + 1
            }
            guard new != old || !isStored else { return new }
        }
        try run("""
            INSERT OR REPLACE INTO nodes (changed, removed, \(Self.columns)) VALUES (?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [revision, new.id, new.remoteId, new.parent, new.name, new.remoteName, new.folder ? 1 : 0, new.size,
                  new.date?.timeIntervalSinceReferenceDate, new.hash, new.version, new.uploaded ? 1 : 0])
        return new
    }
    
    private func drop(_ id: String) throws {
        for child in names(in: id) {
            try drop(child.id)
        }
        try run("INSERT OR REPLACE INTO nodes (id, changed, removed) SELECT id, ?, 1 FROM nodes WHERE id = ? AND removed = 0", [revision, id])
        try run("DELETE FROM folders WHERE id = ?", [id])
    }
    
    /// All of it is saved, or nothing
    private func change<T>(_ body: () throws -> T) throws -> T {
        let before = (revision, oldest)
        try run("BEGIN IMMEDIATE", [])
        do {
            revision += 1
            let result = try body()
            let removed = rows("SELECT count(*) FROM nodes WHERE removed = 1", []) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
            if removed > Self.maxRemoved {
                oldest = rows("SELECT changed FROM nodes WHERE removed = 1 ORDER BY changed DESC LIMIT 1 OFFSET ?", [Self.maxRemoved / 2]) {
                    Int(sqlite3_column_int64($0, 0))
                }.first ?? oldest
                // those of the last change are kept in any case
                oldest = min(oldest, revision - 1)
                try run("DELETE FROM nodes WHERE removed = 1 AND changed <= ?", [oldest])
            }
            try run("UPDATE state SET value = ? WHERE name = 'revision'", [String(revision)])
            try run("UPDATE state SET value = ? WHERE name = 'oldest'", [String(oldest)])
            try run("COMMIT", [])
            return result
        }
        catch {
            (revision, oldest) = before
            try? run("ROLLBACK", [])
            throw error
        }
    }
    
    // MARK: - for the system
    
    /// Stands for all that is known now
    var anchor: Data {
        Data("\(epoch) \(revision)".utf8)
    }
    
    /// nil: that is too long ago, everything has to be read again
    func changes(since anchor: Data, limit: Int) -> Changes? {
        let parts = String(decoding: anchor, as: UTF8.self).split(separator: " ")
        guard (2...3).contains(parts.count), parts[0] == epoch, let since = Int(parts[1]), since >= oldest, since <= revision else { return nil }
        let filter: String, values: [Any?]
        if parts.count == 3 {
            // the first ones of this revision are known already
            filter = "(changed = ? AND id > ? OR changed > ?)"
            values = [since, String(parts[2]), since]
        }
        else {
            filter = "changed > ?"
            values = [since]
        }
        var result = Changes(anchor: self.anchor, isLast: true)
        var last: (Int, String)?
        var count = 0
        // In this order a folder comes before what is in it: it was known before it was listed
        for (id, changed, node) in rows("SELECT \(Self.columns), changed, removed FROM nodes WHERE \(filter) ORDER BY changed, id LIMIT ?", values + [limit + 1], { row in
            (self.text(row, 0) ?? "", Int(sqlite3_column_int64(row, 11)), sqlite3_column_int64(row, 12) == 0 ? self.node(row) : nil)
        }) {
            guard count < limit else {
                result.isLast = false
                break
            }
            count += 1
            last = (changed, id)
            if let node {
                result.updated.append(node)
            }
            else {
                result.removed.append(id)
            }
        }
        if !result.isLast, let last {
            result.anchor = Data("\(epoch) \(last.0) \(last.1)".utf8)
        }
        return result
    }
    
    static func shownName(_ name: String, taken: Set<String>) -> String {
        var clean = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\0", with: "")
        if ["", ".", ".."].contains(clean) {
            clean = "file"
        }
        guard taken.contains(clean) else { return clean }
        let ext = (clean as NSString).pathExtension
        let base = ext.isEmpty ? clean : (clean as NSString).deletingPathExtension
        var number = 2
        while true {
            let next = "\(base) (\(number))" + (ext.isEmpty ? "" : ".\(ext)")
            if !taken.contains(next) {
                return next
            }
            number += 1
        }
    }
    
    // MARK: - database
    
    private func nodes(_ filter: String, _ values: [Any?]) -> [FileNode] {
        rows("SELECT \(Self.columns) FROM nodes WHERE \(filter)", values) { node($0) }
    }
    
    private func node(_ row: OpaquePointer) -> FileNode {
        FileNode(id: text(row, 0) ?? "", remoteId: text(row, 1) ?? "", parent: text(row, 2) ?? "", name: text(row, 3) ?? "", remoteName: text(row, 4) ?? "",
                 folder: sqlite3_column_int64(row, 5) != 0, size: sqlite3_column_int64(row, 6),
                 date: sqlite3_column_type(row, 7) == SQLITE_NULL ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 7)),
                 hash: text(row, 8), version: Int(sqlite3_column_int64(row, 9)), uploaded: sqlite3_column_int64(row, 10) != 0)
    }
    
    private func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        guard let start = sqlite3_column_text(row, column) else { return nil }
        // a name can hold a zero byte
        return String(decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(row, column))), as: UTF8.self)
    }
    
    private func run(_ sql: String, _ values: [Any?]) throws {
        let statement = try prepared(sql, values)
        let status = sqlite3_step(statement)
        // a statement that is not reset would keep the lock
        defer { sqlite3_reset(statement) }
        guard status == SQLITE_DONE || status == SQLITE_ROW else {
            throw Failure(text: String(cString: sqlite3_errmsg(db)))
        }
    }
    
    private func rows<T>(_ sql: String, _ values: [Any?], _ make: (OpaquePointer) -> T) -> [T] {
        guard let statement = try? prepared(sql, values) else { return [] }
        defer { sqlite3_reset(statement) }
        var result: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(make(statement))
        }
        return result
    }
    
    private func prepared(_ sql: String, _ values: [Any?]) throws -> OpaquePointer {
        var statement = statements[sql]
        if statement == nil {
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw Failure(text: String(cString: sqlite3_errmsg(db)))
            }
            statements[sql] = statement
        }
        guard let statement else { throw Failure(text: "no statement") }
        // sqlite copies the text
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case let text as String:
                sqlite3_bind_text(statement, place, text, Int32(text.utf8.count), copied)
            case let number as Int:
                sqlite3_bind_int64(statement, place, Int64(number))
            case let number as Int64:
                sqlite3_bind_int64(statement, place, number)
            case let number as Double:
                sqlite3_bind_double(statement, place, number)
            default:
                sqlite3_bind_null(statement, place)
            }
        }
        return statement
    }
}
