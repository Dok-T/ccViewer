//
//  MediaInfoUIView.swift
//  CryptCloudViewer
//

import SwiftUI
import ImageIO
import CoreLocation

import RemoteCloud

/// What a picture, a video or a sound file tells about itself, and what the camera wrote in it
struct MediaInfo {
    struct Line: Identifiable {
        let id = UUID()
        let title: LocalizedStringResource
        let value: String
    }
    
    /// about the file itself
    private(set) var file: [Line] = []
    private(set) var camera: [Line] = []
    private(set) var place: CLLocationCoordinate2D?
    private(set) var altitude: String?
    
    private static func short(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
    
    /// - Parameter image: the whole picture file
    init(image data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return
        }
        let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = all[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        
        func number(_ value: Any?) -> Double? {
            guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else { return nil }
            return number
        }
        func text(_ value: Any?) -> String? {
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !text.isEmpty else {
                return nil
            }
            return text
        }
        
        if let width = number(all[kCGImagePropertyPixelWidth]), let height = number(all[kCGImagePropertyPixelHeight]) {
            file.append(Line(title: "Dimensions", value: "\(Int(width)) × \(Int(height))"))
        }
        file.append(Line(title: "File size", value: Int64(data.count).formatted(.byteCount(style: .file))))
        if let date = text(exif[kCGImagePropertyExifDateTimeOriginal]) ?? text(tiff[kCGImagePropertyTIFFDateTime]) {
            file.append(Line(title: "Date taken", value: Self.date(date)))
        }
        if let profile = text(all[kCGImagePropertyProfileName]) {
            file.append(Line(title: "Color profile", value: profile))
        }
        if let software = text(tiff[kCGImagePropertyTIFFSoftware]) {
            file.append(Line(title: "Software", value: software))
        }
        
        let model = text(tiff[kCGImagePropertyTIFFModel])
        if let make = text(tiff[kCGImagePropertyTIFFMake]) {
            // many cameras repeat the maker in the model
            let name = model.map { $0.localizedCaseInsensitiveContains(make) ? $0 : "\(make) \($0)" } ?? make
            camera.append(Line(title: "Camera", value: name))
        }
        else if let model {
            camera.append(Line(title: "Camera", value: model))
        }
        if let lens = text(exif[kCGImagePropertyExifLensModel]) {
            camera.append(Line(title: "Lens", value: lens))
        }
        if let time = number(exif[kCGImagePropertyExifExposureTime]), time > 0 {
            camera.append(Line(title: "Exposure time", value: time < 0.4 ? "1/\(Int((1 / time).rounded())) s" : "\(Self.short(time)) s"))
        }
        if let aperture = number(exif[kCGImagePropertyExifFNumber]), aperture > 0 {
            camera.append(Line(title: "Aperture", value: "f/\(Self.short(aperture))"))
        }
        if let iso = number((exif[kCGImagePropertyExifISOSpeedRatings] as? [Any])?.first) {
            camera.append(Line(title: "ISO", value: "\(Int(iso))"))
        }
        if let focal = number(exif[kCGImagePropertyExifFocalLength]), focal > 0 {
            var value = "\(Self.short(focal)) mm"
            if let same = number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]), same > 0 {
                value += " (\(Int(same)) mm / 35 mm)"
            }
            camera.append(Line(title: "Focal length", value: value))
        }
        if let bias = number(exif[kCGImagePropertyExifExposureBiasValue]) {
            camera.append(Line(title: "Exposure compensation", value: "\(bias.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))) EV"))
        }
        if let flash = number(exif[kCGImagePropertyExifFlash]) {
            // the lowest bit tells if the flash fired
            camera.append(Line(title: "Flash", value: Int(flash) & 1 == 1 ? String(localized: "On") : String(localized: "Off")))
        }
        
        if let latitude = number(gps[kCGImagePropertyGPSLatitude]), let longitude = number(gps[kCGImagePropertyGPSLongitude]) {
            // the numbers have no sign: the reference tells the hemisphere
            let south = text(gps[kCGImagePropertyGPSLatitudeRef]) == "S"
            let west = text(gps[kCGImagePropertyGPSLongitudeRef]) == "W"
            let coordinate = CLLocationCoordinate2D(latitude: south ? -abs(latitude) : latitude, longitude: west ? -abs(longitude) : longitude)
            if CLLocationCoordinate2DIsValid(coordinate) {
                place = coordinate
            }
        }
        if let height = number(gps[kCGImagePropertyGPSAltitude]) {
            let below = number(gps[kCGImagePropertyGPSAltitudeRef]) == 1
            altitude = "\(Self.short(below ? -height : height)) m"
        }
    }
    
    /// - Parameter media: what make_media_text() found in a video or a sound file
    init(media: MediaText, size: Int64) {
        for video in media.videos {
            file.append(Line(title: "Dimensions", value: "\(video.width) × \(video.height)"))
            file.append(Line(title: "Video codec", value: video.codec))
            if let rate = video.framesPerSecond {
                file.append(Line(title: "Frames per second", value: rate.formatted(.number.precision(.fractionLength(0...2)))))
            }
            if let range = video.dynamicRange {
                file.append(Line(title: "Dynamic range", value: range))
            }
        }
        for audio in media.audios {
            file.append(Line(title: "Audio", value: audio))
        }
        for subtitle in media.subtitles {
            file.append(Line(title: "Subtitles", value: subtitle))
        }
        if let duration = media.duration {
            file.append(Line(title: "Duration", value: Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond))))
        }
        if let bitrate = media.bitrate {
            file.append(Line(title: "Bit rate", value: "\(Self.short(Double(bitrate) / 1_000_000)) Mbit/s"))
        }
        if let format = media.format {
            file.append(Line(title: "File format", value: format))
        }
        file.append(Line(title: "File size", value: size.formatted(.byteCount(style: .file))))
        if let title = media.tag("title") {
            file.append(Line(title: "Title", value: title))
        }
        if let artist = media.tag("artist") {
            file.append(Line(title: "Artist", value: artist))
        }
        if let album = media.tag("album") {
            file.append(Line(title: "Album", value: album))
        }
        if let date = media.date {
            file.append(Line(title: "Date taken", value: date.formatted(date: .long, time: .standard)))
        }
        if let software = media.tag("com.apple.quicktime.software", "software", "encoder") {
            file.append(Line(title: "Software", value: software))
        }
        if let name = media.camera {
            camera.append(Line(title: "Camera", value: name))
        }
        if let lens = media.tag("com.apple.quicktime.camera.lens_model") {
            camera.append(Line(title: "Lens", value: lens))
        }
        if let focal = media.tag("com.apple.quicktime.camera.focal_length.35mm_equivalent") {
            camera.append(Line(title: "Focal length", value: "\(focal) mm / 35 mm"))
        }
        if let found = media.place {
            place = CLLocationCoordinate2D(latitude: found.latitude, longitude: found.longitude)
            altitude = found.altitude.map { "\(Self.short($0)) m" }
        }
    }
    
    /// Reads what is needed of a file. nil: it could not be read.
    static func load(_ item: RemoteDataDTO) async -> MediaInfo? {
        guard let remote = await item.getItem() else { return nil }
        let stream = await remote.open()
        guard ThumbnailKind.of(item) != .image else {
            let data = try? await stream.read()
            await stream.release()
            guard let data, !data.isEmpty else { return nil }
            return MediaInfo(image: data)
        }
        // only the parts ffmpeg asks for: no read ahead as in playing
        (stream as? SlotStream)?.readAhead = 0
        let reader = ThumbnailVideoReader(stream: stream, size: remote.size)
        let text: String? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: reader.mediaText())
                }
            }
        } onCancel: {
            reader.cancel()
        }
        await stream.release()
        return text.map { MediaInfo(media: MediaText($0), size: remote.size) }
    }
    
    static func isAvailable(for item: RemoteDataDTO) -> Bool {
        guard !item.folder, !item.hasSubitems, item.size > 0 else { return false }
        switch ThumbnailKind.of(item) {
        case .image: return item.size <= ThumbnailLoader.maxImageFileSize
        case .video, .audio: return true
        default: return false
        }
    }
    
    /// Exif writes "2025:10:19 14:03:07", in the time of the place
    private static func date(_ text: String) -> String {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = reader.date(from: text) else { return text }
        return date.formatted(date: .long, time: .standard)
    }
}

/// The details of a file of the list
struct ItemInfoUIView: View {
    let item: RemoteDataDTO
    @State private var info: MediaInfo?
    @State private var failed = false
    
    var body: some View {
        MediaInfoUIView(name: item.name ?? "", info: info, failed: failed)
            .task {
                info = await MediaInfo.load(item)
                failed = info == nil
            }
    }
}

struct MediaInfoUIView: View {
    let name: String
    /// nil as long as it is read
    let info: MediaInfo?
    var failed = false
    @Environment(\.dismiss) private var dismiss
    
    private func section(_ title: LocalizedStringKey, _ lines: [MediaInfo.Line]) -> some View {
        Section(title) {
            ForEach(lines) { line in
                LabeledContent {
                    Text(verbatim: line.value)
                        .textSelection(.enabled)
                } label: {
                    Text(line.title)
                }
            }
        }
    }
    
    @ViewBuilder
    private func sections(_ info: MediaInfo) -> some View {
        section("File", info.file)
        if !info.camera.isEmpty {
            section("Camera", info.camera)
        }
        if let place = info.place {
            let position = "\(place.latitude.formatted(.number.precision(.fractionLength(5)))), \(place.longitude.formatted(.number.precision(.fractionLength(5))))"
            Section("Location") {
                LabeledContent {
                    Text(verbatim: position)
                        .textSelection(.enabled)
                } label: {
                    Text("Coordinates")
                }
                if let altitude = info.altitude {
                    LabeledContent {
                        Text(verbatim: altitude)
                    } label: {
                        Text("Altitude")
                    }
                }
                // the place leaves the device only on a tap
                if let map = URL(string: "https://maps.apple.com/?ll=\(place.latitude),\(place.longitude)&q=\(place.latitude),\(place.longitude)") {
                    Link("Open in Maps", destination: map)
                }
            }
        }
    }
    
    var body: some View {
        NavigationStack {
            List {
                if let info {
                    sections(info)
                }
            }
            .overlay {
                if failed {
                    ContentUnavailableView("The file could not be read.", systemImage: "exclamationmark.triangle")
                }
                else if info == nil {
                    ProgressView()
                }
            }
            .navigationTitle(Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
