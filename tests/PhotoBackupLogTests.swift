import Foundation

@main
struct PhotoBackupLogTests {
    static var failed = false

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            print("line \(line): \(message)")
            failed = true
        }
    }

    static func main() throws {
        typealias Line = PhotoBackupLog.Line
        let picture = PhotoBackupLog.Stored(folder: "f1", name: "IMG_1.HEIC", size: 100, uploaded: true, digest: "aa")
        let film = PhotoBackupLog.Stored(folder: "f1", name: "IMG_1.MOV", size: 200, uploaded: true, digest: "bb")
        let changed = Date(timeIntervalSince1970: 1_717_238_096.123_456).timeIntervalSinceReferenceDate
        let lines = [
            Line(photo: "A/L0/001", kind: "1", stored: picture),
            Line(photo: "A/L0/001", kind: "9", stored: film),
            Line(photo: "A/L0/001", finished: changed),
            Line(photo: "B", kind: "2", tooBig: 5000),
            Line(photo: "B", finished: 7),
            Line(photo: "C", kind: "1", stored: .init(folder: "f1", name: "x\n\t.jpg", size: 5, uploaded: false, digest: "")),
            Line(photo: "C", finished: 8),
        ]
        var file = Data()
        for line in lines { file += try line.data }
        check(file.filter { $0 == 10 }.count == lines.count, "one line for each")

        var log = PhotoBackupLog(file)
        check(log.photos["A/L0/001"]?.files == ["1": picture, "9": film], "files")
        check(!log.needsWork("A/L0/001", changed: changed, maxSize: 0), "finished")
        check(log.needsWork("A/L0/001", changed: changed + 1, maxSize: 0), "changed later")
        check(log.needsWork("new", changed: 1, maxSize: 0), "a new photo")
        check(!log.needsWork("B", changed: 7, maxSize: 4000), "too big")
        check(log.needsWork("B", changed: 7, maxSize: 9000) && log.needsWork("B", changed: 7, maxSize: 0), "the limit was raised")

        let there: [String: Int64] = ["IMG_1.HEIC": 100, "IMG_1.MOV": 200, "x\n\t.jpg": 5]
        check(log.isSafeToDelete("A/L0/001", changed: changed) { $0 == "f1" ? there : [:] }, "all there")
        check(!log.isSafeToDelete("A/L0/001", changed: changed) { _ in ["IMG_1.HEIC": 100] }, "the film is missing")
        check(!log.isSafeToDelete("A/L0/001", changed: changed) { _ in ["IMG_1.HEIC": 100, "IMG_1.MOV": 199] }, "another size")
        check(!log.isSafeToDelete("A/L0/001", changed: changed + 1) { _ in there }, "edited after the backup")
        check(!log.isSafeToDelete("B", changed: 7) { _ in there }, "not stored")
        check(!log.isSafeToDelete("C", changed: 8) { _ in there }, "not uploaded by us")
        check(!log.isSafeToDelete("D", changed: 8) { _ in there }, "unknown")

        // two photos with the name of the camera's counter
        let taken: [String: Int64] = ["img_1.heic": 100, "img_2.heic": 70, "img_2 (2).heic": 1]
        check(log.name(for: "IMG_9.HEIC", size: 1, folder: "f1", taken: taken) == .free("IMG_9.HEIC"), "free")
        check(log.name(for: "IMG_1.HEIC", size: 100, folder: "f1", taken: taken) == .free("IMG_1 (2).HEIC"), "that is another photo of ours")
        check(log.name(for: "IMG_2.HEIC", size: 70, folder: "f1", taken: taken) == .same("IMG_2.HEIC"), "was there before")
        check(log.name(for: "IMG_2.HEIC", size: 71, folder: "f1", taken: taken) == .free("IMG_2 (3).HEIC"), "another size")
        check(log.name(for: "IMG_1.HEIC", size: 0, folder: "f2", taken: ["img_1.heic": 0]) == .free("IMG_1 (2).HEIC"), "unknown size")

        // stopped while writing: that line is lost, the next ones are not
        let cut = file.dropLast(9) + Data("\n".utf8) + (try Line(photo: "E", finished: 1).data)
        log = PhotoBackupLog(cut)
        check(log.photos["C"]?.finished == nil && log.photos["C"]?.files.count == 1 && log.photos["E"]?.finished == 1, "cut line")
        check(PhotoBackupLog(Data("nonsense\n\n{}\n".utf8)).photos.isEmpty, "broken file")
        print(failed ? "PhotoBackupLogTests: failed" : "PhotoBackupLogTests: ok")
        exit(failed ? 1 : 0)
    }
}
