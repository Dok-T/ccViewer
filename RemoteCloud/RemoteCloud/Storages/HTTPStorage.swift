//
//  HTTPStorage.swift
//  RemoteCloud
//

import Foundation
import os.log
import CoreData
import SwiftUI
import AuthenticationServices

/// The folders that a web server shows as pages with links ("Index of /"). They can only be read.
/// It signs in and reads files like WebDAV. The id of an item is its address.
public class HTTPStorage: WebDAVStorage {

    public override func getStorageType() -> CloudStorages {
        .HTTP
    }

    public convenience init(name: String) {
        self.init()
        service = CloudFactory.getServiceName(service: .HTTP)
        storageName = name
    }

    override var addressExample: String { "https://example.com/files/" }

    override func prepareCheck(_ request: inout URLRequest) {
        request.httpMethod = "GET"
    }

    override func authCallcack(_ uri: String, _ user: String, _ pass: String) async -> Bool {
        guard var parts = URLComponents(string: uri.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false else {
            lastAuthError = "The address must start with http:// or https://."
            return false
        }
        // links are read from the folder on
        parts.query = nil
        parts.fragment = nil
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        guard let address = parts.string, await super.authCallcack(address, user, pass) else {
            lastAuthError = "Could not sign in to the server."
            return false
        }
        return true
    }

    // MARK: - list

    /// More files than this in a folder: their sizes are asked when they are opened, not with the list
    static let sizesPerList = 500

    /// The answer about a file: its size, its date, and where it really is
    private func stat(_ url: URL) async -> (url: URL, size: Int64, date: Date?)? {
        for method in ["HEAD", "GET"] {
            var request = readRequest(url)
            request.httpMethod = method
            if method == "GET" {
                // for servers which refuse HEAD: one byte, and the size is in Content-Range
                request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            }
            guard let (bytes, response) = try? await URLSession.shared.bytes(for: request, delegate: self) else { return nil }
            bytes.task.cancel()
            guard let response = response as? HTTPURLResponse else { return nil }
            let range = response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) }
            let size: Int64?
            switch response.statusCode {
            case 200: size = response.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
            case 206: size = range
            default: continue
            }
            return (response.url ?? url, size ?? 0, response.value(forHTTPHeaderField: "Last-Modified").flatMap { DateText.date(http: $0) })
        }
        return nil
    }

    private func completed(_ entry: WebEntry) async -> WebEntry {
        guard entry.size == nil, !entry.folder, let url = URL(string: entry.address), let answer = await stat(url) else { return entry }
        var entry = entry
        if answer.url.path(percentEncoded: true).hasSuffix("/"), answer.url.host == url.host {
            // the page linked to the folder without its last "/"
            entry.folder = true
            entry.address = answer.url.absoluteString
            return entry
        }
        entry.size = answer.size
        entry.date = answer.date
        return entry
    }

    /// The items of a folder, nil when it could not be read
    func entries(fileId: String) async -> [WebEntry]? {
        try? await callWithRetry(action: { [self] in
            os_log("%{public}@", log: log, type: .debug, "entries(\(service ?? ""):\(storageName ?? "") \(fileId))")
            guard let url = await fileURL(fileId) else { throw RetryError.Failed }
            let (data, response) = try await answer(to: readRequest(url))
            guard response.mimeType == "text/html" || response.mimeType == "application/xhtml+xml" else { throw RetryError.Failed }
            // after a move to another address the links are those of the new one
            let base = response.url.flatMap { $0.path(percentEncoded: true).hasSuffix("/") ? $0 : nil } ?? url
            return WebListing.entries(html: data, base: base)
        })
    }

    /// Sends a request. Throws Retry when another try can help, Failed when it would only be refused again.
    func answer(to request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let (data, response) = try? await URLSession.shared.data(for: request, delegate: self), let response = response as? HTTPURLResponse else {
            // the challenge was given up: the same password would only be refused again
            throw reauthRefused ? RetryError.Failed : RetryError.Retry
        }
        reauthRefused = response.statusCode == 401
        guard response.statusCode == 200 else {
            os_log("%{public}@", log: log, type: .error, "\(service ?? ""):\(storageName ?? "") status \(response.statusCode)")
            throw response.statusCode == 429 || response.statusCode >= 500 ? RetryError.Retry : RetryError.Failed
        }
        return (data, response)
    }

    override func listChildren(fileId: String, path: String) async {
        guard var items = await entries(fileId: fileId) else { return }
        if items.count <= HTTPStorage.sizesPerList {
            items = await items.concurrentCompactMap(limit: 8) { await self.completed($0) }
        }
        let listed = items
        let context = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        await context.perform {
            let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            request.predicate = NSPredicate(format: "parent == %@ && storage == %@", fileId, storage)
            var existing: [String: RemoteData] = [:]
            for item in (try? context.fetch(request)) ?? [] {
                if let id = item.id { existing[id] = item }
            }
            for entry in listed {
                let known = existing.removeValue(forKey: entry.address)
                let item = known ?? RemoteData(context: context)
                item.storage = storage
                item.id = entry.address
                item.name = entry.name
                item.ext = entry.name.components(separatedBy: ".").last?.lowercased() ?? ""
                item.folder = entry.folder
                item.parent = fileId
                item.path = fileId == "" ? "\(storage):/\(entry.name)" : "\(path)/\(entry.name)"
                // not known now: keep what was known before
                if entry.size != nil || known == nil {
                    item.size = entry.size ?? 0
                    item.mdate = entry.date
                }
            }
            for (_, orphan) in existing {
                HTTPStorage.cascadeDelete(item: orphan, in: context)
            }
            try? context.save()
        }
        noteListed(fileId)
    }

    /// The size of a file from a long list, before it is opened
    private func completeSize(fileId: String) async {
        let context = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        func item() -> RemoteData? {
            let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            request.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            request.fetchLimit = 1
            return try? context.fetch(request).first
        }
        let unknown = await context.perform {
            guard let item = item() else { return false }
            return !item.folder && item.size == 0 && item.mdate == nil
        }
        guard unknown, let url = URL(string: fileId), let answer = await stat(url), answer.size > 0 else { return }
        await context.perform {
            guard let item = item() else { return }
            item.size = answer.size
            item.mdate = answer.date
            try? context.save()
        }
    }

    public override func getRaw(fileId: String) async -> RemoteItem? {
        await completeSize(fileId: fileId)
        return await super.getRaw(fileId: fileId)
    }

    // MARK: - nothing can be changed

    public override func makeFolder(parentId: String, parentPath: String, newname: String) async -> String? {
        nil
    }

    override func deleteItem(fileId: String) async -> Bool {
        false
    }

    override func renameItem(fileId: String, newname: String) async -> String? {
        nil
    }

    override func moveItem(fileId: String, fromParentId: String, toParentId: String) async -> String? {
        nil
    }

    override func changeTime(fileId: String, newdate: Date) async -> String? {
        nil
    }

    override func uploadFile(parentId: String, uploadname: String, target: URL, progress: ((Int64, Int64) async throws -> Void)? = nil) async throws -> String? {
        // the file is a temporary copy, which an upload takes away
        try? FileManager.default.removeItem(at: target)
        return nil
    }
}
