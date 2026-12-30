import Foundation

enum FilesAccess {
    static let isExtension = false
}

@main
struct FilePartTests {
    static func main() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FilePartTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let page = Int(getpagesize())
        for size in [0, 1, page - 1, page, page + 1, 3 * page, 100_003] {
            let content = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
            try content.write(to: url)
            for count in [1000, page, page + 7, 200_000] {
                for mapped in [false, true] {
                    let handle = try FileHandle(forReadingFrom: url)
                    var parts: [Data] = []
                    while let part = try handle.readPart(upToCount: count, mapped: mapped) {
                        parts.append(part)
                        check(part.count == min(count, size - (parts.count - 1) * count), "size of part \(parts.count)")
                        check(try handle.offset() == UInt64(parts.reduce(0) { $0 + $1.count }), "place after a part")
                    }
                    try handle.close()
                    // a part stays valid without the handle
                    check(parts.reduce(Data(), +) == content, "content of \(size) bytes in parts of \(count), mapped: \(mapped)")
                    check(parts.count == (size + count - 1) / count, "number of parts")
                }
            }
        }
        print("FilePartTests: ok")
    }
    
    static func check(_ ok: @autoclosure () throws -> Bool, _ what: String) {
        guard (try? ok()) == true else {
            print("FilePartTests: failed: \(what)")
            exit(1)
        }
    }
}
