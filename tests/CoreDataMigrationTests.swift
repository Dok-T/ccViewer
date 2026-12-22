import CoreData
import Foundation

// Opens a database made with each old version of a model, as the app does after an update:
// the rows must still be there, and the indexes of the new version must exist.
// Arguments: folders of compiled models (.momd)

func fail(_ message: String) -> Never {
    print("FAIL \(message)")
    exit(1)
}

func open(_ model: NSManagedObjectModel, at url: URL) throws -> NSPersistentContainer {
    let container = NSPersistentContainer(name: "test", managedObjectModel: model)
    // the options that NSPersistentContainer sets by itself, as in the app
    container.persistentStoreDescriptions = [NSPersistentStoreDescription(url: url)]
    var result: Error?
    container.loadPersistentStores { _, error in result = error }
    if let result { throw result }
    return container
}

func indexNames(_ url: URL) throws -> [String] {
    let sqlite = Process(), output = Pipe()
    sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    sqlite.arguments = [url.path, "SELECT name FROM sqlite_master WHERE type = 'index'"]
    sqlite.standardOutput = output
    try sqlite.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    sqlite.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map { $0.lowercased() }
}

@main struct CoreDataMigrationTests {
    static func main() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        
        for argument in CommandLine.arguments.dropFirst() {
            let folder = URL(fileURLWithPath: argument)
            guard let current = NSManagedObjectModel(contentsOf: folder) else { fail("cannot read \(argument)") }
            let versions = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "mom" }
            if versions.count < 2 { fail("\(argument) has no old version") }
            for version in versions {
                guard let old = NSManagedObjectModel(contentsOf: version) else { fail("cannot read \(version.path)") }
                let store = work.appendingPathComponent(UUID().uuidString + ".sqlite")
                do {
                    let container = try open(old, at: store)
                    for entity in old.entities {
                        let object = NSManagedObject(entity: entity, insertInto: container.viewContext)
                        for (name, attribute) in entity.attributesByName where attribute.attributeType == .stringAttributeType {
                            object.setValue("value of \(name)", forKey: name)
                        }
                    }
                    try container.viewContext.save()
                    for opened in container.persistentStoreCoordinator.persistentStores {
                        try container.persistentStoreCoordinator.remove(opened)
                    }
                }
                let container = try open(current, at: store)
                let names = try indexNames(store)
                for entity in current.entities {
                    let rows = try container.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: entity.name!))
                    if rows.count != 1 { fail("\(version.lastPathComponent): \(rows.count) rows in \(entity.name!)") }
                    for (name, attribute) in entity.attributesByName where attribute.attributeType == .stringAttributeType {
                        if let value = rows[0].value(forKey: name) as? String, value != "value of \(name)" { fail("\(version.lastPathComponent): \(name) changed") }
                    }
                    if entity.indexes.isEmpty { fail("\(entity.name!) has no index") }
                    for index in entity.indexes where !names.contains(where: { $0.contains(index.name.lowercased()) }) {
                        fail("\(version.lastPathComponent): no index \(index.name) in the database: \(names)")
                    }
                }
                print("\(folder.lastPathComponent): \(version.lastPathComponent) ok")
            }
        }
        print("CoreDataMigrationTests: ok")
    }
}
