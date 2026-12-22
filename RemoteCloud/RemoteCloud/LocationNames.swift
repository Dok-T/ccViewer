//
//  LocationNames.swift
//  RemoteCloud
//
//  tests/run-location-names.sh compiles this file on Linux: it may only import Foundation.
//

import Foundation

/// Play marks and playlists hold the name of their location, and iCloud shares them with devices where the location
/// may have its old name. So a renamed location keeps its first name in them.
struct LocationNames {
    private static let key = "locationFirstNames"
    /// current name -> first name, for the renamed locations
    private(set) var first: [String: String]
    
    init(_ first: [String: String] = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]) {
        self.first = first
    }
    
    /// the name to store for a location of this device
    func stored(_ name: String) -> String {
        if let origin = first[name] {
            return origin
        }
        // a new location with the old name of a renamed one: keep the two apart
        let taken = Set(first.values)
        var result = name
        var number = 2
        while taken.contains(result) {
            result = "\(name)\t\(number)"
            number += 1
        }
        return result
    }
    
    /// the location of this device for a stored name
    func current(_ stored: String) -> String {
        if let name = first.first(where: { $0.value == stored })?.key {
            return name
        }
        let parts = stored.components(separatedBy: "\t")
        return parts.count == 2 && self.stored(parts[0]) == stored ? parts[0] : stored
    }
    
    /// The id of a file in an encrypted folder is "<base location>\n<id there>"
    func storedID(_ id: String) -> String {
        map(id: id, stored)
    }
    
    func currentID(_ id: String) -> String {
        map(id: id, current)
    }
    
    private func map(id: String, _ change: (String) -> String) -> String {
        guard !first.isEmpty, id.contains("\n") else { return id }
        var parts = id.components(separatedBy: "\n")
        for i in parts.indices.dropLast() {
            parts[i] = change(parts[i])
        }
        return parts.joined(separator: "\n")
    }
    
    mutating func rename(from old: String, to new: String) {
        let origin = stored(old)
        first[old] = nil
        first[new] = origin == new ? nil : origin
    }
    
    mutating func forget(_ name: String) {
        first[name] = nil
    }
    
    func save() {
        UserDefaults.standard.set(first, forKey: Self.key)
    }
}
