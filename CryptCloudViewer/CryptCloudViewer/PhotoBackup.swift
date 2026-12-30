//
//  PhotoBackup.swift
//  CryptCloudViewer
//

import SwiftUI
import UIKit
import Photos
import Network
import CryptoKit
import BackgroundTasks

import RemoteCloud

/// Uploads the photos and videos of the device to a folder of a location.
///
/// It runs while the app is open, goes on for a short time after the app is left, and now and then when the
/// system gives the app time in the background. It only adds files. Photos leave the device only with freeSpace().
@Observable
final class PhotoBackup {
    static let shared = PhotoBackup()
    
    private static let settingsKey = "photoBackup"
    
    var settings: PhotoBackupSettings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
            if settings.location != oldValue.location || !settings.isOn {
                stop()
            }
        }
    }
    
    enum Problem: Error, Equatable {
        case noAccess
        case noLocation(String)
        case badFolder(String)
        case noFolder(String)
        case noConnection
        case notSaved(String)
        
        var text: LocalizedStringResource {
            switch self {
            case .noAccess: "The app may not read your photos. Allow it in the Settings app."
            case .noLocation(let name): "There is no location named \(name)."
            case .badFolder(let path): "\(path) is not the path of a folder."
            case .noFolder(let name): "The folder \(name) could not be created."
            case .noConnection: "Waiting for a connection that may be used"
            case .notSaved(let name): "\(name) could not be saved."
            }
        }
    }
    
    private(set) var isRunning = false
    private(set) var done = 0
    private(set) var total = 0
    private(set) var current: String?
    private(set) var problem: Problem?
    
    @ObservationIgnored private var work: Task<Void, Never>?
    /// the settings of the last run
    @ObservationIgnored private var used: PhotoBackupSettings?
    @ObservationIgnored private var log = PhotoBackupLog()
    /// the location whose log that is
    @ObservationIgnored private var logLocation: String?
    
    private init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(PhotoBackupSettings.self, from: $0) }
            ?? PhotoBackupSettings()
        if settings.device.isEmpty {
            settings.device = UIDevice.current.name
        }
    }
    
    /// Asks for the photos when the user turns the backup on
    static func requestAccess() async -> Bool {
        switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
        case .authorized, .limited: true
        default: false
        }
    }
    
    private static var hasAccess: Bool {
        [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }
    
    // MARK: - run
    
    func start() {
        guard settings.isOn, work == nil else { return }
        isRunning = true
        problem = nil
        let task = Task {
            // the system stops the app at once otherwise when it leaves the screen
            let extraTime = ExtraTime(onExpire: { [weak self] in self?.work?.cancel() })
            await run()
            extraTime.end()
            current = nil
            isRunning = false
            work = nil
        }
        work = task
    }
    
    func stop() {
        work?.cancel()
    }
    
    /// Goes on with the settings as they are now
    func settingsAreDone() {
        guard isRunning, settings != used else {
            start()
            return
        }
        Task {
            await finish()
            start()
        }
    }
    
    /// Stops, and comes back when nothing runs any more
    private func finish() async {
        work?.cancel()
        await work?.value
    }
    
    /// What this run knows about the folders of the location
    private struct Folders {
        let location: LocationFolders
        private var ids: [[String]: String] = [:]
        /// the names in lower case with the sizes, by the id of the folder
        var names: [String: [String: Int64]] = [:]
        
        init(_ location: LocationFolders) {
            self.location = location
        }
        
        mutating func id(of path: [String]) async throws -> String {
            if let id = ids[path] {
                return id
            }
            let id = try await location.folder(at: path)
            ids[path] = id
            names[id] = Dictionary(await location.items(in: id).compactMap { item in item.name.map { ($0.lowercased(), item.size) } },
                                   uniquingKeysWith: { first, _ in first })
            return id
        }
    }
    
    private func run() async {
        let settings = settings
        used = settings
        done = 0
        total = 0
        guard Self.hasAccess else {
            problem = .noAccess
            return
        }
        guard await Self.mayUse(NWPathMonitor().first(where: { _ in true }), wifiOnly: settings.wifiOnly) else {
            problem = .noConnection
            return
        }
        guard let location = try? await LocationFolders(location: settings.location) else {
            problem = .noLocation(settings.location)
            return
        }
        await openLog(of: settings.location)
        
        // stops when the device leaves the Wi-Fi
        let guardian = Task { [weak self] in
            for await path in NWPathMonitor() {
                if !Self.mayUse(path, wifiOnly: settings.wifiOnly) {
                    self?.problem = .noConnection
                    self?.stop()
                    return
                }
            }
        }
        defer { guardian.cancel() }
        
        let photos = await Self.photosToSave(settings, log: log)
        total = photos.count
        var folders = Folders(location)
        var failuresInARow = 0
        for id in photos {
            if Task.isCancelled {
                return
            }
            // it may have been deleted since
            if let photo = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
                do {
                    try await save(photo, settings: settings, folders: &folders)
                    failuresInARow = 0
                }
                catch LocationFolders.Problem.noFolder(let name) {
                    problem = .noFolder(name)
                    return
                }
                catch let found as Problem {
                    problem = found
                    if case .badFolder = found {
                        return
                    }
                    failuresInARow += 1
                }
                catch {
                    if Task.isCancelled {
                        return
                    }
                    problem = .notSaved(current ?? "")
                    failuresInARow += 1
                }
                // one bad file is no reason to stop, a service that is down is one
                if failuresInARow >= 3 {
                    return
                }
            }
            done += 1
        }
    }
    
    nonisolated private static func mayUse(_ path: NWPath?, wifiOnly: Bool) -> Bool {
        guard let path, path.status == .satisfied else { return false }
        // the hotspot of a phone is Wi-Fi too, but is paid for as mobile data
        return !wifiOnly || !(path.isExpensive || path.usesInterfaceType(.cellular))
    }
    
    /// The oldest first
    @concurrent
    private static func photosToSave(_ settings: PhotoBackupSettings, log: PhotoBackupLog) async -> [String] {
        guard settings.photos || settings.videos else { return [] }
        var ids: [String] = []
        fetch(settings).enumerateObjects { photo, _, _ in
            if log.needsWork(photo.localIdentifier, changed: photo.changed, maxSize: settings.maxSize) {
                ids.append(photo.localIdentifier)
            }
        }
        return ids
    }
    
    nonisolated private static func fetch(_ settings: PhotoBackupSettings) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = .typeUserLibrary
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var kinds: [NSPredicate] = []
        if settings.photos {
            kinds.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
        }
        if settings.videos {
            kinds.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        }
        var all: [NSPredicate] = [NSCompoundPredicate(orPredicateWithSubpredicates: kinds)]
        if let since = settings.since {
            all.append(NSPredicate(format: "creationDate >= %@", since as NSDate))
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: all)
        return PHAsset.fetchAssets(with: options)
    }
    
    /// The files of a photo that are saved: the originals, and what an edit made of them
    private static let originals: [PHAssetResourceType] = [.photo, .video, .pairedVideo, .alternatePhoto]
    private static let edited: [PHAssetResourceType] = [.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]
    
    private func save(_ photo: PHAsset, settings: PhotoBackupSettings, folders: inout Folders) async throws {
        let id = photo.localIdentifier
        let changed = photo.changed
        let resources = PHAssetResource.assetResources(for: photo)
        guard let main = resources.first(where: { [.photo, .video].contains($0.type) }) ?? resources.first else { return }
        let date = photo.creationDate ?? Date()
        let (mainName, _) = PathNames.parts(of: main.originalFilename)
        guard let path = NamePattern(settings.folder).folders(date: date, device: settings.device, name: mainName) else {
            throw Problem.badFolder(settings.folder)
        }
        
        for resource in resources where Self.originals.contains(resource.type) || Self.edited.contains(resource.type) {
            let kind = String(resource.type.rawValue)
            let isEdited = Self.edited.contains(resource.type)
            let known = log.photos[id]?.files[kind]
            // an original never changes
            if known != nil, !isEdited {
                continue
            }
            if let tooBig = log.photos[id]?.tooBig[kind], settings.maxSize > 0, tooBig > settings.maxSize {
                continue
            }
            // all edited files have the same name in the library
            var original = resource.originalFilename
            if isEdited {
                original = "\(mainName) (edited)\(PathNames.parts(of: original).ext)"
            }
            let wanted = NamePattern(settings.fileName).file(date: date, device: settings.device, original: safeFileName(original))
            current = wanted
            
            let copy: PhotoFileCopy.Result
            do {
                copy = try await PhotoFileCopy.make(of: resource, maxSize: settings.maxSize)
            }
            catch PhotoFileCopy.Problem.tooBig(let size) {
                try write(.init(photo: id, kind: kind, tooBig: size))
                continue
            }
            defer { try? FileManager.default.removeItem(at: copy.url) }
            if let known, known.digest == copy.digest, known.size == copy.size {
                continue
            }
            
            let folder = try await folders.id(of: path)
            var uploaded = false
            let name: String
            switch log.name(for: wanted, size: copy.size, folder: folder, taken: folders.names[folder] ?? [:]) {
            case .same(let there):
                name = there
            case .free(let free):
                name = free
                // some services take the date of the file
                try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: copy.url.path(percentEncoded: false))
                let made = try await folders.location.service.upload(parentId: folder, uploadname: name, target: copy.url) { _, _ in
                    try Task.checkCancellation()
                }
                guard made != nil else {
                    throw Problem.notSaved(name)
                }
                uploaded = true
                folders.names[folder, default: [:]][name.lowercased()] = copy.size
            }
            try write(.init(photo: id, kind: kind, stored: .init(folder: folder, name: name, size: copy.size, uploaded: uploaded, digest: copy.digest)))
        }
        try write(.init(photo: id, finished: changed))
    }
    
    // MARK: - log
    
    private static func logURL(of location: String) -> URL {
        // a name of a location can hold any character
        let name = SHA256.hash(data: Data(location.utf8)).map { String(format: "%02x", $0) }.joined()
        return logFolder.appending(path: "\(name).jsonl", directoryHint: .notDirectory)
    }
    
    private static var logFolder: URL {
        URL.applicationSupportDirectory.appending(path: "PhotoBackup", directoryHint: .isDirectory)
    }
    
    private func openLog(of location: String) async {
        guard logLocation != location else { return }
        log = await Self.readLog(Self.logURL(of: location))
        logLocation = location
    }
    
    @concurrent
    private static func readLog(_ url: URL) async -> PhotoBackupLog {
        PhotoBackupLog((try? Data(contentsOf: url)) ?? Data())
    }
    
    private func write(_ line: PhotoBackupLog.Line) throws {
        guard let logLocation else { return }
        let url = Self.logURL(of: logLocation)
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.createDirectory(at: Self.logFolder, withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        // a line that was cut when the app was stopped must not spoil this one: empty lines do not matter
        try file.seekToEnd()
        try file.write(contentsOf: Data("\n".utf8) + line.data)
        log.add(line)
    }
    
    /// Everything is saved again, except for files that are still there under the same name
    func forgetAll() async {
        await finish()
        try? FileManager.default.removeItem(at: Self.logURL(of: settings.location))
        logLocation = nil
        problem = nil
    }
    
    /// All data of the app is deleted
    func reset() async {
        await finish()
        try? FileManager.default.removeItem(at: Self.logFolder)
        logLocation = nil
        problem = nil
        settings = PhotoBackupSettings(device: UIDevice.current.name)
    }
    
    func locationWasRenamed(from oldName: String, to newName: String) async {
        let wasRunning = isRunning
        if settings.location == oldName {
            await finish()
        }
        try? FileManager.default.moveItem(at: Self.logURL(of: oldName), to: Self.logURL(of: newName))
        if logLocation == oldName {
            logLocation = nil
        }
        if settings.location == oldName {
            settings.location = newName
            if wasRunning {
                start()
            }
        }
    }
    
    /// A new location of the same name is another place, and nothing is stored there
    func locationsWereRemoved(_ names: [String]) async {
        if names.contains(settings.location) {
            await finish()
            settings.isOn = false
            settings.location = ""
        }
        for name in names {
            try? FileManager.default.removeItem(at: Self.logURL(of: name))
            if logLocation == name {
                logLocation = nil
            }
        }
    }
    
    // MARK: - free space
    
    /// The photos of the device whose files are all in the location, looked up now
    func photosSafeToDelete() async -> [String] {
        guard Self.hasAccess, let location = try? await LocationFolders(location: settings.location) else { return [] }
        await openLog(of: settings.location)
        let known = log
        var sizes: [String: [String: Int64]] = [:]
        for folder in Set(known.photos.values.flatMap { $0.files.values.map(\.folder) }) {
            sizes[folder] = Dictionary(await location.items(in: folder).compactMap { item in item.name.map { ($0, item.size) } },
                                       uniquingKeysWith: { _, _ in -1 })
        }
        return await Self.photosSafeToDelete(log: known, sizes: sizes)
    }
    
    @concurrent
    private static func photosSafeToDelete(log: PhotoBackupLog, sizes: [String: [String: Int64]]) async -> [String] {
        var ids: [String] = []
        PHAsset.fetchAssets(withLocalIdentifiers: Array(log.photos.keys), options: nil).enumerateObjects { photo, _, _ in
            if log.isSafeToDelete(photo.localIdentifier, changed: photo.changed, sizes: { sizes[$0] ?? [:] }) {
                ids.append(photo.localIdentifier)
            }
        }
        return ids
    }
    
    /// The system asks the user, and keeps the photos in "Recently Deleted" for some time.
    /// - Returns: false when the user said no
    @concurrent
    static func delete(_ ids: [String]) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
            return true
        }
        catch {
            return false
        }
    }
    
    // MARK: - background
    
    /// The identifier in the Info.plist. It is not made from the bundle identifier: tools that install an IPA change that one.
    private static let taskIdentifier = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?
        .first { $0.hasSuffix(".photos") }
    
    /// Has to be called before the app has finished launching
    static func registerBackgroundTask() {
        guard let taskIdentifier else { return }
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { task in
            MainActor.assumeIsolated {
                let backup = PhotoBackup.shared
                task.expirationHandler = {
                    Task { @MainActor in backup.stop() }
                }
                backup.start()
                Task {
                    await backup.work?.value
                    scheduleBackgroundTask()
                    task.setTaskCompleted(success: backup.problem == nil)
                }
            }
        }
    }
    
    static func scheduleBackgroundTask() {
        guard let taskIdentifier, shared.settings.isOn else { return }
        let request = BGProcessingTaskRequest(identifier: taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        // it fails where the system has no background tasks: then the backup runs when the app is open
        try? BGTaskScheduler.shared.submit(request)
    }
}

nonisolated private extension PHAsset {
    var changed: Double { modificationDate?.timeIntervalSinceReferenceDate ?? 0 }
}

/// Copies a file of the photo library, from iCloud when it is not on the device
nonisolated private final class PhotoFileCopy: @unchecked Sendable {
    struct Result {
        let url: URL
        let size: Int64
        let digest: String
    }
    
    enum Problem: Error {
        /// with the size at which it was stopped
        case tooBig(Int64)
    }
    
    private let lock = NSLock()
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
    private let file: FileHandle
    private let maxSize: Int64
    private var size: Int64 = 0
    private var hash = SHA256()
    private var request: PHAssetResourceDataRequestID?
    private var continuation: CheckedContinuation<Result, Error>?
    private var ended = false
    
    private init(maxSize: Int64) throws {
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        self.maxSize = maxSize
    }
    
    /// - Parameter maxSize: 0 for no limit
    static func make(of resource: PHAssetResource, maxSize: Int64) async throws -> Result {
        let copy = try PhotoFileCopy(maxSize: maxSize)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { copy.start(resource, $0) }
        } onCancel: {
            copy.end(CancellationError())
        }
    }
    
    private func start(_ resource: PHAssetResource, _ continuation: CheckedContinuation<Result, Error>) {
        let stopped = lock.withLock {
            self.continuation = ended ? nil : continuation
            return ended
        }
        if stopped {
            continuation.resume(throwing: CancellationError())
            return
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let id = PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
            self.add(data)
        } completionHandler: { error in
            self.end(error)
        }
        let late = lock.withLock {
            request = id
            return ended
        }
        if late {
            PHAssetResourceManager.default().cancelDataRequest(id)
        }
    }
    
    private func add(_ data: Data) {
        let problem: Error? = lock.withLock {
            guard !ended else { return nil }
            size += Int64(data.count)
            if maxSize > 0, size > maxSize {
                return Problem.tooBig(size)
            }
            hash.update(data: data)
            do {
                try file.write(contentsOf: data)
                return nil
            }
            catch {
                return error
            }
        }
        if let problem {
            end(problem)
        }
    }
    
    /// - Parameter problem: nil when the file is complete
    private func end(_ problem: Error?) {
        lock.lock()
        guard !ended else {
            lock.unlock()
            return
        }
        ended = true
        var problem = problem
        do {
            try file.close()
        }
        catch {
            problem = problem ?? error
        }
        let continuation = continuation
        self.continuation = nil
        let request = request
        let result = Result(url: url, size: size, digest: hash.finalize().map { String(format: "%02x", $0) }.joined())
        lock.unlock()
        
        if let problem {
            if let request {
                PHAssetResourceManager.default().cancelDataRequest(request)
            }
            try? FileManager.default.removeItem(at: url)
            continuation?.resume(throwing: problem)
        }
        else {
            continuation?.resume(returning: result)
        }
    }
}
