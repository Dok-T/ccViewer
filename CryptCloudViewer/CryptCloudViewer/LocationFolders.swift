//
//  LocationFolders.swift
//  CryptCloudViewer
//

import Foundation

import RemoteCloud

/// Finds and makes the folders of a location by their names
@MainActor
struct LocationFolders {
    enum Problem: Error {
        case noLocation
        /// the folder could not be created
        case noFolder(String)
    }
    
    let location: String
    let service: RemoteStorage
    
    init(location: String) async throws {
        // the first call waits until the locations are loaded
        _ = try? await CloudFactory.shared.syncLocationPreferences()
        guard let service = await CloudFactory.shared.storageList.get(location) else { throw Problem.noLocation }
        self.location = location
        self.service = service
    }
    
    /// Lists a folder now
    func items(in folderId: String) async -> [RemoteDataDTO] {
        await CloudFactory.shared.data.list(storage: location, targetID: folderId, force: true)
    }
    
    /// The file or folder at a path, nil when there is none. The top of the location has no item: use "" for its id.
    func item(at names: [String]) async -> RemoteDataDTO? {
        var found: RemoteDataDTO?
        for name in names {
            guard found == nil || found?.folder == true,
                  let next = await items(in: found?.id ?? "").first(where: { $0.name == name }) else { return nil }
            found = next
        }
        return found
    }
    
    /// The id of the folder at a path. Missing folders are created.
    func folder(at names: [String]) async throws -> String {
        var folderId = ""
        for name in names {
            folderId = try await subfolder(name, of: folderId)
        }
        return folderId
    }
    
    private func subfolder(_ name: String, of parentId: String) async throws -> String {
        func find() async -> String? {
            await items(in: parentId).first { $0.folder && $0.name == name }?.id
        }
        if let id = await find() {
            return id
        }
        guard let made = await service.mkdir(parentId: parentId, newname: name) else {
            throw Problem.noFolder(name)
        }
        // some services need a moment until the new folder is in the list
        try await Task.sleep(for: .seconds(1))
        return await find() ?? made
    }
}
