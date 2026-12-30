//
//  WebListing.swift
//  RemoteCloud
//

import Foundation

/// A file or folder found on the web. Its address is its id; the one of a folder ends with "/".
struct WebEntry: Equatable {
    var address: String
    var name: String
    var folder: Bool
    /// nil: not known yet
    var size: Int64?
    var date: Date?
}

/// The files and folders a page links to, as web servers write them for a folder without an index page.
/// The rules are those of the http remote of rclone.
enum WebListing {
    static func entries(html: Data, base: URL) -> [WebEntry] {
        var found: [WebEntry] = []
        var seen: Set<String> = []
        for link in links(html: html) {
            guard let entry = entry(link: link, base: base), seen.insert(entry.address).inserted else { continue }
            found.append(entry)
        }
        return found
    }

    /// nil unless the link goes to something directly inside the folder `base`
    static func entry(link: String, base: URL) -> WebEntry? {
        guard let url = URL(string: link, relativeTo: base)?.absoluteURL, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.fragment = nil
        // with a query it is a way to sort the list, not a file
        guard parts.query == nil, let target = parts.url,
              target.scheme?.lowercased() == base.scheme?.lowercased(), target.host?.lowercased() == base.host?.lowercased(), target.port == base.port else { return nil }
        let folderPath = base.path(percentEncoded: false)
        let path = target.path(percentEncoded: false)
        guard folderPath.hasSuffix("/"), path.hasPrefix(folderPath) else { return nil }
        var name = String(path.dropFirst(folderPath.count))
        let folder = name.hasSuffix("/")
        if folder { name.removeLast() }
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
        return WebEntry(address: target.absoluteString, name: name, folder: folder)
    }

    /// The href of every <a> of a page
    static func links(html: Data) -> [String] {
        let text = [UInt8](html)
        var result: [String] = []
        var i = 0

        func isSpace(_ c: UInt8) -> Bool { c == 0x20 || (0x09...0x0d).contains(c) }
        func isLetter(_ c: UInt8) -> Bool { (0x41...0x5a).contains(c & 0xdf) }
        func starts(_ word: String, at position: Int) -> Bool {
            let word = Array(word.utf8)
            guard position + word.count <= text.count else { return false }
            return word.indices.allSatisfy { text[position + $0] == word[$0] || (isLetter(word[$0]) && text[position + $0] ^ 0x20 == word[$0]) }
        }
        func skip(past word: String) {
            while i < text.count, !starts(word, at: i) { i += 1 }
            i = min(text.count, i + word.utf8.count)
        }

        while i < text.count {
            guard text[i] == UInt8(ascii: "<") else { i += 1; continue }
            if starts("<!--", at: i) {
                i += 4
                skip(past: "-->")
                continue
            }
            i += 1
            let nameStart = i
            while i < text.count, isLetter(text[i]) || (i > nameStart && (0x30...0x39).contains(text[i])) { i += 1 }
            guard i > nameStart else { continue }
            let tag = String(decoding: text[nameStart..<i], as: UTF8.self).lowercased()
            // the attributes, up to ">"
            while i < text.count, text[i] != UInt8(ascii: ">") {
                if isSpace(text[i]) || text[i] == UInt8(ascii: "/") { i += 1; continue }
                let start = i
                i += 1
                while i < text.count, !isSpace(text[i]), ![UInt8(ascii: "="), UInt8(ascii: ">"), UInt8(ascii: "/")].contains(text[i]) { i += 1 }
                let attribute = String(decoding: text[start..<i], as: UTF8.self).lowercased()
                while i < text.count, isSpace(text[i]) { i += 1 }
                guard i < text.count, text[i] == UInt8(ascii: "=") else { continue }
                i += 1
                while i < text.count, isSpace(text[i]) { i += 1 }
                guard i < text.count else { break }
                let value: ArraySlice<UInt8>
                if text[i] == UInt8(ascii: "\"") || text[i] == UInt8(ascii: "'") {
                    let quote = text[i]
                    let start = i + 1
                    i = start
                    while i < text.count, text[i] != quote { i += 1 }
                    value = text[start..<i]
                    i = min(text.count, i + 1)
                } else {
                    let start = i
                    while i < text.count, !isSpace(text[i]), text[i] != UInt8(ascii: ">") { i += 1 }
                    value = text[start..<i]
                }
                if tag == "a", attribute == "href" {
                    result.append(decodeEntities(String(decoding: value, as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if tag == "script" || tag == "style" {
                skip(past: "</\(tag)")
            }
        }
        return result
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}"]
        var result = ""
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result += "&"
                rest = rest.dropFirst()
                continue
            }
            let name = rest[rest.index(after: start)..<end]
            var decoded = names[String(name)]
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
            } else if name.hasPrefix("#") {
                decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
            }
            if let decoded {
                result += decoded
                rest = rest[rest.index(after: end)...]
            } else {
                result += "&"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }
}

/// The items of https://archive.org. An item is a folder "https://archive.org/download/<identifier>/".
enum InternetArchive {
    static let downloads = "https://archive.org/download/"

    /// The identifier in what the user typed: the identifier, or the address of a page or file of the item
    static func identifier(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URLComponents(string: text), let host = url.host?.lowercased() {
            let path = url.path.split(separator: "/").map(String.init)
            guard host == "archive.org" || host.hasSuffix(".archive.org"), path.count >= 2,
                  ["details", "download", "metadata", "embed", "stream"].contains(path[0]) else { return nil }
            text = path[1]
        }
        // the characters are those of https://archive.org/developers/metadata-schema/, "@" is for accounts
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.@")
        guard (1...100).contains(text.count), text != ".", text != "..", text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return text
    }

    static func folderAddress(_ identifier: String) -> String {
        "\(downloads)\(identifier)/"
    }

    /// the identifier, and the folder in the item ("" or "a/b/"), of the address of a folder
    static func split(folderAddress address: String) -> (identifier: String, folder: String)? {
        guard address.hasPrefix(downloads), address.hasSuffix("/") else { return nil }
        let parts = address.dropFirst(downloads.count).split(separator: "/", omittingEmptySubsequences: true).map { $0.removingPercentEncoding ?? String($0) }
        guard let identifier = parts.first else { return nil }
        return (identifier, parts.dropFirst().map { "\($0)/" }.joined())
    }

    static func encode(_ path: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return path.split(separator: "/", omittingEmptySubsequences: false).map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }.joined(separator: "/")
    }

    /// What is directly in a folder of an item. `files` is the list of the metadata API: the names are paths.
    static func entries(files: [[String: Any]], identifier: String, folder: String) -> [WebEntry] {
        var found: [WebEntry] = []
        var folders: [String: Int] = [:]
        for file in files {
            guard let path = file["name"] as? String, path.hasPrefix(folder) else { continue }
            let rest = path.dropFirst(folder.count)
            let date = (file["mtime"] as? String).flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            if let slash = rest.firstIndex(of: "/") {
                let name = String(rest[..<slash])
                guard !name.isEmpty, name != ".", name != ".." else { continue }
                if let index = folders[name] {
                    if let date, date > found[index].date ?? .distantPast { found[index].date = date }
                    continue
                }
                folders[name] = found.count
                found.append(WebEntry(address: folderAddress(identifier) + encode(folder + name) + "/", name: name, folder: true, size: 0, date: date))
            } else if !rest.isEmpty {
                found.append(WebEntry(address: folderAddress(identifier) + encode(path), name: String(rest), folder: false,
                                      size: (file["size"] as? String).flatMap(Int64.init) ?? (file["size"] as? NSNumber)?.int64Value, date: date))
            }
        }
        return found
    }

    /// The items of a collection, from one answer of the scrape API. The title names the folder, so that it can be read.
    static func entries(items: [[String: Any]]) -> [WebEntry] {
        items.compactMap { item in
            guard let identifier = item["identifier"] as? String else { return nil }
            let title = ((item["title"] as? [String])?.first ?? item["title"] as? String ?? "")
                .replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = title.isEmpty || title == identifier ? identifier : "\(title) (\(identifier))"
            return WebEntry(address: folderAddress(identifier), name: name, folder: true, size: 0, date: nil)
        }
    }
}
