//
//  ListedItem.swift
//  RemoteCloud
//

import Foundation

/// A file or folder in the answer of a service
struct ListedItem: Equatable {
    var id: String
    var name: String
    var folder: Bool
    /// nil: not known yet
    var size: Int64?
    var date: Date?
    /// for a storage made on another one: where the item is there
    var baseStorage: String?
    var baseId: String?
}
