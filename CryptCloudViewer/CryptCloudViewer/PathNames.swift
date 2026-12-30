//
//  PathNames.swift
//  CryptCloudViewer
//
//  Names of files and folders made by the app: for the Shortcuts actions and the photo backup.
//  tests/run-path-names.sh compiles this file on Linux: it may only import Foundation.
//

import Foundation

nonisolated enum PathNames {
    /// "Photos/2026/" gives Photos, 2026. nil: the path leads out of the location.
    static func split(_ path: String) -> [String]? {
        let names = path.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." }
        return names.contains("..") ? nil : names
    }
    
    /// "a.jpg", 2 gives "a (2).jpg"
    static func numbered(_ name: String, _ number: Int) -> String {
        let (base, ext) = parts(of: name)
        return "\(base) (\(number))\(ext)"
    }
    
    /// "a.jpg" gives "a (2).jpg", or the next number that is free
    static func free(_ name: String, taken: (String) -> Bool) -> String {
        var number = 2
        while taken(numbered(name, number)) {
            number += 1
        }
        return numbered(name, number)
    }
    
    /// "a.jpg" gives "a" and ".jpg"
    static func parts(of name: String) -> (base: String, ext: String) {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? (name, "") : ((name as NSString).deletingPathExtension, ".\(ext)")
    }
}

/// A folder or a file name with placeholders: "Photos/{YYYY}/{MM}"
nonisolated struct NamePattern {
    static let placeholders = ["{YYYY}", "{MM}", "{DD}", "{hh}", "{mm}", "{ss}", "{device}", "{name}"]
    
    let text: String
    
    init(_ text: String) {
        self.text = text
    }
    
    /// - Parameter name: of the original, without its extension
    func filled(date: Date, device: String, name: String, calendar: Calendar = .current) -> String {
        // the years of the services are those of this calendar, whatever the device shows
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let time = gregorian.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        let values = [String(format: "%04d", time.year ?? 0), two(time.month), two(time.day), two(time.hour), two(time.minute), two(time.second),
                      Self.part(device), Self.part(name)]
        var result = ""
        var rest = text[...]
        // in one pass: a value that looks like a placeholder stays as it is
        while let start = rest.firstIndex(of: "{") {
            result += rest[..<start]
            rest = rest[start...]
            if let index = Self.placeholders.firstIndex(where: { rest.hasPrefix($0) }) {
                result += values[index]
                rest = rest.dropFirst(Self.placeholders[index].count)
            } else {
                result.append(rest.removeFirst())
            }
        }
        return result + rest
    }
    
    /// a value never makes a folder of its own
    private static func part(_ text: String) -> String {
        text.replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// The names of the folders, or nil when the pattern is no path
    func folders(date: Date, device: String, name: String, calendar: Calendar = .current) -> [String]? {
        PathNames.split(filled(date: date, device: device, name: name, calendar: calendar))
    }
    
    /// The name of a file: that of the original when the pattern gives none. The extension is added.
    func file(date: Date, device: String, original: String, calendar: Calendar = .current) -> String {
        let (base, ext) = PathNames.parts(of: original)
        let name = Self.part(filled(date: date, device: device, name: base, calendar: calendar))
        // a name with a dot at the start is hidden on many systems
        return (name.isEmpty || name.hasPrefix(".") ? Self.part(base) : name) + ext
    }
}
