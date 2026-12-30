import Foundation

@main
struct PathNamesTests {
    static var failed = false

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            print("line \(line): \(message)")
            failed = true
        }
    }

    static func main() {
        check(PathNames.split("Photos/2026/")! == ["Photos", "2026"], "path")
        check(PathNames.split("/ a / b//./c")! == ["a", "b", "c"], "spaces and empty parts")
        check(PathNames.split("")! == [], "the top")
        check(PathNames.split("a/../..") == nil, "out of the location")
        check(PathNames.numbered("a.tar.gz", 3) == "a.tar (3).gz" && PathNames.numbered("a", 2) == "a (2)", "number")
        check(PathNames.free("a.jpg", taken: { ["a (2).jpg", "a (3).jpg"].contains($0) }) == "a (4).jpg", "free name")

        var calendar = Calendar(identifier: .buddhist)
        calendar.timeZone = TimeZone(secondsFromGMT: 7200)!
        let date = Date(timeIntervalSince1970: 1_717_283_045) // 2024-06-02 01:04:05 there
        func folders(_ pattern: String, device: String = "My iPhone") -> [String]? {
            NamePattern(pattern).folders(date: date, device: device, name: "IMG_1", calendar: calendar)
        }
        func file(_ pattern: String, _ original: String = "IMG_1.HEIC", device: String = "My iPhone") -> String {
            NamePattern(pattern).file(date: date, device: device, original: original, calendar: calendar)
        }
        check(folders("Photos/{YYYY}/{MM}/{DD}")! == ["Photos", "2024", "06", "02"], "\(folders("Photos/{YYYY}/{MM}/{DD}") ?? [])")
        check(folders("{device}/x", device: "a/b")! == ["a_b", "x"], "a value makes no folder")
        check(folders("../x") == nil, "out of the location")
        check(folders("{device}", device: "..") == nil, "device out of the location")
        check(file("{YYYY}{MM}{DD}-{hh}{mm}{ss} {device} {name}") == "20240602-010405 My iPhone IMG_1.HEIC", file("{YYYY}{MM}{DD}-{hh}{mm}{ss} {device} {name}"))
        check(file("{name}") == "IMG_1.HEIC" && file("") == "IMG_1.HEIC" && file(".") == "IMG_1.HEIC" && file("..") == "IMG_1.HEIC", "original name")
        check(file("a/{name}") == "a_IMG_1.HEIC", "no folder in a file name")
        check(file("{x}{{name}") == "{x}{IMG_1.HEIC", file("{x}{{name}"))
        check(file("{device}", device: "{name}") == "{name}.HEIC", "a value is no pattern")
        check(file("{name}", "noext") == "noext", "no extension")
        print(failed ? "PathNamesTests: failed" : "PathNamesTests: ok")
        exit(failed ? 1 : 0)
    }
}
