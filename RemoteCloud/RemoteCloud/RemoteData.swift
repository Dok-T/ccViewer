//
//  RemoteData.swift
//  RemoteCloud
//

import CoreData
import Foundation

/// An item of a location in the local database (the entity of remote.xcdatamodeld).
/// name, ext and path of the items in encrypted folders are sealed in the database. This class opens them, and
/// its users see the plain text. Only the database itself sees the sealed one: sort and search by these three
/// with the functions below.
@objc(RemoteData)
public class RemoteData: NSManagedObject {
    @NSManaged public var baseId: String?
    @NSManaged public var baseStorage: String?
    @NSManaged public var cdate: Date?
    @NSManaged public var folder: Bool
    @NSManaged public var hashstr: String?
    @NSManaged public var id: String?
    @NSManaged public var mdate: Date?
    @NSManaged public var parent: String?
    @NSManaged public var parentDate: Date?
    @NSManaged public var size: Int64
    @NSManaged public var storage: String?
    @NSManaged public var subend: Int64
    @NSManaged public var subid: String?
    @NSManaged public var subinfo: String?
    @NSManaged public var substart: Int64

    @objc public var name: String? {
        get { text("name") }
        set { setText(newValue, "name") }
    }

    @objc public var ext: String? {
        get { text("ext") }
        set { setText(newValue, "ext") }
    }

    @objc public var path: String? {
        get { text("path") }
        set { setText(newValue, "path") }
    }

    private func text(_ key: String) -> String? {
        willAccessValue(forKey: key)
        defer { didAccessValue(forKey: key) }
        return (primitiveValue(forKey: key) as? String).flatMap { NameSealer.shared.open($0) }
    }

    private func setText(_ value: String?, _ key: String) {
        // an unchanged row is not written again
        if value != nil, text(key) == value { return }
        willChangeValue(forKey: key)
        setPrimitiveValue(value, forKey: key)
        didChangeValue(forKey: key)
    }

    public override func willSave() {
        super.willSave()
        if !isDeleted, let storage, NameSealer.shared.protects(storage) {
            sealNames()
        }
    }

    /// Called again by a save that this changes. The second time there is nothing left to do.
    /// Without a key (see KeyState.unavailable) the text stays as it is until the next start of the app.
    func sealNames() {
        for key in ["name", "ext", "path"] {
            guard let plain = primitiveValue(forKey: key) as? String, !NameSealer.isSealed(plain),
                  let sealed = NameSealer.shared.seal(plain, salt: key == "path" ? "" : "\(key) \(id ?? "")") else {
                continue
            }
            willChangeValue(forKey: key)
            setPrimitiveValue(sealed, forKey: key)
            didChangeValue(forKey: key)
        }
    }

    // MARK: - search

    /// The items with this path.
    static func predicate(path: String) -> NSPredicate {
        NSPredicate(format: "path IN %@", [path, NameSealer.shared.seal(path)].compactMap { $0 })
    }

    /// The items of a folder with this name, or with a name that starts with it.
    static func items(in context: NSManagedObjectContext, parent: String, storage: String, name: String, orStartingWith: Bool = false) throws -> [RemoteData] {
        let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
        if NameSealer.shared.protects(storage) {
            request.predicate = NSPredicate(format: "parent == %@ && storage == %@", parent, storage)
            return try context.fetch(request).filter { item in
                orStartingWith ? item.name?.hasPrefix(name) == true : item.name == name
            }
        }
        request.predicate = NSPredicate(format: "parent == %@ && storage == %@ && name \(orStartingWith ? "BEGINSWITH" : "==") %@", parent, storage, name)
        return try context.fetch(request)
    }

    // MARK: - older databases

    /// Removes what cannot be opened: the key was removed with all sign-ins, or this is another device.
    /// The items are listed again when their folder is opened.
    static func deleteSealed(in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
        request.predicate = NSPredicate(format: "name BEGINSWITH %@ OR path BEGINSWITH %@", NameSealer.mark, NameSealer.mark)
        for item in try context.fetch(request) {
            context.delete(item)
        }
        try context.save()
    }

    /// Seals the names that an older version of the app saved in the clear.
    static func sealPlain(of locations: [String], in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
        request.predicate = NSPredicate(format: "storage IN %@ && NOT (name BEGINSWITH %@)", locations, NameSealer.mark)
        request.fetchLimit = 1000
        while true {
            let items = try context.fetch(request)
            items.forEach { $0.sealNames() }
            // without a key nothing changes, and the same items would come back
            guard !items.isEmpty, context.hasChanges else { return }
            try context.save()
        }
    }
}
