import Foundation

@main
struct MediaTextTests {
    static var failed = false

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            print("line \(line): \(message)")
            failed = true
        }
    }

    static func main() {
        // what make_media_text() gives for a film of a phone, held upright
        let film = MediaText([
            "format\tQuickTime / MOV", "duration\t12.500", "bitrate\t24000000",
            "video\thevc\tMain 10\t1920\t1080\t59.940\tarib-std-b67\t0\t90",
            "tag\tencoder\tHEVC", "tag\tcom.apple.quicktime.camera.lens_model\tback camera 5.96mm f/1.5",
            "audio\taac\tLC\t48000\tstereo\tfra", "audio\tmp3\t\t44100\tmono\t", "subtitle\tsrt\t",
            "tag\tcom.apple.quicktime.make\tApple", "tag\tcom.apple.quicktime.model\tiPhone 15",
            "tag\tcom.apple.quicktime.location.ISO6709\t+48.8577-002.2950+035.1/",
            "tag\tcom.apple.quicktime.creationdate\t2024-06-01T12:34:56+0200", "tag\tcreation_time\t2020-01-01T00:00:00.000000Z",
            "tag\ttitle\t", "tag\tencoder\t17.5", "",
        ].joined(separator: "\n"))
        check(film.format == "QuickTime / MOV" && film.duration == 12.5 && film.bitrate == 24_000_000, "file")
        check(film.videos == [.init(codec: "HEVC (H.265), Main 10", width: 1080, height: 1920, framesPerSecond: 59.94, dynamicRange: "HLG")], "\(film.videos)")
        check(film.audios.count == 2 && film.audios[0].hasPrefix("AAC, LC, stereo, 48 kHz, "), "\(film.audios)")
        check(film.audios.last == "MP3, mono, 44.1 kHz", "\(film.audios)")
        check(film.subtitles == ["srt"], "\(film.subtitles)")
        check(film.camera == "Apple iPhone 15", "\(film.camera ?? "-")")
        check(film.tag("encoder") == "17.5" && film.tag("title") == nil, "tags")
        check(film.date == Date(timeIntervalSince1970: 1_717_238_096), "\(String(describing: film.date))")
        check(film.place?.latitude == 48.8577 && film.place?.longitude == -2.295 && film.place?.altitude == 35.1, "\(String(describing: film.place))")

        func one(_ tags: String...) -> MediaText { MediaText(tags.map { "tag\t" + $0 }.joined(separator: "\n")) }
        check(one("creation_time\t2024-06-01T10:34:56.000000Z").date == Date(timeIntervalSince1970: 1_717_238_096), "date of an mp4")
        check(one("creation_time\t1904-01-01T00:00:00.000000Z").date == nil, "no clock")
        check(one("model\tCanon EOS R5", "make\tCanon").camera == "Canon EOS R5", "maker in the model")
        check(one("com.android.manufacturer\tGoogle").camera == "Google", "maker only")
        check(one("location\t+35.6586+139.7454/").place?.altitude == nil, "no height")
        check(one("location\t+35.6586+139.7454/").place?.longitude == 139.7454, "place")
        for text in ["", "Paris", "+91.0+000.0/", "+48.1/", "+4830.1+00200.1/", "+.+./"] {
            check(one("location\t\(text)").place == nil, "\(text) is no place")
        }
        check(MediaText("").format == nil && MediaText("video\tx\n\t\t\n").videos.isEmpty, "broken text")
        print(failed ? "MediaTextTests: failed" : "MediaTextTests: ok")
        exit(failed ? 1 : 0)
    }
}
