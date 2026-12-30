//
//  FileEnumerator.swift
//  FilesExtension
//

import FileProvider
import Foundation

/// Gives the system the items of a folder, or all known ones, and what has changed
final class FileEnumerator: NSObject, NSFileProviderEnumerator {
    private let files: LocationFiles
    private let container: LocationFiles.Container
    
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    
    init(files: LocationFiles, container: LocationFiles.Container) {
        self.files = files
        self.container = container
    }
    
    func invalidate() {
        let running = lock.withLock {
            defer { tasks = [:] }
            return tasks.values
        }
        for task in running {
            task.cancel()
        }
    }
    
    private func run(_ work: @escaping () async -> Void) {
        let id = UUID()
        lock.withLock {
            tasks[id] = Task {
                await work()
                _ = lock.withLock { tasks.removeValue(forKey: id) }
            }
        }
    }
    
    // the first page is one of the system
    private static let pagePrefix = "after "
    
    func enumerateItems(for observer: any NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        let text = String(decoding: page.rawValue, as: UTF8.self)
        let last = text.hasPrefix(Self.pagePrefix) ? String(text.dropFirst(Self.pagePrefix.count)) : nil
        let limit = max(1, observer.suggestedPageSize ?? 200)
        run { [files, container] in
            do {
                let result = try await files.items(of: container, after: last, limit: limit)
                observer.didEnumerate(result.items)
                observer.finishEnumerating(upTo: result.last.map { NSFileProviderPage(Data((Self.pagePrefix + $0).utf8)) })
            }
            catch {
                observer.finishEnumeratingWithError(FileProviderExtension.forSystem(error))
            }
        }
    }
    
    func enumerateChanges(for observer: any NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        let limit = max(1, observer.suggestedBatchSize ?? 200)
        run { [files, container] in
            do {
                guard let changes = try await files.changes(in: container, since: anchor.rawValue, limit: limit) else {
                    throw NSFileProviderError(.syncAnchorExpired)
                }
                if !changes.updated.isEmpty {
                    observer.didUpdate(changes.updated)
                }
                if !changes.removed.isEmpty {
                    observer.didDeleteItems(withIdentifiers: changes.removed.map(FileItem.identifier))
                }
                observer.finishEnumeratingChanges(upTo: NSFileProviderSyncAnchor(changes.anchor), moreComing: !changes.isLast)
            }
            catch {
                observer.finishEnumeratingWithError(FileProviderExtension.forSystem(error))
            }
        }
    }
    
    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        run { [files] in
            completionHandler((try? await files.anchor()).map { NSFileProviderSyncAnchor($0) })
        }
    }
}
