//
//  FileProviderExtension.swift
//  FilesExtension
//

import FileProvider
import Foundation

/// Shows a location of ccViewer in the Files app. The system makes one object for each location that is turned on in the app.
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension {
    private let files: LocationFiles
    
    required init(domain: NSFileProviderDomain) {
        files = .files(of: domain)
        super.init()
    }
    
    func invalidate() {
    }
    
    /// The system knows the errors of two domains only
    static func forSystem(_ error: Error) -> Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CocoaError(.userCancelled)
        }
        let domain = (error as NSError).domain
        if domain == NSFileProviderError.errorDomain || domain == NSCocoaErrorDomain {
            return error
        }
        return NSFileProviderError(error is URLError ? .serverUnreachable : .cannotSynchronize)
    }
    
    private func run(_ work: @escaping (LocationFiles, Progress) async throws -> Void, failed: @escaping (Error) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        let task = Task { [files] in
            do {
                try await work(files, progress)
            }
            catch {
                failed(progress.isCancelled ? CocoaError(.userCancelled) : Self.forSystem(error))
            }
        }
        progress.cancellationHandler = {
            task.cancel()
        }
        return progress
    }
    
    func item(for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        run { files, _ in
            completionHandler(try await files.item(for: identifier), nil)
        } failed: {
            completionHandler(nil, $0)
        }
    }
    
    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion?, request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        run { files, progress in
            let (url, item) = try await files.fetch(FileItem.id(itemIdentifier), progress: progress)
            completionHandler(url, item, nil)
        } failed: {
            completionHandler(nil, nil, $0)
        }
    }
    
    func createItem(basedOn itemTemplate: NSFileProviderItem, fields: NSFileProviderItemFields, contents url: URL?,
                    options: NSFileProviderCreateItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        run { files, progress in
            let item = try await files.create(itemTemplate, contents: url, mayExist: options.contains(.mayAlreadyExist), progress: progress)
            completionHandler(item, [], false, nil)
        } failed: {
            completionHandler(nil, [], false, $0)
        }
    }
    
    func modifyItem(_ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion, changedFields: NSFileProviderItemFields, contents newContents: URL?,
                    options: NSFileProviderModifyItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        run { files, progress in
            let (result, fetch) = try await files.modify(FileItem.id(item.itemIdentifier), to: item, base: version, fields: changedFields,
                                                         contents: newContents, progress: progress)
            completionHandler(result, [], fetch, nil)
        } failed: {
            completionHandler(nil, [], false, $0)
        }
    }
    
    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion, options: NSFileProviderDeleteItemOptions = [],
                    request: NSFileProviderRequest, completionHandler: @escaping (Error?) -> Void) -> Progress {
        run { files, _ in
            try await files.delete(FileItem.id(identifier), base: version, isRecursive: options.contains(.recursive))
            completionHandler(nil)
        } failed: {
            completionHandler($0)
        }
    }
    
    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        switch containerItemIdentifier {
        case .trashContainer:
            // deleted items go to the trash of the service, if it has one
            throw CocoaError(.featureUnsupported)
        case .workingSet:
            return FileEnumerator(files: files, container: .all)
        default:
            return FileEnumerator(files: files, container: .folder(FileItem.id(containerItemIdentifier)))
        }
    }
}
