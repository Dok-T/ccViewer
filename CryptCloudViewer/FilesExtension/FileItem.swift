//
//  FileItem.swift
//  FilesExtension
//

import CryptoKit
import FileProvider
import Foundation
import UniformTypeIdentifiers

/// An item as the system wants it
final class FileItem: NSObject, NSFileProviderItem {
    private let node: FileNode
    private let isReadOnly: Bool
    
    init(_ node: FileNode, isReadOnly: Bool) {
        self.node = node
        self.isReadOnly = isReadOnly
    }
    
    /// The top of a location
    static func root(name: String, isReadOnly: Bool) -> FileItem {
        FileItem(FileNode(id: "", remoteId: "", parent: "", name: name, remoteName: name, folder: true, size: 0), isReadOnly: isReadOnly)
    }
    
    static func identifier(_ id: String) -> NSFileProviderItemIdentifier {
        id == "" ? .rootContainer : NSFileProviderItemIdentifier(id)
    }
    
    /// The id in the journal
    static func id(_ identifier: NSFileProviderItemIdentifier) -> String {
        identifier == .rootContainer ? "" : identifier.rawValue
    }
    
    static func contentVersion(_ node: FileNode) -> Data {
        Data(node.contentText.utf8)
    }
    
    var itemIdentifier: NSFileProviderItemIdentifier { Self.identifier(node.id) }
    
    var parentItemIdentifier: NSFileProviderItemIdentifier { Self.identifier(node.parent) }
    
    var filename: String { node.name }
    
    var contentType: UTType {
        guard !node.folder else { return .folder }
        let type = UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data
        // a file can have the ending of a document that is a folder
        return type.conforms(to: .directory) ? .data : type
    }
    
    var capabilities: NSFileProviderItemCapabilities {
        var result: NSFileProviderItemCapabilities = node.folder ? [.allowsReading, .allowsContentEnumerating] : [.allowsReading, .allowsEvicting]
        guard !isReadOnly else { return result }
        if node.folder {
            result.insert(.allowsAddingSubItems)
        }
        else {
            result.insert(.allowsWriting)
        }
        if node.id != "" {
            result.formUnion([.allowsRenaming, .allowsReparenting, .allowsDeleting])
        }
        return result
    }
    
    var documentSize: NSNumber? { node.folder ? nil : NSNumber(value: node.size) }
    
    var contentModificationDate: Date? { node.date }
    
    var itemVersion: NSFileProviderItemVersion {
        // the system takes 128 bytes at most, and a name can be longer
        NSFileProviderItemVersion(contentVersion: Self.contentVersion(node), metadataVersion: Data(SHA256.hash(data: Data(node.metadataText.utf8))))
    }
}
