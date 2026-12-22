//
//  SaveFilesIntent.swift
//  CryptCloudViewer
//

import AppIntents
import UIKit

import RemoteCloud

nonisolated enum TakenNameAction: String, AppEnum {
    case skip
    case keepBoth
    
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "If the name is taken"
    static let caseDisplayRepresentations: [TakenNameAction: DisplayRepresentation] = [
        .skip: "Skip the file",
        .keepBoth: "Keep both files",
    ]
}

nonisolated enum SaveFilesError: Error, CustomLocalizedStringResourceConvertible {
    case noLocation(String)
    case badFolder(String)
    case noFolder(String)
    case notSaved(String)
    
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noLocation(let name): "There is no location named \(name)."
        case .badFolder(let path): "\(path) is not the path of a folder."
        case .noFolder(let name): "The folder \(name) could not be created."
        case .notSaved(let name): "\(name) could not be saved."
        }
    }
}

/// The names of the locations. With the lock of the app on they stay hidden, and the name has to be typed.
nonisolated struct LocationOptions: DynamicOptionsProvider {
    @MainActor
    func results() async throws -> [String] {
        if UserStateObject.shared.isPassworded {
            return []
        }
        let names = try await CloudFactory.shared.syncLocationPreferences().order
        let storages = await CloudFactory.shared.storageList.get()
        return names.filter { storages[$0] != nil }
    }
}

/// The action for the Shortcuts app. It only adds files: it shows nothing of what is stored, and it replaces nothing,
/// so an automation can also run it while the device or the app is locked.
nonisolated struct SaveFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Save files"
    static let description = IntentDescription("Uploads files to a folder of a location. It fails if a file could not be saved, so the next action runs only when everything is there. Open the app before you send large files.")
    
    @Parameter(title: "Files")
    var files: [IntentFile]
    
    @Parameter(title: "Location", optionsProvider: LocationOptions())
    var location: String
    
    @Parameter(title: "Folder", description: "For example Photos/2026. Missing folders are created.")
    var folder: String?
    
    @Parameter(title: "If the name is taken", default: .skip)
    var takenName: TakenNameAction
    
    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$files) to \(\.$location)") {
            \.$folder
            \.$takenName
        }
    }
    
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let extraTime = ExtraTime()
        defer { extraTime.end() }
        
        // the first call waits until the locations are loaded
        _ = try? await CloudFactory.shared.syncLocationPreferences()
        guard let service = await CloudFactory.shared.storageList.get(location) else {
            throw SaveFilesError.noLocation(location)
        }
        guard let names = Self.folderNames(folder ?? "") else {
            throw SaveFilesError.badFolder(folder ?? "")
        }
        var folderId = ""
        for name in names {
            folderId = try await subfolder(name, of: folderId, service: service)
        }
        
        var taken = Set(await items(in: folderId).compactMap(\.name))
        var saved = 0
        for file in files {
            var name = safeFileName(file.filename)
            if taken.contains(name) {
                if takenName == .skip {
                    continue
                }
                name = Self.freeName(name, taken: taken)
            }
            let copy = try await Self.localCopy(of: file)
            defer { try? FileManager.default.removeItem(at: copy) }
            let id = try await service.upload(parentId: folderId, uploadname: name, target: copy) { _, _ in
                try Task.checkCancellation()
            }
            guard id != nil else {
                throw SaveFilesError.notSaved(name)
            }
            taken.insert(name)
            saved += 1
        }
        return .result(value: saved)
    }
    
    @MainActor
    private func items(in folderId: String) async -> [RemoteDataDTO] {
        await CloudFactory.shared.data.list(storage: location, targetID: folderId, force: true)
    }
    
    @MainActor
    private func subfolder(_ name: String, of parentId: String, service: RemoteStorage) async throws -> String {
        func find() async -> String? {
            await items(in: parentId).first { $0.folder && $0.name == name }?.id
        }
        if let id = await find() {
            return id
        }
        guard let made = await service.mkdir(parentId: parentId, newname: name) else {
            throw SaveFilesError.noFolder(name)
        }
        // some services need a moment until the new folder is in the list
        try await Task.sleep(for: .seconds(1))
        return await find() ?? made
    }
    
    /// "Photos/2026/" gives Photos, 2026. nil: the path leads out of the location.
    static func folderNames(_ path: String) -> [String]? {
        let names = path.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." }
        return names.contains("..") ? nil : names
    }
    
    /// "a.jpg" gives "a (2).jpg", or the next number that is free
    static func freeName(_ name: String, taken: Set<String>) -> String {
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let candidate = "\(base) (\(number))" + (ext.isEmpty ? "" : ".\(ext)")
            if !taken.contains(candidate) {
                return candidate
            }
            number += 1
        }
    }
    
    /// the upload deletes its file, and the one of the shortcut is not ours
    @concurrent
    private static func localCopy(of file: IntentFile) async throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
        if let url = file.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            try FileManager.default.copyItem(at: url, to: copy)
        }
        else {
            try file.data.write(to: copy)
        }
        return copy
    }
}

/// Asks the system not to stop the app at once when it leaves the screen
private class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    
    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                self?.end()
            }
        }
    }
    
    func end() {
        if id != .invalid {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
}
