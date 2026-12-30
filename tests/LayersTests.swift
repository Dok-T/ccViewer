import Foundation

@main
struct LayersTests {
    static var failed = false

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            print("line \(line): \(message)")
            failed = true
        }
    }

    static func file(_ name: String, _ size: Int64 = 1, id: String? = nil, folder: Bool = false) -> LayerItem {
        LayerItem(id: id ?? "id of \(name)", name: name, folder: folder, size: size, date: nil)
    }

    static func ids() {
        check(BaseID.split("Drive\nabc") == ("Drive", "abc"), "id")
        check(BaseID.split("Chunks\nDrive\nabc") == ("Chunks", "Drive\nabc"), "id over two storages")
        check(BaseID.split("Drive\n") == ("Drive", ""), "root of the base")
        check(BaseID.split("abc") == ("", ""), "no base")
        check(BaseID.renaming("A\nB\nB", from: "B", to: "C") == "A\nC\nB", "the last part is no storage")
        check(BaseID.splitChain(BaseID.joinChain(["", "a", "b"])) == ["a", "b"], "chain")
        check(BaseID.joinChain(["", "a", "b"]) == "\na\nb", "chain as older versions saved it")
        check(BaseID.splitChain(BaseID.joinChain(["", "D\na", "D\nb"])) == ["D\na", "D\nb"], "chain over two storages")
    }

    // names from rclone's chunker_internal_test.go
    static func names() {
        let format = ChunkFormat()!
        check(format.name(of: "fish", index: 0) == "fish.rclone_chunk.001", "first part")
        check(format.name(of: "fish", index: 1233) == "fish.rclone_chunk.1234", "more digits")
        check(format.name(of: "fish", index: 0, upload: "abcd") == "fish.rclone_chunk.001_abcd", "upload")
        check(format.parse("fish.rclone_chunk.001") == .init(file: "fish", index: 0), "part")
        check(format.parse("fish.rclone_chunk.1234") == .init(file: "fish", index: 1233), "part 1234")
        check(format.parse("fish.rclone_chunk.001_0a9z") == .init(file: "fish", index: nil), "part of an upload")
        check(format.parse("fish.rclone_chunk.001..tmp_0000000300") == .init(file: "fish", index: nil), "part of an upload, old style")
        check(format.parse("fish.rclone_chunk._info") == .init(file: "fish", index: nil), "control file")
        for name in ["fish", "fish.rclone_chunk.01", "fish.rclone_chunk.000", ".rclone_chunk.001", "fish.rclone_chunk.001_abc",
                     "fish.rclone_chunk.001a", "fish.rclone_chunk.001\n"] {
            check(format.parse(name) == nil, "\(name) is no part")
        }
        let other = ChunkFormat(pattern: "*-(#)%s", startFrom: 0)!
        check(other.name(of: "a*b", index: 12) == "a*b-(12)%s", "other pattern")
        check(other.parse("a*b-(0)%s") == .init(file: "a*b", index: 0), "part of another pattern")
        for pattern in ["", "#", "*", "#*", "**#", "*#x#", "x*#", "*/#"] {
            check(ChunkFormat(pattern: pattern) == nil, "\(pattern) is refused")
        }
        check(ChunkFormat(startFrom: -1) == nil, "start below 0")
        check(format.parse(format.name(of: "x", index: 3, upload: ChunkFormat.newUploadMark()))?.index == nil, "own upload mark")
    }

    static func metadata() {
        let sample = ChunkMetadata(size: 5_000_000_000, parts: 3, md5: "d41d8cd98f00b204e9800998ecf8427e")
        let text = String(decoding: sample.encoded(), as: UTF8.self)
        check(text == #"{"ver":1,"size":5000000000,"nchunks":3,"md5":"d41d8cd98f00b204e9800998ecf8427e"}"#, "metadata: \(text)")
        check(ChunkMetadata(sample.encoded()) == sample, "metadata read back")
        for other in ["", "{}", "hello", #"{"ver":1,"size":3}"#, #"{"ver":0,"size":3,"nchunks":1}"#, #"{"ver":1,"size":-3,"nchunks":1}"#, #"{"ver":1,"size":3,"nchunks":0}"#] {
            check(ChunkMetadata(Data(other.utf8)) == nil, "\(other) is no metadata")
        }
    }

    static func joining() {
        let format = ChunkFormat()!
        let folder = [
            file("dir", folder: true), file("plain.txt", 5),
            file("film", 60), file("film.rclone_chunk.002", 20), file("film.rclone_chunk.001", 100), file("film.rclone_chunk.003_abcd", 9),
            file("gap", 60), file("gap.rclone_chunk.001", 1), file("gap.rclone_chunk.003", 1),
            file("orphan.rclone_chunk.001", 7),
            file("big", 5000), file("big.rclone_chunk.001", 7),
        ]
        let joined = ChunkedFile.join(folder, format: format, metadata: true)
        let film = joined.first { $0.item.name == "film" }!
        check(film.item.size == 120 && film.item.id == "id of film", "size and id of a split file")
        check(film.files.map(\.name) == ["film", "film.rclone_chunk.001", "film.rclone_chunk.002"], "files of a split file")
        check(Set(joined.map(\.item.name)) == ["dir", "plain.txt", "film", "gap", "gap.rclone_chunk.001", "gap.rclone_chunk.003",
                                                "orphan.rclone_chunk.001", "big", "big.rclone_chunk.001"], "\(joined.map(\.item.name))")
        check(joined.first { $0.item.name == "gap" }!.parts.isEmpty, "a file with a gap is not put together")
        check(joined.first { $0.item.name == "plain.txt" }!.files.map(\.name) == ["plain.txt"], "a plain file")

        let bare = ChunkedFile.join([file("a.rclone_chunk.001", 3), file("a.rclone_chunk.002", 4), file("b.rclone_chunk.002")], format: format, metadata: false)
        check(bare.first { $0.item.name == "a" }?.item.size == 7, "without metadata")
        check(bare.first { $0.item.name == "a" }?.item.id == "id of a.rclone_chunk.001", "id without metadata")
        check(bare.contains { $0.item.name == "b.rclone_chunk.002" }, "without its first part")

        func pieces(_ start: Int64, _ length: Int64?) -> [String] {
            film.pieces(start: start, length: length).map { "\($0.part.size):\($0.start)+\($0.length)" }
        }
        check(pieces(0, nil) == ["100:0+100", "20:0+20"], "whole file")
        check(pieces(90, 15) == ["100:90+10", "20:0+5"], "over the edge")
        check(pieces(100, 1) == ["20:0+1"], "start of the second part")
        check(pieces(110, 50) == ["20:10+10"], "past the end")
        check(pieces(120, 5) == [], "behind the end")
    }

    static func union() {
        let merged = UnionItem.merge([
            (0, [file("a", 1, id: "0a"), file("d", id: "0d", folder: true), file("twice", id: "0t1"), file("twice", id: "0t2")]),
            (2, [file("a", 2, id: "2a"), file("d", id: "2d", folder: true), file("b", id: "2b"), file("twice", id: "2t"), file("mix", id: "2m", folder: true)]),
            (3, [file("mix", id: "3m")]),
        ])
        let ids = merged.map { $0.copies.map { "\($0.member):\($0.item.id)" }.joined(separator: " ") }
        check(ids == ["0:0a 2:2a", "0:0d 2:2d", "0:0t1 2:2t", "0:0t2", "2:2b", "2:2m", "3:3m"], "\(ids)")
        check(merged[0].first.size == 1, "the first folder wins")
    }

    static func main() {
        ids()
        names()
        metadata()
        joining()
        union()
        print(failed ? "LayersTests: failed" : "LayersTests: ok")
        exit(failed ? 1 : 0)
    }
}
