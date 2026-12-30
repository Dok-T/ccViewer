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
        
        guard let folders = try? await LocationFolders(location: location) else {
            throw SaveFilesError.noLocation(location)
        }
        guard let names = PathNames.split(folder ?? "") else {
            throw SaveFilesError.badFolder(folder ?? "")
        }
        let folderId: String
        do {
            folderId = try await folders.folder(at: names)
        }
        catch LocationFolders.Problem.noFolder(let name) {
            throw SaveFilesError.noFolder(name)
        }
        
        var taken = Set(await folders.items(in: folderId).compactMap(\.name))
        var saved = 0
        for file in files {
            var name = safeFileName(file.filename)
            if taken.contains(name) {
                if takenName == .skip {
                    continue
                }
                name = PathNames.free(name) { taken.contains($0) }
            }
            let copy = try await Self.localCopy(of: file)
            defer { try? FileManager.default.removeItem(at: copy) }
            let id = try await folders.service.upload(parentId: folderId, uploadname: name, target: copy) { _, _ in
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
class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    
    /// - Parameter onExpire: called when the time is over, just before the app is stopped
    init(onExpire: (() -> Void)? = nil) {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                onExpire?()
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
