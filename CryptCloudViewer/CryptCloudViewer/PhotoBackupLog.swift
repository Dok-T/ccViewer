//
//  PhotoBackupLog.swift
//  CryptCloudViewer
//
//  What the photo backup has to do and what it has done.
//  tests/run-photo-backup-log.sh compiles this file on Linux: it may only import Foundation.
//

import Foundation

nonisolated struct PhotoBackupSettings: Codable, Equatable {
    var isOn = false
    var location = ""
    var folder = "Photos/{YYYY}/{MM}"
    var fileName = "{name}"
    var device = ""
    var photos = true
    var videos = true
    /// only what was taken after this. nil: everything
    var since: Date?
    var wifiOnly = true
    /// larger files stay on the device. 0: no limit
    var maxSize: Int64 = 0
}

/// One line is added to a file for each thing done, so nothing is lost when the app is stopped at any moment.
nonisolated struct PhotoBackupLog {
    /// A file of a photo: a Live Photo has two, an edited one the original and the result
    struct Stored: Codable, Equatable {
        /// the id of the folder
        var folder: String
        var name: String
        var size: Int64
        /// false: a file of this name and size was already there. It may be another one, so the photo is never deleted.
        var uploaded: Bool
        var digest: String
    }
    
    struct Photo {
        var files: [String: Stored] = [:]
        /// where reading stopped because the file is larger than the limit
        var tooBig: [String: Int64] = [:]
        /// the photo as of this change needs nothing more
        var finished: Double?
    }
    
    struct Line: Codable {
        var photo: String
        var kind: String?
        var stored: Stored?
        var tooBig: Int64?
        var finished: Double?
        
        /// with the line break
        var data: Data {
            get throws {
                try JSONEncoder().encode(self) + Data("\n".utf8)
            }
        }
    }
    
    private(set) var photos: [String: Photo] = [:]
    private var names = Set<String>()
    
    init(_ data: Data = Data()) {
        let decoder = JSONDecoder()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            // the last one is cut when the app was stopped while writing it
            if let line = try? decoder.decode(Line.self, from: Data(line)) {
                add(line)
            }
        }
    }
    
    mutating func add(_ line: Line) {
        var photo = photos[line.photo] ?? Photo()
        if let kind = line.kind {
            if let stored = line.stored {
                photo.files[kind] = stored
                photo.tooBig[kind] = nil
                names.insert(Self.key(stored.folder, stored.name))
            }
            if let tooBig = line.tooBig {
                photo.tooBig[kind] = tooBig
            }
        }
        if let finished = line.finished {
            photo.finished = finished
        }
        photos[line.photo] = photo
    }
    
    private static func key(_ folder: String, _ name: String) -> String {
        "\(folder)\n\(name.lowercased())"
    }
    
    /// Does the file belong to a photo that is stored already?
    func isOurs(folder: String, name: String) -> Bool {
        names.contains(Self.key(folder, name))
    }
    
    /// - Parameter changed: when the photo was changed last
    func needsWork(_ photo: String, changed: Double, maxSize: Int64) -> Bool {
        guard let known = photos[photo], let finished = known.finished, abs(finished - changed) < 0.001 else { return true }
        // the limit was raised
        return known.tooBig.values.contains { maxSize == 0 || $0 <= maxSize }
    }
    
    /// Is every file of the photo, as it is now, still in the location?
    /// - Parameter sizes: the files in a folder, by their name
    func isSafeToDelete(_ photo: String, changed: Double, sizes: (_ folder: String) -> [String: Int64]) -> Bool {
        guard let known = photos[photo], !known.files.isEmpty, known.tooBig.isEmpty, !needsWork(photo, changed: changed, maxSize: 0) else { return false }
        return known.files.values.allSatisfy { $0.uploaded && $0.size > 0 && sizes($0.folder)[$0.name] == $0.size }
    }
    
    enum Name: Equatable {
        case free(String)
        /// this file was there before: the same photo from another device or an earlier backup
        case same(String)
    }
    
    /// - Parameter taken: the names in the folder in lower case, as many services do not tell them apart, and the sizes
    func name(for wanted: String, size: Int64, folder: String, taken: [String: Int64]) -> Name {
        guard let other = taken[wanted.lowercased()] else { return .free(wanted) }
        if size > 0, other == size, !isOurs(folder: folder, name: wanted) {
            return .same(wanted)
        }
        return .free(PathNames.free(wanted) { taken[$0.lowercased()] != nil })
    }
}
