//
//  LayeredStorage.swift
//  RemoteCloud
//

import Foundation

enum LayerError: LocalizedError {
    case readOnly
    case partName
    case incomplete
    
    var errorDescription: String? {
        switch self {
        case .readOnly:
            String(localized: "This item is in a read-only folder.")
        case .partName:
            String(localized: "This name is kept for the parts of split files.")
        case .incomplete:
            String(localized: "The parts of this file do not fit together.")
        }
    }
}

/// A storage that shows the folders of other storages in another arrangement. Its rows in the local database are
/// made anew from the rows of the storages below after every listing and every change.
public class LayeredStorage: ChildStorage {
    /// The content of a folder, from what the local database knows of the storages below
    func arranged(folder fileId: String) async -> [ListedItem] {
        []
    }
    
    /// Writes the folder as it is now to the local database.
    func show(_ fileId: String) async {
        let path = fileId == "" ? "" : await getParentPath(parentId: fileId) ?? ""
        await replaceChildren(of: fileId, path: path, with: arranged(folder: fileId))
    }
    
    func items(in storage: String, folder: String) async -> [LayerItem] {
        await CloudFactory.shared.data.listData(storage: storage, parentID: folder).compactMap { row in
            guard let id = row.id, let name = row.name else { return nil }
            return LayerItem(id: id, name: name, folder: row.folder, size: row.size, date: row.mdate)
        }
    }
    
    func base(_ name: String) async -> RemoteStorageBase? {
        await CloudFactory.shared.storageList.get(name) as? RemoteStorageBase
    }
    
    func parent(of fileId: String) async -> String? {
        await CloudFactory.shared.data.getData(storage: storageName ?? "", fileId: fileId)?.parent
    }
    
    /// Changes several items that belong together and gives their new ids. When one cannot be changed, the ones
    /// before it are changed back, and the result is nil.
    func changeAll(_ ids: [String], change: (Int, String) async -> String?, back: (Int, String) async -> String?) async -> [String]? {
        var changed: [String] = []
        for (index, id) in ids.enumerated() {
            guard let new = await change(index, id) else {
                for (index, id) in changed.enumerated().reversed() {
                    _ = await back(index, id)
                }
                return nil
            }
            changed.append(new)
        }
        return changed
    }
}
