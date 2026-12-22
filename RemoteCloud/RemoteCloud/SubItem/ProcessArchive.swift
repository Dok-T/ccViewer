//
//  ProcessArchive.swift
//  RemoteCloud
//
//  Created by rei9 on 2025/11/15.
//  Copyright © 2025 lithium03. All rights reserved.
//

import Foundation
internal import UniformTypeIdentifiers
import CoreData

class ArchiveBridge: @unchecked Sendable {
    let item: RemoteItem
    var stream: RemoteStream?
    var offset: Int64 = 0
    var buffer: Data?
    var sendBuffer: UnsafeMutableRawBufferPointer?

    nonisolated var selfref: UnsafeMutableRawPointer! {
        Unmanaged<ArchiveBridge>.passUnretained(self).toOpaque()
    }
    
    init(item: RemoteItem) {
        self.item = item
    }
    
    deinit {
        self.stream?.isLive = false
        if self.sendBuffer != nil {
            self.sendBuffer?.deallocate()
            self.sendBuffer = nil
        }
    }
    
    func setStream(_ stream: RemoteStream) async {
        self.stream = stream
        self.offset = 0
    }
    
    func setBuffer(_ buffer: Data?) {
        self.buffer = buffer
    }
    
    let archive_open_callback: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Int32 = {
        (archive, ref) in
        if let ref_unwrapped = ref {
            let myself = Unmanaged<ArchiveBridge>.fromOpaque(ref_unwrapped).takeUnretainedValue()
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                defer {
                    semaphore.signal()
                }
                await myself.setStream(myself.item.open())
            }
            if semaphore.wait(timeout: .now()+10) == .timedOut {
                return ARCHIVE_FATAL
            }
            return ARCHIVE_OK
        }
        return ARCHIVE_FATAL
    }
    
    let archive_read_callback: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeRawPointer?>?) -> la_ssize_t = {
        (archive, ref, buffer) in
        if let ref_unwrapped = ref {
            let myself = Unmanaged<ArchiveBridge>.fromOpaque(ref_unwrapped).takeUnretainedValue()
            if let stream = myself.stream {
                let semaphore = DispatchSemaphore(value: 0)
                Task.detached(priority: .userInitiated) {
                    defer {
                        semaphore.signal()
                    }
                    await myself.setBuffer(try? stream.read(position: myself.offset, length: 1*1024*1024))
                }
                if semaphore.wait(timeout: .now() + 30) == .timedOut {
                    return -1
                }
                if let buf = myself.buffer {
                    if myself.sendBuffer != nil {
                        myself.sendBuffer?.deallocate()
                        myself.sendBuffer = nil
                    }
                    if buf.isEmpty {
                        buffer?.pointee = nil
                        return 0
                    }
                    myself.offset += Int64(buf.count)
                    let rawBuf = UnsafeMutableRawBufferPointer.allocate(byteCount: buf.count, alignment: 32)
                    buf.copyBytes(to: rawBuf)
                    myself.sendBuffer = rawBuf
                    buffer?.pointee = UnsafeRawPointer(rawBuf.baseAddress)
                    return la_ssize_t(buf.count)
                }
            }
        }
        return -1
    }
    
    let archive_skip_callback: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, la_int64_t) -> la_int64_t = {
        (archive, ref, request) in
        if let ref_unwrapped = ref {
            let myself = Unmanaged<ArchiveBridge>.fromOpaque(ref_unwrapped).takeUnretainedValue()
            let newoffset = min(myself.item.size, myself.offset + request)
            let skipcount = newoffset - myself.offset
            myself.offset = newoffset
            return skipcount
        }
        return 0
    }

    let archive_seek_callback: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, la_int64_t, Int32) -> la_int64_t = {
        (archive, ref, offset, whence) in
        if let ref_unwrapped = ref {
            let myself = Unmanaged<ArchiveBridge>.fromOpaque(ref_unwrapped).takeUnretainedValue()
            switch (whence) {
            case SEEK_CUR:
                let newoffset = min(myself.item.size, max(0, myself.offset + offset))
                myself.offset = newoffset
                return newoffset
            case SEEK_SET:
                let newoffset = min(myself.item.size, max(0, offset))
                myself.offset = newoffset
                return newoffset
            case SEEK_END:
                let newoffset = min(myself.item.size, max(0, myself.item.size + offset))
                myself.offset = newoffset
                return newoffset
            default:
                return la_int64_t(ARCHIVE_FATAL)
            }
        }
        return la_int64_t(ARCHIVE_FATAL)
    }

    let archive_close_callback: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Int32 = {
        (archive, ref) in
        if let ref_unwrapped = ref {
            let myself = Unmanaged<ArchiveBridge>.fromOpaque(ref_unwrapped).takeUnretainedValue()
            myself.stream?.isLive = false
            myself.stream = nil
            myself.buffer = nil
            if myself.sendBuffer != nil {
                myself.sendBuffer?.deallocate()
                myself.sendBuffer = nil
            }
            return ARCHIVE_OK
        }
        return ARCHIVE_FATAL
    }
}

final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _isCancelled = false
    
    var isCancelled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isCancelled
        }
        set {
            lock.lock()
            _isCancelled = newValue
            lock.unlock()
        }
    }
}

private func archiveEntryName(_ entry: OpaquePointer?) -> String? {
    // nil when the name cannot be written in the character set of the C locale
    guard let name = archive_entry_pathname(entry) ?? archive_entry_pathname_utf8(entry) else {
        return nil
    }
    for encoding in [String.Encoding.utf8, .shiftJIS, .japaneseEUC] {
        if let text = String(cString: name, encoding: encoding) {
            return text
        }
    }
    return ""
}

func processArchive(item: RemoteItem) async -> [String: (size: Int64, mdate: Date, cdata: Date)] {
    let bridge = ArchiveBridge(item: item)
    let flag = CancellationFlag()
    return await withTaskCancellationHandler {
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                withExtendedLifetime(bridge) {
                    var filelist: [String: (size: Int64, mdate: Date, cdata: Date)] = [:]
                    guard let a = archive_read_new() else {
                        continuation.resume(returning: filelist)
                        return
                    }
                    defer {
                        if let s = archive_error_string(a) {
                            print(String(cString: s))
                        }
                        archive_read_free(a)
                    }
                    archive_read_support_format_all(a)
                    archive_read_support_filter_all(a)
                    archive_read_set_callback_data(a, bridge.selfref)
                    archive_read_set_open_callback(a, bridge.archive_open_callback)
                    archive_read_set_read_callback(a, bridge.archive_read_callback)
                    archive_read_set_skip_callback(a, bridge.archive_skip_callback)
                    archive_read_set_seek_callback(a, bridge.archive_seek_callback)
                    archive_read_set_close_callback(a, bridge.archive_close_callback)
                    if archive_read_open1(a) == ARCHIVE_OK {
                        var entry: OpaquePointer?
                        while (ARCHIVE_WARN...ARCHIVE_OK ~= archive_read_next_header(a, &entry)) {
                            if flag.isCancelled {
                                continuation.resume(returning: filelist)
                                return
                            }
                            guard let pathname = archiveEntryName(entry) else {
                                continue
                            }
                            if archive_entry_filetype(entry) & S_IFDIR > 0 {
                                let mdate_t = Double(archive_entry_mtime(entry)) + Double(archive_entry_mtime_nsec(entry)) / 1_000_000_000.0
                                let cdate_t = Double(archive_entry_birthtime(entry)) + Double(archive_entry_birthtime_nsec(entry)) / 1_000_000_000.0
                                filelist[pathname] = (0, Date(timeIntervalSince1970: mdate_t), Date(timeIntervalSince1970: cdate_t))
                            }
                            else if archive_entry_filetype(entry) & S_IFREG > 0 {
                                let size = archive_entry_size(entry)
                                let mdate_t = Double(archive_entry_mtime(entry)) + Double(archive_entry_mtime_nsec(entry)) / 1_000_000_000.0
                                let cdate_t = Double(archive_entry_birthtime(entry)) + Double(archive_entry_birthtime_nsec(entry)) / 1_000_000_000.0
                                filelist[pathname] = (size, Date(timeIntervalSince1970: mdate_t), Date(timeIntervalSince1970: cdate_t))
                            }
                        }
                    }
                    for key in filelist.keys {
                        let comp = key.components(separatedBy: "/").filter({ !$0.isEmpty })
                        if comp.count > 1 {
                            for i in 1..<comp.count {
                                let parentDir = comp.dropLast(i).joined(separator: "/") + "/"
                                if filelist[parentDir] == nil {
                                    filelist[parentDir] = (0, Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 0))
                                }
                            }
                        }
                    }
                    continuation.resume(returning: filelist)
                }
            }
        }
    } onCancel: {
        flag.isCancelled = true
    }
}

/// Collects an extracted file. A small one stays in memory. A large one goes to a file which is mapped, so a
/// small archive that expands to gigabytes does not get the app killed for its memory.
private final class ExtractedData {
    private static let inMemory = 16 * 1024 * 1024
    /// stop before the device is full
    private static let keepFree: Int64 = 200 * 1024 * 1024
    
    enum Failure: Error {
        case diskFull
    }
    
    private var pending = Data()
    private var file: (url: URL, handle: FileHandle)?
    
    func append(_ part: UnsafeRawBufferPointer) throws {
        pending.append(contentsOf: part)
        if pending.count >= ExtractedData.inMemory {
            try flush()
        }
    }
    
    private func flush() throws {
        let folder = FileManager.default.temporaryDirectory
        let free = try FileManager.default.attributesOfFileSystem(forPath: folder.path)[.systemFreeSize] as? NSNumber
        guard let free, free.int64Value - Int64(pending.count) > ExtractedData.keepFree else {
            throw Failure.diskFull
        }
        if file == nil {
            let url = folder.appendingPathComponent("extract-\(UUID().uuidString)")
            try Data().write(to: url)
            file = (url, try FileHandle(forWritingTo: url))
        }
        try file?.handle.write(contentsOf: pending)
        pending.removeAll(keepingCapacity: true)
    }
    
    func finish() throws -> Data {
        guard file != nil else {
            return pending
        }
        try flush()
        guard let file else {
            return Data()
        }
        try file.handle.close()
        // deinit removes the name at once: the mapping keeps the content until the last user is gone
        return try Data(contentsOf: file.url, options: .alwaysMapped)
    }
    
    deinit {
        if let file {
            try? file.handle.close()
            try? FileManager.default.removeItem(at: file.url)
        }
    }
}

/// An open archive, read from the start to the end. In many formats (.tar.gz, .7z) a file can only be reached by
/// decompressing all that is before it, so the reader stays open for the next one (the pages of a picture book).
/// All functions block and must not run on two threads at once.
final class ArchiveReader: @unchecked Sendable {
    private let bridge: ArchiveBridge
    private let archive: OpaquePointer
    /// the files that were skipped or extracted: they are behind the read position
    private var passed: Set<String> = []
    
    init?(item: RemoteItem) {
        bridge = ArchiveBridge(item: item)
        guard let archive = archive_read_new() else {
            return nil
        }
        self.archive = archive
        archive_read_support_format_all(archive)
        archive_read_support_filter_all(archive)
        archive_read_set_callback_data(archive, bridge.selfref)
        archive_read_set_open_callback(archive, bridge.archive_open_callback)
        archive_read_set_read_callback(archive, bridge.archive_read_callback)
        archive_read_set_skip_callback(archive, bridge.archive_skip_callback)
        archive_read_set_seek_callback(archive, bridge.archive_seek_callback)
        archive_read_set_close_callback(archive, bridge.archive_close_callback)
        guard archive_read_open1(archive) == ARCHIVE_OK else {
            return nil
        }
    }
    
    deinit {
        // calls the close callback, so the bridge must still be there
        archive_read_free(archive)
    }
    
    func canStillReach(_ file: String) -> Bool {
        !passed.contains(file)
    }
    
    /// nil: not found, cancelled, or an error. The reader is of no use after that.
    func extract(_ file: String, isCancelled: () -> Bool) -> Data? {
        var entry: OpaquePointer?
        while ARCHIVE_WARN...ARCHIVE_OK ~= archive_read_next_header(archive, &entry) {
            if isCancelled() {
                return nil
            }
            guard let name = archiveEntryName(entry) else {
                continue
            }
            passed.insert(name)
            guard name == file else {
                continue
            }
            let content = ExtractedData()
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 * 1024, alignment: 16)
            defer {
                buffer.deallocate()
            }
            while !isCancelled() {
                let count = archive_read_data(archive, buffer.baseAddress, buffer.count)
                if count == 0 {
                    return try? content.finish()
                }
                guard count > 0, (try? content.append(UnsafeRawBufferPointer(rebasing: buffer[..<count]))) != nil else {
                    return nil
                }
            }
            return nil
        }
        return nil
    }
}

/// Keeps the reader of the last archives for a short time
final class ArchiveReaderPool: @unchecked Sendable {
    static let shared = ArchiveReaderPool()
    private static let capacity = 2
    private static let lifetime: TimeInterval = 30
    
    private let lock = NSLock()
    private var idle: [(key: String, reader: ArchiveReader, date: Date)] = []
    
    /// The caller owns the reader until it gives it back
    func take(key: String, file: String) -> ArchiveReader? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = idle.firstIndex(where: { $0.key == key && $0.reader.canStillReach(file) }) else {
            return nil
        }
        return idle.remove(at: index).reader
    }
    
    func giveBack(key: String, reader: ArchiveReader) {
        lock.lock()
        // freed after the unlock: closing an archive takes time
        var dropped = idle.filter { $0.key == key }
        idle.removeAll(where: { $0.key == key })
        idle.append((key, reader, Date()))
        while idle.count > ArchiveReaderPool.capacity {
            dropped.append(idle.removeFirst())
        }
        lock.unlock()
        withExtendedLifetime(dropped) {}
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + ArchiveReaderPool.lifetime + 1) {
            self.dropOld()
        }
    }
    
    private func dropOld() {
        lock.lock()
        let old = idle.filter { $0.date.timeIntervalSinceNow < -ArchiveReaderPool.lifetime }
        idle.removeAll(where: { $0.date.timeIntervalSinceNow < -ArchiveReaderPool.lifetime })
        lock.unlock()
        withExtendedLifetime(old) {}
    }
}

func getDataFromArchive(item: RemoteItem, file: String) async -> Data? {
    let key = "\(item.storage)\n\(item.id)\n\(item.size)\n\(item.mDate?.timeIntervalSince1970 ?? 0)"
    let flag = CancellationFlag()
    return await withTaskCancellationHandler {
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let reader = ArchiveReaderPool.shared.take(key: key, file: file) ?? ArchiveReader(item: item) else {
                    continuation.resume(returning: nil)
                    return
                }
                let data = reader.extract(file, isCancelled: { flag.isCancelled })
                if data != nil {
                    ArchiveReaderPool.shared.giveBack(key: key, reader: reader)
                }
                continuation.resume(returning: data)
            }
        }
    } onCancel: {
        flag.isCancelled = true
    }
}

public class ArchiveRemoteItem: RemoteSubItem {
    let baseItem: RemoteItem
    let filepath: String

    override init?(storage: String, id: String) async {
        let section = id.components(separatedBy: "\t")
        guard section.count > 1, let path = section.last else {
            return nil
        }
        filepath = path
        guard let item = await CloudFactory.shared.data.getData(storage: storage, fileId: section.dropLast().joined(separator: "\t"))?.getItem() else {
            return nil
        }
        baseItem = item
        await super.init(storage: storage, id: id)
    }

    class func Create(from item: RemoteItem) async -> RemoteItem? {
        let itemid = item.id
        let storage = item.storage
        let mDate = item.mDate
        let path = item.path
        let context = CloudFactory.shared.data.backgroundContext
        
        guard await CloudFactory.shared.data.listData(storage: storage, parentID: itemid).isEmpty else {
            return item
        }
        
        let content = await processArchive(item: item)
        
        await context.perform {
            for (subItem, subInfo) in content {
                let id = "\(itemid)\t\(subItem)"
                let comp = subItem.components(separatedBy: "/").filter({ !$0.isEmpty })
                let name = comp.last ?? ""
                let parent: String
                if comp.count > 1 {
                    parent = "\(itemid)\t\(comp.dropLast().joined(separator: "/"))/"
                } else {
                    parent = itemid
                }
                
                let newitem = RemoteData(context: context)
                newitem.storage = storage
                newitem.id = id
                newitem.name = name
                newitem.ext = name.components(separatedBy: ".").last ?? ""
                newitem.cdate = subInfo.cdata
                newitem.mdate = subInfo.mdate
                newitem.folder = subItem.hasSuffix("/")
                newitem.size = subInfo.size
                newitem.parent = parent
                newitem.parentDate = mDate
                newitem.path = path + "/\(subItem)"
                newitem.subid = "CAB" + itemid
                
                newitem.baseStorage = storage
                newitem.baseId = itemid
            }
            try? context.save()
        }
        
        return item
    }
    
    public override func open() async -> RemoteStream {
        return await ArchiveStream(remote: self)
    }
    
    override public func mkdir(newname: String) async -> String? {
        return nil
    }
    
    override public func delete() async -> Bool{
        return false
    }
    
    override public func rename(newname: String) async -> String? {
        return nil
    }
    
    override public func changetime(newdate: Date) async -> String?{
        return nil
    }
    
    override public func move(toParentId: String) async -> String? {
        return nil
    }
    
    override public func read(start: Int64?, length: Int64?) async throws -> Data? {
        return nil
    }
}

public class ArchiveStream: SlotStream {
    let remote: ArchiveRemoteItem
    var itemData: Data?
    
    init(remote: ArchiveRemoteItem) async {
        self.remote = remote
        await super.init(size: remote.size)
    }
    
    override func fillHeader() async {
        itemData = await getDataFromArchive(item: remote.baseItem, file: remote.filepath)
        if itemData == nil {
            await setError()
        }
        await super.fillHeader()
    }
    
    override func firstFill() async {
    }
    
    override func subFillBuffer(pos: ClosedRange<Int64>) async {
    }

    override public func read(position : Int64 = 0, length: Int = -1, onProgress: ((Int) async throws ->Void)? = nil) async throws -> Data? {
        if error {
            return nil
        }
        guard await initialized.wait(timeout: .seconds(30)) == .success else {
            return nil
        }
        guard let itemData = itemData else {
            return nil
        }
        if position >= itemData.count {
            return Data()
        }
        let length = length < 0 ? itemData.count - Int(position) : length
        let uppper = min(itemData.count, Int(position) + length)
        return itemData[Data.Index(position)..<uppper]
    }
}
