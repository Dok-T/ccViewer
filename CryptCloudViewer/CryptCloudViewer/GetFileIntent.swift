//
//  GetFileIntent.swift
//  CryptCloudViewer
//

import AppIntents
import Foundation
internal import UniformTypeIdentifiers

import RemoteCloud

nonisolated enum GetFileError: Error, CustomLocalizedStringResourceConvertible {
    case locked
    case noLocation(String)
    case notFound(String)
    case notRead(String)
    
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .locked: "The app is locked. Open it and unlock it first."
        case .noLocation(let name): "There is no location named \(name)."
        case .notFound(let path): "\(path) was not found."
        case .notRead(let name): "\(name) could not be read."
        }
    }
}

/// Shortcuts must not be a way around the lock of the app
@MainActor
private func requireUnlocked() throws {
    if UserStateObject.shared.isPassworded, UserStateObject.shared.locked || LockCover.shared.isShown {
        throw GetFileError.locked
    }
}

/// Gives a file to the next action of a shortcut
nonisolated struct GetFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Get file"
    static let description = IntentDescription("Downloads a file of a location for the next action. If the app has a lock, the app has to be open and unlocked.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    
    @Parameter(title: "Location", optionsProvider: LocationOptions())
    var location: String
    
    @Parameter(title: "File", description: "The path of the file, for example Photos/2026/IMG_0001.HEIC")
    var path: String
    
    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$path) from \(\.$location)")
    }
    
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        try requireUnlocked()
        let extraTime = ExtraTime()
        defer { extraTime.end() }
        guard let folders = try? await LocationFolders(location: location) else {
            throw GetFileError.noLocation(location)
        }
        guard let names = PathNames.split(path), let item = await folders.item(at: names), !item.folder, let id = item.id else {
            throw GetFileError.notFound(path)
        }
        let name = item.name ?? ""
        guard let url = await FileSharing.download(storage: location, fileId: id) else {
            throw GetFileError.notRead(name)
        }
        return .result(value: IntentFile(fileURL: url, filename: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)))
    }
}

/// Gives the names of the files in a folder, for "Repeat with Each" and "Get file"
nonisolated struct ListFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "List files"
    static let description = IntentDescription("Gives the names of the files in a folder of a location. If the app has a lock, the app has to be open and unlocked.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    
    @Parameter(title: "Location", optionsProvider: LocationOptions())
    var location: String
    
    @Parameter(title: "Folder", description: "For example Photos/2026. Empty for the top of the location.")
    var folder: String?
    
    static var parameterSummary: some ParameterSummary {
        Summary("List the files of \(\.$location)") {
            \.$folder
        }
    }
    
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        try requireUnlocked()
        guard let folders = try? await LocationFolders(location: location) else {
            throw GetFileError.noLocation(location)
        }
        let path = folder ?? ""
        guard let names = PathNames.split(path) else {
            throw GetFileError.notFound(path)
        }
        var folderId = ""
        if !names.isEmpty {
            guard let item = await folders.item(at: names), item.folder, let id = item.id else {
                throw GetFileError.notFound(path)
            }
            folderId = id
        }
        let files = await folders.items(in: folderId).filter { !$0.folder }.compactMap(\.name)
        return .result(value: files.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }
}
