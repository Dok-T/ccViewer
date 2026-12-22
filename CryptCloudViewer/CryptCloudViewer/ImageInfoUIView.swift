//
//  ImageInfoUIView.swift
//  CryptCloudViewer
//

import SwiftUI
import ImageIO
import CoreLocation

/// What the camera wrote in a picture (Exif, TIFF and GPS data)
struct ImageInfo {
    struct Line: Identifiable {
        let title: LocalizedStringResource
        let value: String
        var id: String { title.key }
    }
    
    private(set) var picture: [Line] = []
    private(set) var camera: [Line] = []
    private(set) var place: CLLocationCoordinate2D?
    private(set) var altitude: String?
    
    init(data: Data) {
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
        func short(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(0...1)))
        }
        
        if let width = number(all[kCGImagePropertyPixelWidth]), let height = number(all[kCGImagePropertyPixelHeight]) {
            picture.append(Line(title: "Dimensions", value: "\(Int(width)) × \(Int(height))"))
        }
        picture.append(Line(title: "File size", value: Int64(data.count).formatted(.byteCount(style: .file))))
        if let date = text(exif[kCGImagePropertyExifDateTimeOriginal]) ?? text(tiff[kCGImagePropertyTIFFDateTime]) {
            picture.append(Line(title: "Date taken", value: ImageInfo.date(date)))
        }
        if let profile = text(all[kCGImagePropertyProfileName]) {
            picture.append(Line(title: "Color profile", value: profile))
        }
        if let software = text(tiff[kCGImagePropertyTIFFSoftware]) {
            picture.append(Line(title: "Software", value: software))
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
            camera.append(Line(title: "Exposure time", value: time < 0.4 ? "1/\(Int((1 / time).rounded())) s" : "\(short(time)) s"))
        }
        if let aperture = number(exif[kCGImagePropertyExifFNumber]), aperture > 0 {
            camera.append(Line(title: "Aperture", value: "f/\(short(aperture))"))
        }
        if let iso = number((exif[kCGImagePropertyExifISOSpeedRatings] as? [Any])?.first) {
            camera.append(Line(title: "ISO", value: "\(Int(iso))"))
        }
        if let focal = number(exif[kCGImagePropertyExifFocalLength]), focal > 0 {
            var value = "\(short(focal)) mm"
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
            altitude = "\(short(below ? -height : height)) m"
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

struct ImageInfoUIView: View {
    let name: String
    let info: ImageInfo
    @Environment(\.dismiss) private var dismiss
    
    private func section(_ title: LocalizedStringKey, _ lines: [ImageInfo.Line]) -> some View {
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
    
    var body: some View {
        NavigationStack {
            List {
                section("Image", info.picture)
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
