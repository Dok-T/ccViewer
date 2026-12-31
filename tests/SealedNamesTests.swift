import CoreData
import Foundation

// The real one is in the framework: only the extension for the Files app has another key
enum FilesAccess {
    static let isExtension = false
}

// The names of encrypted folders in a real database: sealed in the file, plain for the app.
// Argument: the compiled model (remote.momd)

func fail(_ message: String) -> Never {
    print("FAIL \(message)")
    exit(1)
}

func expect(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
}

final class Key: @unchecked Sendable {
    var data: Data?
    var state = NameSealer.KeyState.missing

    func sealer(protecting locations: [String]) -> NameSealer {
        let sealer = NameSealer(loadKey: { [self] in (data == nil ? state : .found, data) }, saveKey: { [self] in data = $0; return true })
        locations.forEach(sealer.protect)
        return sealer
    }
}

func open(_ model: NSManagedObjectModel, at url: URL) -> NSPersistentContainer {
    let container = NSPersistentContainer(name: "test", managedObjectModel: model)
    let description = NSPersistentStoreDescription(url: url)
    description.setValue("ON" as NSString, forPragmaNamed: "secure_delete")
    container.persistentStoreDescriptions = [description]
    container.loadPersistentStores { _, error in
        if let error { fail("\(error)") }
    }
    return container
}

func close(_ container: NSPersistentContainer) throws {
    for store in container.persistentStoreCoordinator.persistentStores {
        try container.persistentStoreCoordinator.remove(store)
    }
}

/// what is in the files of the database, as text
func contents(_ url: URL) -> String {
    ["", "-wal"].map { (try? Data(contentsOf: URL(fileURLWithPath: url.path + $0))) ?? Data() }
        .map { String(decoding: $0, as: Unicode.ASCII.self) }.joined()
}

@discardableResult
func insert(_ name: String, storage: String, in context: NSManagedObjectContext) -> RemoteData {
    let item = RemoteData(context: context)
    item.id = UUID().uuidString
    item.name = name
    item.ext = name.components(separatedBy: ".").last
    item.parent = "folder"
    item.path = "\(storage):/folder/\(name)"
    item.storage = storage
    return item
}

func names(_ items: [RemoteData]) -> [String] {
    items.map { $0.name ?? "nil" }.sorted()
}

@main struct SealedNamesTests {
    static func testSealer() {
        let key = Key()
        let sealer = key.sealer(protecting: ["vault"])
        expect(sealer.seal("a") == nil, "sealed without a key")
        expect(sealer.makeKeyIfMissing(), "no new key")
        expect(!sealer.makeKeyIfMissing(), "a second new key")
        expect(sealer.protects("vault") && !sealer.protects("cloud"), "protected locations")
        for text in ["", "a", "写真 é 🙂.jpg", String(repeating: "long ", count: 500)] {
            guard let sealed = sealer.seal(text), NameSealer.isSealed(sealed) else { fail("not sealed: \(text)") }
            expect(sealer.open(sealed) == text, "opened: \(text)")
            expect(sealer.seal(text) == sealed, "another result: \(text)")
            expect(sealer.seal(text, salt: "1") != sealed, "salt without effect: \(text)")
            expect(sealer.open(String(sealed.dropLast(5)) + "AAAA=") != text, "changed text accepted: \(text)")
            expect(Key().sealer(protecting: []).open(sealed) == nil, "opened without the key")
        }
        expect(sealer.seal("b", salt: "a") != sealer.seal("ab"), "salt and text run together")
        expect(sealer.open("plain") == "plain", "plain text")
        // the next start of the app
        expect(!key.sealer(protecting: []).makeKeyIfMissing(), "the saved key was not used")
        expect(key.sealer(protecting: []).open(sealer.seal("x")!) == "x", "the saved key does not open")
        // a keychain that cannot be read is not an empty one
        let locked = Key()
        locked.state = .unavailable
        expect(!locked.sealer(protecting: []).makeKeyIfMissing() && locked.data == nil, "new key while the keychain is locked")
    }

    static func main() throws {
        testSealer()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        guard let model = NSManagedObjectModel(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])) else { fail("no model") }
        let file = work.appendingPathComponent("remote.sqlite")
        let key = Key()

        // an older version of the app: nothing is sealed
        NameSealer.shared = key.sealer(protecting: [])
        var container = open(model, at: file)
        var context = container.newBackgroundContext()
        try context.performAndWait {
            for i in 0..<2500 { insert("private\(i).jpg", storage: "vault", in: context) }
            insert("public.jpg", storage: "cloud", in: context)
            try context.save()
        }
        try close(container)
        expect(contents(file).contains("private7.jpg"), "the old database has no plain name")

        // the update
        NameSealer.shared = key.sealer(protecting: ["vault"])
        expect(NameSealer.shared.makeKeyIfMissing(), "no key made")
        container = open(model, at: file)
        context = container.newBackgroundContext()
        try context.performAndWait {
            try RemoteData.deleteSealed(in: context)
            try RemoteData.sealPlain(of: ["vault"], in: context)
            insert("private-new.jpg", storage: "vault", in: context)
            try context.save()
        }
        try close(container)
        expect(!contents(file).contains("private"), "a plain name is left in the file")
        expect(contents(file).contains("public.jpg"), "the names of other locations changed")

        // the next start
        NameSealer.shared = key.sealer(protecting: ["vault"])
        container = open(model, at: file)
        context = container.newBackgroundContext()
        try context.performAndWait {
            let all = try context.fetch(NSFetchRequest<RemoteData>(entityName: "RemoteData"))
            expect(all.count == 2502, "\(all.count) items")
            expect(all.allSatisfy { $0.name != nil && $0.ext == "jpg" && $0.path == "\($0.storage!):/folder/\($0.name!)" }, "a text did not open")
            func find(_ name: String, _ storage: String, _ prefix: Bool = false) throws -> [String] {
                names(try RemoteData.items(in: context, parent: "folder", storage: storage, name: name, orStartingWith: prefix))
            }
            expect(try find("private7.jpg", "vault") == ["private7.jpg"], "by name")
            expect(try find("private249", "vault", true).count == 11, "by start of the name")
            expect(try find("public.jpg", "cloud") == ["public.jpg"] && find("pub", "cloud", true) == ["public.jpg"], "in another location")
            let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            for path in ["vault:/folder/private7.jpg", "cloud:/folder/public.jpg"] {
                request.predicate = RemoteData.predicate(path: path)
                expect(try context.fetch(request).map { $0.path } == [path], "by path \(path)")
            }

            // renamed, and found before and after the save
            let item = try RemoteData.items(in: context, parent: "folder", storage: "vault", name: "private7.jpg")[0]
            item.name = "renamed.jpg"
            item.path = "vault:/folder/renamed.jpg"
            request.predicate = RemoteData.predicate(path: "vault:/folder/renamed.jpg")
            expect(try context.fetch(request).count == 1, "not found before the save")
            try context.save()
            expect(try context.fetch(request).count == 1, "not found after the save")
            expect(item.name == "renamed.jpg", "changed by the save")

            // listing the same names again changes nothing
            for item in try context.fetch(NSFetchRequest<RemoteData>(entityName: "RemoteData")) {
                item.name = item.name
                item.path = item.path
            }
            expect(!context.hasChanges, "the same names count as a change")
        }
        try close(container)
        expect(!contents(file).contains("renamed.jpg"), "the new name is in the file")

        // the key was removed with all sign-ins
        NameSealer.shared = Key().sealer(protecting: ["vault"])
        expect(NameSealer.shared.makeKeyIfMissing(), "no second key made")
        container = open(model, at: file)
        context = container.newBackgroundContext()
        try context.performAndWait {
            try RemoteData.deleteSealed(in: context)
            expect(names(try context.fetch(NSFetchRequest<RemoteData>(entityName: "RemoteData"))) == ["public.jpg"], "items without a key are left")
        }
        try close(container)
        print("SealedNamesTests: ok")
    }
}
