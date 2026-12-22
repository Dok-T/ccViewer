import Foundation

private func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok {
        print("FAIL line \(line): \(what)")
        exit(1)
    }
}

@main struct LocationNamesTests {
    static func main() {
        var n = LocationNames([:])
        check(n.stored("A") == "A" && n.current("A") == "A", "plain")
        n.rename(from: "A", to: "B")
        check(n.stored("B") == "A" && n.current("A") == "B", "renamed")
        check(n.stored("A") == "A\t2" && n.current("A\t2") == "A", "new location with the old name")
        check(n.storedID("B\n/x/y") == "A\n/x/y" && n.currentID("A\n/x/y") == "B\n/x/y", "id in an encrypted folder")
        check(n.storedID("C\nB\nid") == "C\nA\nid" && n.storedID("B") == "B", "nested id")
        n.rename(from: "A", to: "D")
        check(n.stored("D") == "A\t2" && n.current("A\t2") == "D" && n.stored("A") == "A\t3" && n.current("A\t3") == "A", "second rename")
        n.rename(from: "B", to: "C"); check(n.stored("C") == "A" && n.stored("B") == "B" && n.current("B") == "B", "chain")
        n.rename(from: "C", to: "A"); check(n.stored("A") == "A" && n.current("A") == "A" && n.first == ["D": "A\t2"], "back to the first name")
        n.forget("D"); check(n.first.isEmpty, "forget")
        // every name goes there and back after random renames
        var names = ["a", "b", "c", "d"], m = LocationNames([:])
        for _ in 0..<3000 {
            let i = Int.random(in: 0..<4), to = ["a","b","c","d","e","f"].randomElement()!
            if names.contains(to) { continue }
            if Int.random(in: 0..<5) == 0 { m.forget(names[i]) } else { let s = m.stored(names[i]); m.rename(from: names[i], to: to); check(m.stored(to) == s, "rename keeps the stored name") }
            names[i] = to
            check(Set(names.map(m.stored)).count == 4, "distinct"); for x in names { check(m.current(m.stored(x)) == x, "round trip \(x) \(m.first)") }
        }
        print("LocationNamesTests: ok")
    }
}
