//
//  ShareFile.swift
//  CryptCloudViewer
//

import SwiftUI
import UIKit
import CoreTransferable
internal import UniformTypeIdentifiers

import RemoteCloud

/// A name that is safe as the last part of a path. Some services allow "/" in a name, and a name is
/// whatever the server says.
func safeFileName(_ name: String) -> String {
    let safe = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\0", with: "")
    return ["", ".", ".."].contains(safe) ? "file" : safe
}

/// Gives files to other apps
enum FileSharing {
    private static let prefix = "share-"
    
    /// An empty folder of its own for each file, so the file can have its real name
    private static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    
    /// what an earlier share or drag left behind (the other app reads the file after we have handed it over)
    private static func removeOldFolders() {
        let temporary = FileManager.default.temporaryDirectory
        let folders = (try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix(prefix) {
            let made = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if made.timeIntervalSinceNow < -3600 {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }
    
    /// Downloads the file, with its progress in the toolbar. nil: failed or stopped.
    static func download(storage: String, fileId: String) async -> URL? {
        removeOldFolders()
        guard let item = await CloudFactory.shared.data.getData(storage: storage, fileId: fileId)?.getItem(), !item.isFolder,
              let folder = try? makeFolder() else {
            return nil
        }
        let url = folder.appendingPathComponent(safeFileName(item.name), isDirectory: false)
        await DownloadProgressManeger.shared.download(outUrl: url, item: item)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return url
    }
    
    @MainActor
    static func share(storage: String, fileIds: [String]) async {
        var urls: [URL] = []
        for fileId in fileIds {
            if let url = await download(storage: storage, fileId: fileId) {
                urls.append(url)
            }
        }
        if !urls.isEmpty {
            present(urls)
        }
    }
    
    @MainActor
    static func share(data: Data, name: String) {
        removeOldFolders()
        guard let folder = try? makeFolder() else { return }
        let url = folder.appendingPathComponent(safeFileName(name), isDirectory: false)
        guard (try? data.write(to: url)) != nil else { return }
        present([url])
    }
    
    @MainActor
    private static func present(_ urls: [URL]) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // the window of the app itself, not the one of the lock
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let root = scene.windows.first(where: { $0.windowLevel == .normal && $0.rootViewController != nil })?.rootViewController else {
            return
        }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        sheet.completionWithItemsHandler = { activity, completed, _, _ in
            // after an activity that was given up the sheet is still there for another one
            if completed || activity == nil {
                for url in urls {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
            }
        }
        // iPad shows it as a popover, which needs a place
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}

extension View {
    /// Lets a file go to another app with drag and drop
    @ViewBuilder
    func draggableFile(_ item: RemoteDataDTO) -> some View {
        if !item.folder, let storage = item.storage, let id = item.id {
            draggable(RemoteFileDrag(storage: storage, id: id))
        }
        else {
            self
        }
    }
}

/// The long press on a file in the list. It opens the raw data; on iPad, where a long press also starts a drag,
/// it shows a menu instead.
struct FileRowActions<Menu: View>: ViewModifier {
    let item: RemoteDataDTO
    let openRaw: () -> Void
    @ViewBuilder let menu: () -> Menu
    
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content
                .contextMenu(menuItems: menu)
                .draggableFile(item)
        }
        else {
            content
                .onLongPressGesture(minimumDuration: 1.0, perform: openRaw)
        }
    }
}

/// A file that is dragged to another app. It is downloaded when it is dropped.
struct RemoteFileDrag: Transferable {
    let storage: String
    let id: String
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { file in
            guard let url = await FileSharing.download(storage: file.storage, fileId: file.id) else {
                throw CocoaError(.fileReadUnknown)
            }
            return SentTransferredFile(url)
        }
    }
}
