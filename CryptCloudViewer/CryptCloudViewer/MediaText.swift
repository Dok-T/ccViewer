//
//  MediaText.swift
//  CryptCloudViewer
//
//  Reads the text of make_media_text() (ffplayer/player_main.hpp).
//  tests/run-media-text.sh compiles this file on Linux: it may only import Foundation.
//

import Foundation

nonisolated struct MediaText {
    private var lines: [(kind: String, parts: [String])] = []
    private var tags: [String: String] = [:]
    
    init(_ text: String) {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count > 1 else { continue }
            if parts[0] == "tag", parts.count == 3 {
                // the tags of the whole file come last and win
                if !parts[2].isEmpty {
                    tags[parts[1].lowercased()] = parts[2]
                }
            } else {
                lines.append((parts[0], Array(parts.dropFirst())))
            }
        }
    }
    
    /// the first tag of these that is there
    func tag(_ names: String...) -> String? {
        names.lazy.compactMap { tags[$0] }.first
    }
    
    private func first(_ kind: String) -> String? {
        lines.first { $0.kind == kind }?.parts.first
    }
    
    var format: String? { first("format") }
    var duration: Double? { first("duration").flatMap(Double.init) }
    var bitrate: Int64? { first("bitrate").flatMap { Int64($0) } }
    
    struct Video: Equatable {
        var codec: String
        /// as shown: turned when the camera was held upright
        var width: Int
        var height: Int
        var framesPerSecond: Double?
        var dynamicRange: String?
    }
    
    var videos: [Video] {
        lines.filter { $0.kind == "video" && $0.parts.count == 8 }.map { line in
            let parts = line.parts
            let turned = parts[7] == "90" || parts[7] == "270"
            let range: String? = if parts[6] == "1" {
                "Dolby Vision"
            } else {
                ["smpte2084": "HDR10", "arib-std-b67": "HLG"][parts[5]]
            }
            let rate = Double(parts[4]) ?? 0
            let size = (Int(parts[2]) ?? 0, Int(parts[3]) ?? 0)
            return Video(codec: Self.codec(parts[0], profile: parts[1]), width: turned ? size.1 : size.0, height: turned ? size.0 : size.1,
                         framesPerSecond: rate > 0 ? rate : nil, dynamicRange: range)
        }
    }
    
    /// one line of text per sound track
    var audios: [String] {
        lines.filter { $0.kind == "audio" && $0.parts.count == 5 }.map { line in
            let parts = line.parts
            let rate = (Double(parts[2]) ?? 0) / 1000
            return [Self.codec(parts[0], profile: parts[1]), parts[3], rate > 0 ? "\(Self.short(rate)) kHz" : "", Self.language(parts[4])]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }
    
    var subtitles: [String] {
        lines.filter { $0.kind == "subtitle" && $0.parts.count == 2 }.map { line in
            [Self.language(line.parts[1]), line.parts[0]].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }
    
    private static func short(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
    
    private static func language(_ code: String) -> String {
        code.isEmpty ? "" : Locale.current.localizedString(forLanguageCode: code) ?? code
    }
    
    private static func codec(_ name: String, profile: String) -> String {
        let known = ["h264": "H.264", "hevc": "HEVC (H.265)", "av1": "AV1", "vp8": "VP8", "vp9": "VP9", "mpeg2video": "MPEG-2",
                     "mpeg4": "MPEG-4", "prores": "ProRes", "aac": "AAC", "mp3": "MP3", "ac3": "Dolby Digital", "eac3": "Dolby Digital Plus",
                     "opus": "Opus", "vorbis": "Vorbis", "flac": "FLAC", "alac": "Apple Lossless", "dts": "DTS"]
        let shown = known[name] ?? name
        return profile.isEmpty ? shown : "\(shown), \(profile)"
    }
    
    // MARK: - camera
    
    var camera: String? {
        let make = tag("com.apple.quicktime.make", "com.android.manufacturer", "make")
        guard let model = tag("com.apple.quicktime.model", "com.android.model", "model") else { return make }
        guard let make, model.range(of: make, options: .caseInsensitive) == nil else { return model }
        return "\(make) \(model)"
    }
    
    var date: Date? {
        // the first one has the time zone of the place
        guard let text = tag("com.apple.quicktime.creationdate", "creation_time") else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss"] {
            reader.dateFormat = format
            if let date = reader.date(from: text) {
                // cameras without a clock write the start of their calendar
                return date.timeIntervalSince1970 > 0 ? date : nil
            }
        }
        return nil
    }
    
    /// ISO 6709 as cameras write it: "+48.8577+002.2950+035.100/"
    var place: (latitude: Double, longitude: Double, altitude: Double?)? {
        guard let text = tag("com.apple.quicktime.location.iso6709", "location") else { return nil }
        var numbers: [String] = []
        for character in text {
            if character == "+" || character == "-" {
                numbers.append(String(character))
            } else if character.isASCII, character.isNumber || character == ".", !numbers.isEmpty {
                numbers[numbers.count - 1].append(character)
            } else {
                // "/" ends it, "CRS..." may come before
                break
            }
        }
        let values = numbers.map { Double($0) }
        // degrees only: with more digits before the point these are degrees and minutes
        guard values.count >= 2, let latitude = values[0], let longitude = values[1], abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return (latitude, longitude, values.count > 2 ? values[2] : nil)
    }
}
