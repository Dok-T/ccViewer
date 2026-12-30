//
//  FilePart.swift
//  RemoteCloud
//

import Foundation

extension FileHandle {
    /// The next part of a file that is sent, nil at its end.
    /// The system ends the extension for the Files app at about 20 MB of memory. There the part is mapped: its pages
    /// stay in the file and do not count. The file must not get shorter as long as the part is used.
    func readPart(upToCount count: Int, mapped: Bool = FilesAccess.isExtension) throws -> Data? {
        guard mapped else {
            guard let data = try read(upToCount: count), !data.isEmpty else { return nil }
            return data
        }
        let position = try offset()
        let end = try seekToEnd()
        guard position < end, count > 0 else {
            try seek(toOffset: position)
            return nil
        }
        let length = min(count, Int(end - position))
        // a mapping starts at a page
        let skipped = Int(position % UInt64(getpagesize()))
        guard let start = mmap(nil, skipped + length, PROT_READ, MAP_PRIVATE, fileDescriptor, off_t(position) - off_t(skipped)), start != MAP_FAILED else {
            throw CocoaError(.fileReadUnknown)
        }
        try seek(toOffset: position + UInt64(length))
        return Data(bytesNoCopy: start + skipped, count: length, deallocator: .custom { _, _ in
            munmap(start, skipped + length)
        })
    }
}
