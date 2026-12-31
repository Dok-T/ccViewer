//
//  InternetArchiveStorage.swift
//  RemoteCloud
//

import Foundation
import os.log
import SwiftUI

/// An item or a collection of https://archive.org. It can only be read.
/// An item shows its files, a collection its items. The S3 keys of an account (https://archive.org/account/s3.php)
/// are needed only for items that are not open to everyone.
public class InternetArchiveStorage: HTTPStorage {

    public override func getStorageType() -> CloudStorages {
        .InternetArchive
    }

    public convenience init(name: String) {
        self.init()
        service = CloudFactory.getServiceName(service: .InternetArchive)
        storageName = name
        // the servers of the archive send parts of files
        acceptRange = true
    }

    override var addressExample: String { "https://archive.org/details/…" }
    override var fieldLabels: (address: LocalizedStringKey, user: LocalizedStringKey, password: LocalizedStringKey) {
        ("Item or collection", "Access Key ID", "Secret Access Key")
    }

    private var identifier: String {
        get async { await InternetArchive.split(folderAddress: accessURI())?.identifier ?? "" }
    }

    public override func connectionSummary() async -> LocationConnectionSummary {
        LocationConnectionSummary(host: "archive.org", user: await accessUsername(), path: await identifier)
    }

    override func authCallcack(_ uri: String, _ user: String, _ pass: String) async -> Bool {
        guard let identifier = InternetArchive.identifier(uri) else {
            lastAuthError = String(localized: "This is not an item of the Internet Archive.")
            return false
        }
        let name = storageName ?? ""
        _ = await setKeyChain(key: "\(name)_accessURI", value: InternetArchive.folderAddress(identifier))
        _ = await setKeyChain(key: "\(name)_accessUsername", value: user)
        _ = await setKeyChain(key: "\(name)_accessPassword", value: pass)
        guard let answer = try? await metadata(identifier) else {
            lastAuthError = NetworkStorage.notReached("Internet Archive")
            return false
        }
        guard answer["metadata"] != nil else {
            lastAuthError = String(localized: "This is not an item of the Internet Archive.")
            return false
        }
        return true
    }

    /// The keys are read again with each request, and nothing tells that they are wrong
    public override var canReauth: Bool {
        get async { false }
    }

    // MARK: - requests

    private static func isArchive(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "archive.org" || host.hasSuffix(".archive.org")
    }

    override func readRequest(_ url: URL) -> URLRequest {
        var request = super.readRequest(url)
        // checkToken has read the keys before every request
        if InternetArchiveStorage.isArchive(url), !cache_accessUsername.isEmpty, !cache_accessPassword.isEmpty {
            request.setValue("LOW \(cache_accessUsername):\(cache_accessPassword)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// The front server sends every read on to the server that holds the item, and the system leaves the keys out there
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var request = request
        let keys = task.originalRequest?.value(forHTTPHeaderField: "Authorization")
        request.setValue(InternetArchiveStorage.isArchive(request.url) ? keys : nil, forHTTPHeaderField: "Authorization")
        completionHandler(request)
    }

    private func json(_ address: String, _ query: [URLQueryItem] = []) async throws -> [String: Any] {
        guard var parts = URLComponents(string: address) else { throw RetryError.Failed }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw RetryError.Failed }
        return try await callWithRetry(action: { [self] in
            let (data, _) = try await answer(to: readRequest(url))
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RetryError.Retry }
            return object
        }, maxCall: 5)
    }

    /// https://archive.org/developers/md-read.html . An unknown item has an empty answer.
    private func metadata(_ identifier: String) async throws -> [String: Any] {
        try await json("https://archive.org/metadata/\(identifier)")
    }

    // MARK: - list

    /// A collection shows this many items at most, those with the most downloads
    static let collectionItems = 10000

    override func entries(fileId: String) async -> [ListedItem]? {
        os_log("%{public}@", log: log, type: .debug, "entries(InternetArchive:\(storageName ?? "") \(fileId))")
        let address = fileId == "" ? await accessURI() : fileId
        guard let (identifier, folder) = InternetArchive.split(folderAddress: address), let item = try? await metadata(identifier) else { return nil }
        guard let details = item["metadata"] as? [String: Any] else { return nil }
        if folder == "", details["mediatype"] as? String == "collection" {
            // https://archive.org/developers/internetarchive/api.html : the scrape API gives long lists in one answer
            guard let answer = try? await json("https://archive.org/services/search/v1/scrape", [
                URLQueryItem(name: "q", value: "collection:\"\(identifier)\""),
                URLQueryItem(name: "fields", value: "identifier,title"),
                URLQueryItem(name: "sorts", value: "downloads desc"),
                URLQueryItem(name: "count", value: "\(InternetArchiveStorage.collectionItems)"),
            ]), let items = answer["items"] as? [[String: Any]] else { return nil }
            return InternetArchive.entries(items: items)
        }
        guard let files = item["files"] as? [[String: Any]] else { return nil }
        return InternetArchive.entries(files: files, identifier: identifier, folder: folder)
    }
}
