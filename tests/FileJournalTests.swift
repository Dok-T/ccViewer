import Foundation

@main
struct FileJournalTests {
    static var failed = false

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            print("line \(line): \(message)")
            failed = true
        }
    }

    static func file(_ id: String, _ name: String, _ size: Int64 = 1, date: Double = 5) -> RemoteFile {
        RemoteFile(remoteId: id, name: name, folder: false, size: size, date: Date(timeIntervalSince1970: date), hash: nil)
    }

    static func folder(_ id: String, _ name: String) -> RemoteFile {
        RemoteFile(remoteId: id, name: name, folder: true, size: 0, date: nil, hash: nil)
    }

    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FileJournalTests-\(UUID().uuidString)")
    static var paths: [ObjectIdentifier: String] = [:]
    static var kept: [FileJournal] = []

    static func open(copyOf other: FileJournal? = nil) throws -> FileJournal {
        let path = directory.appendingPathComponent(UUID().uuidString).path
        if let other {
            try FileManager.default.copyItem(atPath: paths[ObjectIdentifier(other)]!, toPath: path)
        }
        let journal = try FileJournal(path: path)
        paths[ObjectIdentifier(journal)] = path
        kept.append(journal)
        return journal
    }

    static func all(_ journal: FileJournal) -> [FileNode] {
        journal.items(of: nil, after: "", limit: .max)
    }

    static func changes(_ journal: FileJournal, since anchor: Data) -> FileJournal.Changes? {
        journal.changes(since: anchor, limit: 100_000)
    }

    static func isEmpty(_ changes: FileJournal.Changes?) -> Bool {
        changes.map { $0.updated.isEmpty && $0.removed.isEmpty && $0.isLast } ?? false
    }

    static func main() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try test()
        kept = []
        try FileManager.default.removeItem(at: directory)
        print(failed ? "FileJournalTests: failed" : "FileJournalTests: ok")
        exit(failed ? 1 : 0)
    }

    static func test() throws {
        let journal = try open()
        let start = journal.anchor
        check(try journal.setChildren(of: "", to: [folder("/d", "d"), file("/a", "a.txt")]), "all is new")
        let top = journal.children(of: "")
        check(Set(top.map(\.name)) == ["d", "a.txt"], "top")
        let d = top.first { $0.folder }!.id, a = top.first { !$0.folder }!.id
        try journal.setChildren(of: d, to: [file("/d/x", "x"), file("/d/y", "y")])
        let inside = journal.children(of: d)
        let x = inside.first { $0.name == "x" }!.id
        check(changes(journal, since: start)?.updated.count == 4, "all is new")
        check(changes(journal, since: start)?.updated.first?.parent == "", "a folder comes before its content")
        check(journal.node(x)?.date == Date(timeIntervalSince1970: 5) && journal.node(d)?.date == nil, "dates")
        check(journal.child(of: d, named: "X")?.id == x && journal.child(of: d, named: "X", except: x) == nil, "found by name")

        // the same listing again changes nothing
        var anchor = journal.anchor
        check(try !journal.setChildren(of: "", to: [file("/a", "a.txt"), folder("/d", "d")]), "again")
        check(isEmpty(changes(journal, since: anchor)), "nothing changed")

        // in parts
        var parts: [FileNode] = [], from = start, rounds = 0
        while let part = journal.changes(since: from, limit: 1), rounds < 9 {
            check(part.updated.count == 1, "one at a time")
            parts += part.updated
            from = part.anchor
            rounds += 1
            if part.isLast { break }
        }
        check(rounds == 4 && Set(parts.map(\.id)).count == 4 && isEmpty(changes(journal, since: from)), "all parts: \(rounds)")
        let first = journal.items(of: nil, after: "", limit: 3)
        check(first.count == 3 && journal.items(of: nil, after: first.last!.id, limit: 3).count == 1, "pages")
        check(journal.items(of: d, after: "", limit: 1).count == 1 && journal.items(of: d, after: "", limit: 9).count == 2, "pages of a folder")

        // changed on the server: a is larger, d is gone with all in it
        anchor = journal.anchor
        let lost = try open(copyOf: journal)
        try lost.setChildren(of: "", to: [file("/a", "a.txt", 7)])
        var changed = changes(lost, since: anchor)!
        check(changed.updated.map(\.size) == [7] && changed.updated[0].id == a, "a new content keeps the id")
        check(changed.updated[0].contentText != journal.node(a)!.contentText && changed.updated[0].metadataText == journal.node(a)!.metadataText, "versions")
        check(Set(changed.removed) == Set([d] + inside.map(\.id)), "a folder goes with its content")
        check(lost.recentFolders(9) == [""], "it is not listed any more")

        // renamed where the id is the path: the folder stays the same one, what is in it is read again
        let renamed = try open(copyOf: journal)
        let e = try renamed.replace(renamed.node(d)!, with: folder("/e", "e"), parent: "")
        check(e.id == d && renamed.children(of: d).isEmpty && renamed.recentFolders(9) == ["", d], "renamed folder")
        try renamed.setChildren(of: d, to: [file("/e/x", "x"), file("/e/y", "y")])
        changed = changes(renamed, since: anchor)!
        check(changed.updated.count == 3 && Set(changed.removed) == Set(inside.map(\.id)), "\(changed)")
        try renamed.setChildren(of: "", to: [folder("/e", "e"), file("/a", "a.txt")])
        check(renamed.node(d)?.name == "e" && all(renamed).count == 4, "the listing finds it again")

        // renamed where the id stays
        let stays = try open(copyOf: journal)
        _ = try stays.replace(stays.node(d)!, with: folder("/d", "e"), parent: "")
        check(stays.children(of: d).count == 2 && changes(stays, since: anchor)!.removed.isEmpty, "the content stays")

        // moved by someone else: found in its new folder, then missing in the old one
        let moved = try open(copyOf: journal)
        try moved.setChildren(of: "", to: [folder("/d", "d"), file("/a", "a.txt"), file("/d/x", "x")])
        try moved.setChildren(of: d, to: [file("/d/y", "y")])
        check(moved.node(x)?.parent == "" && changes(moved, since: anchor)!.removed.isEmpty, "moved")

        // a listing was faster than the answer to the rename
        var raced = try open(copyOf: journal)
        try raced.setChildren(of: "", to: [folder("/d", "d"), file("/b", "b.txt")])
        check(raced.node(a) == nil, "looks like another file")
        check(try raced.replace(journal.node(a)!, with: file("/b", "b.txt"), parent: "").id == a && raced.children(of: "").count == 2, "it is the same one again")
        check(changes(raced, since: anchor)!.updated.map(\.id) == [a], "and not removed")
        raced = try open(copyOf: journal)
        try raced.setChildren(of: d, to: [file("/d/x", "x"), file("/d/y", "y"), file("/d/a", "a.txt")])
        _ = try raced.replace(raced.node(a)!, with: file("/d/a", "a.txt"), parent: d)
        check(raced.children(of: d).count == 3 && raced.node(a)?.parent == d, "one item for one file")

        // sent from here: the service gives the file another date, that is no new content
        check(raced.node(a)?.version == 1, "the same content")
        let sent = try open(copyOf: journal)
        let old = sent.node(a)!
        var node = try sent.replace(old, with: file("/a", "a.txt", 9), parent: "", uploaded: true)
        check(node.contentText != old.contentText, "sent")
        let same = try sent.replace(node, with: file("/a", "a.txt", 9), parent: "", uploaded: true)
        check(same.contentText != node.contentText, "sent again with the same size")
        node = same
        anchor = sent.anchor
        try sent.setChildren(of: "", to: [folder("/d", "d"), file("/a", "a.txt", 9, date: 8)])
        check(sent.node(a)!.contentText == node.contentText && sent.node(a)!.metadataText != node.metadataText, "only the date")
        check(changes(sent, since: anchor)!.updated.map(\.id) == [a], "is told")
        try sent.setChildren(of: "", to: [folder("/d", "d"), file("/a", "a.txt", 9, date: 10)])
        check(sent.node(a)!.contentText != node.contentText, "then someone else changed it")
        let added = try sent.add(file("/n", "n", 3), parent: "", uploaded: true)
        try sent.setChildren(of: "", to: [folder("/d", "d"), file("/n", "n", 4)])
        check(sent.node(added.id)!.contentText != added.contentText, "another size is another content")

        // names that a folder cannot hold
        let names = try open()
        let twins = [file("2", "n.txt"), file("1", "n.txt"), file("3", "n (2).txt"), file("4", "a/b"), file("5", ".."), file("4", "a/b"), file("6", "z\0z'")]
        try names.setChildren(of: "", to: twins)
        let shown = names.children(of: "")
        check(shown.count == 6 && Set(shown.map(\.name)).count == 6 && Set(shown.map(\.name)).isSuperset(of: ["n (2).txt", "n.txt", "a_b", "file", "zz'"]), "\(shown.map(\.name))")
        check(shown.contains { $0.remoteName == "z\0z'" }, "the real name")
        anchor = names.anchor
        try names.setChildren(of: "", to: twins.reversed())
        check(isEmpty(changes(names, since: anchor)), "the order of the listing does not matter")
        check(try names.add(file("9", "n.txt"), parent: "").remoteName == "n.txt", "the real name is kept")

        // closed and opened
        let next = try open(copyOf: journal)
        check(next.anchor == journal.anchor && all(next) == all(journal), "saved")
        anchor = next.anchor
        try next.setChildren(of: "", to: [folder("/d", "d"), file("/a", "a.txt")])
        check(isEmpty(changes(next, since: anchor)), "it knows the items again")

        // anchors of another journal, of the future, nonsense
        check(try changes(open(), since: journal.anchor) == nil, "another journal")
        check(changes(journal, since: next.anchor) == nil && changes(journal, since: Data([1, 2])) == nil, "unknown anchor")

        // many deleted files: old anchors expire, new ones work
        let many = try open()
        let begin = Date()
        for round in 0..<3 {
            try many.setChildren(of: "", to: (0..<2500).map { file("\(round)-\($0)", "\(round)-\($0)") })
        }
        anchor = many.anchor
        check(changes(many, since: start) == nil, "expired")
        try many.setChildren(of: "", to: [])
        check(changes(many, since: anchor)?.removed.count == 2500, "\(changes(many, since: anchor)?.removed.count ?? -1)")
        let time = Date().timeIntervalSince(begin)
        check(time < 20, "10000 changes took \(time) s")
        // more than are kept, at once
        try many.setChildren(of: "", to: (0..<6000).map { file("\($0)", "\($0)") })
        anchor = many.anchor
        try many.setChildren(of: "", to: [])
        check(changes(many, since: anchor)?.removed.count == 6000, "the last change is known in any case")

        // not a database
        let broken = directory.appendingPathComponent("broken")
        try Data(repeating: 65, count: 5000).write(to: broken)
        check((try? FileJournal(path: broken.path)) == nil, "a broken file is noticed")
    }
}
