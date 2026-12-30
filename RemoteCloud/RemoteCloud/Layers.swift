//
//  Layers.swift
//  RemoteCloud
//
//  What storages made on other storages have in common, without the storages themselves:
//  tests/run-layers.sh compiles this file on Linux, it may only import Foundation.
//

import Foundation

/// The id of an item of a storage made on another one: "<base storage>\n<id there>".
/// The id there holds a line break itself when the base is made on another storage too.
enum BaseID {
    static func make(storage: String, id: String) -> String {
        "\(storage)\n\(id)"
    }
    
    static func split(_ id: String) -> (storage: String, id: String) {
        guard let end = id.firstIndex(of: "\n") else { return ("", "") }
        return (String(id[..<end]), String(id[id.index(after: end)...]))
    }
    
    /// The id after a storage below got a new name
    static func renaming(_ id: String, from old: String, to new: String) -> String {
        var parts = id.components(separatedBy: "\n")
        for i in parts.indices.dropLast() where parts[i] == old {
            parts[i] = new
        }
        return parts.joined(separator: "\n")
    }
    
    // The ids of the folders from the root down to the folder a storage is made on, as one saved text.
    // Ids with a line break in them need another separator than the line break of older versions.
    static func joinChain(_ ids: [String]) -> String {
        ids.joined(separator: ids.contains { $0.contains("\n") } ? "\u{0}" : "\n")
    }
    
    static func splitChain(_ text: String) -> [String] {
        text.components(separatedBy: text.contains("\u{0}") ? "\u{0}" : "\n").filter { !$0.isEmpty }
    }
}

/// An item of a base storage, as far as a layer above needs it
struct LayerItem: Equatable {
    var id: String
    var name: String
    var folder: Bool
    var size: Int64
    var date: Date?
}

// MARK: - rclone chunker

/// The names of the parts of a split file, the same as those of rclone's chunker.
struct ChunkFormat: Equatable {
    static let defaultPattern = "*.rclone_chunk.###"
    
    let pattern: String
    let startFrom: Int
    private let before: String
    private let after: String
    private let digits: Int
    private let expression: NSRegularExpression
    
    /// nil when rclone would refuse the pattern
    init?(pattern: String = Self.defaultPattern, startFrom: Int = 1) {
        guard startFrom >= 0, pattern.hasPrefix("*"), !pattern.contains("/"), pattern.filter({ $0 == "*" }).count == 1,
              let first = pattern.firstIndex(of: "#"), let last = pattern.lastIndex(of: "#") else {
            return nil
        }
        let hashes = pattern[first...last]
        guard hashes.allSatisfy({ $0 == "#" }) else { return nil }
        self.pattern = pattern
        self.startFrom = startFrom
        before = String(pattern[pattern.index(after: pattern.startIndex)..<first])
        after = String(pattern[pattern.index(after: last)...])
        digits = hashes.count
        let number = digits > 1 ? "[0-9]{\(digits),}" : "[0-9]+"
        let text = "^(.+?)" + NSRegularExpression.escapedPattern(for: before) + "(?:(\(number))|_([a-z][a-z0-9]{2,6}))"
            + NSRegularExpression.escapedPattern(for: after) + #"(?:_([0-9a-z]{4,9})|\.\.tmp_([0-9]{10,13}))?\z"#
        guard let expression = try? NSRegularExpression(pattern: text) else { return nil }
        self.expression = expression
    }
    
    struct Part: Equatable {
        /// the name of the whole file
        var file: String
        /// from 0. nil: not data, or of an upload that did not end
        var index: Int?
    }
    
    /// nil when the name is not one of a part
    func parse(_ name: String) -> Part? {
        // most names are no parts
        guard before.isEmpty || name.contains(before) else { return nil }
        let text = name as NSString
        guard let match = expression.firstMatch(in: name, range: NSRange(location: 0, length: text.length)) else { return nil }
        let file = text.substring(with: match.range(at: 1))
        let unfinished = match.range(at: 4).location != NSNotFound || match.range(at: 5).location != NSNotFound
        guard match.range(at: 2).location != NSNotFound else { return Part(file: file, index: nil) }
        guard let number = Int(text.substring(with: match.range(at: 2))), number >= startFrom else { return nil }
        return Part(file: file, index: unfinished ? nil : number - startFrom)
    }
    
    /// - Parameter upload: a mark for the parts of an upload that has not ended yet
    func name(of file: String, index: Int, upload: String? = nil) -> String {
        let number = String(index + startFrom)
        let zeros = String(repeating: "0", count: max(0, digits - number.count))
        return file + before + zeros + number + after + (upload.map { "_\($0)" } ?? "")
    }
    
    static func newUploadMark() -> String {
        String((0..<6).map { _ in "0123456789abcdefghijklmnopqrstuvwxyz".randomElement()! })
    }
    
    static func == (a: Self, b: Self) -> Bool {
        a.pattern == b.pattern && a.startFrom == b.startFrom
    }
}

/// The small JSON file with the name of the whole file, which rclone writes next to the parts ("simplejson").
struct ChunkMetadata: Equatable {
    static let largest = 1023
    
    var size: Int64
    var parts: Int
    var md5: String?
    
    func encoded() -> Data {
        // the order and spacing of rclone
        Data("{\"ver\":1,\"size\":\(size),\"nchunks\":\(parts)\(md5.map { ",\"md5\":\"\($0)\"" } ?? "")}".utf8)
    }
    
    init(size: Int64, parts: Int, md5: String? = nil) {
        self.size = size
        self.parts = parts
        self.md5 = md5
    }
    
    /// nil when the file is something else
    init?(_ data: Data) {
        guard data.count <= Self.largest, data.first == UInt8(ascii: "{"), data.last == UInt8(ascii: "}"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["ver"] as? Int, version >= 1,
              let size = json["size"] as? Int64, size >= 0,
              let parts = json["nchunks"] as? Int, parts >= 1 else {
            return nil
        }
        self.init(size: size, parts: parts, md5: json["md5"] as? String)
    }
}

/// A file as the chunker shows it
struct ChunkedFile: Equatable {
    /// `size` is that of the whole file, `id` that of its first file
    var item: LayerItem
    /// the metadata file; nil when the storage keeps none, or for a file in one piece
    var metadata: LayerItem?
    /// empty: a file in one piece, or a folder
    var parts: [LayerItem] = []
    
    /// all files of the base this one is made of
    var files: [LayerItem] {
        parts.isEmpty ? [item] : (metadata.map { [$0] } ?? []) + parts
    }
    
    /// Finds the split files in the content of a folder. What cannot be put together (a part or the metadata is
    /// missing) stays visible as it is, so that nothing takes up space unseen. Only the parts of uploads that did
    /// not end are left out: another device may be uploading them.
    static func join(_ items: [LayerItem], format: ChunkFormat, metadata: Bool) -> [ChunkedFile] {
        var parts: [String: [Int: [LayerItem]]] = [:]
        var others: [LayerItem] = []
        for item in items {
            guard !item.folder, let part = format.parse(item.name) else {
                others.append(item)
                continue
            }
            if let index = part.index {
                parts[part.file, default: [:]][index, default: []].append(item)
            }
        }
        let names = Dictionary(grouping: others, by: \.name)
        var wholes: [String: [LayerItem]] = [:]
        var loose: [LayerItem] = []
        for (name, found) in parts {
            let ordered = (0..<found.count).compactMap { found[$0]?.count == 1 ? found[$0]?.first : nil }
            let main = names[name] ?? []
            let mainFits = metadata ? main.count == 1 && !main[0].folder && main[0].size <= ChunkMetadata.largest : main.isEmpty
            if ordered.count == found.count, mainFits {
                wholes[name] = ordered
            } else {
                loose += found.values.joined()
            }
        }
        var result: [ChunkedFile] = []
        for item in others {
            if metadata, let parts = wholes.removeValue(forKey: item.name) {
                var whole = item
                whole.size = parts.reduce(0) { $0 + $1.size }
                result.append(ChunkedFile(item: whole, metadata: item, parts: parts))
            } else {
                result.append(ChunkedFile(item: item))
            }
        }
        for (name, parts) in wholes {
            let size = parts.reduce(0) { $0 + $1.size }
            result.append(ChunkedFile(item: LayerItem(id: parts[0].id, name: name, folder: false, size: size, date: parts[0].date), parts: parts))
        }
        return result + loose.map { ChunkedFile(item: $0) }
    }
    
    /// Which bytes of which part a read needs
    func pieces(start: Int64, length: Int64?) -> [(part: LayerItem, start: Int64, length: Int64)] {
        let end = length.map { min(item.size, start + $0) } ?? item.size
        var pieces: [(part: LayerItem, start: Int64, length: Int64)] = []
        var offset: Int64 = 0
        for part in parts {
            let from = max(start, offset)
            let to = min(end, offset + part.size)
            if from < to {
                pieces.append((part, from - offset, to - from))
            }
            offset += part.size
        }
        return pieces
    }
}

// MARK: - rclone union

/// An item of a union: one name in one or more of its folders
struct UnionItem: Equatable {
    struct Copy: Equatable {
        /// which folder of the union
        var member: Int
        var item: LayerItem
    }
    /// in the order of the folders: the first one is shown and read
    var copies: [Copy]
    
    var first: LayerItem { copies[0].item }
    
    /// Puts the contents of the folders over each other. A file and a folder with the same name stay apart,
    /// and so do items that have the same name inside one folder.
    static func merge(_ members: [(member: Int, items: [LayerItem])]) -> [UnionItem] {
        struct Key: Hashable {
            var name: String
            var folder: Bool
            var number: Int
        }
        var result: [UnionItem] = []
        var places: [Key: Int] = [:]
        for (member, items) in members {
            var seen: [Key: Int] = [:]
            for item in items {
                var key = Key(name: item.name, folder: item.folder, number: 0)
                let number = seen[key, default: 0]
                seen[key] = number + 1
                key.number = number
                let copy = Copy(member: member, item: item)
                if let place = places[key] {
                    result[place].copies.append(copy)
                } else {
                    places[key] = result.count
                    result.append(UnionItem(copies: [copy]))
                }
            }
        }
        return result
    }
}

/// One of the folders of a union
struct UnionMember: Codable, Equatable {
    var storage: String
    var fileId: String
    /// see BaseID.joinChain
    var chain: String
    var readOnly: Bool
}
