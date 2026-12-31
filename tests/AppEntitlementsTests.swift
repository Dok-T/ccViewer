import Foundation

/// Without arguments: the reader against made-up programs.
/// With a program and "yes" or "no": whether its signature allows CloudKit.
@main
struct AppEntitlementsTests {
    static func main() throws {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.count == 2, let program = arguments.first, let expected = arguments.last {
            let found = AppEntitlements.read(from: try Data(contentsOf: URL(fileURLWithPath: program))) ?? [:]
            let allowed = AppEntitlements.allowCloudKit(found) && AppEntitlements.allowDocuments(found)
            check(allowed == (expected == "yes") && !found.isEmpty, "\(program): \(found)")
            print("\(program): iCloud \(allowed ? "yes" : "no")")
            return
        }

        let app: [String: Any] = [
            "com.apple.developer.icloud-services": ["CloudKit", "CloudDocuments"],
            "com.apple.developer.icloud-container-identifiers": ["iCloud.example.app"],
            "com.apple.developer.ubiquity-container-identifiers": ["iCloud.example.app"],
        ]
        let whole = try program(app)
        let read = AppEntitlements.read(from: whole) ?? [:]
        check(read.count == 3 && AppEntitlements.allowCloudKit(read) && AppEntitlements.allowDocuments(read), "all entitlements: \(read)")

        // what a sideloading tool leaves
        let sideloaded = AppEntitlements.read(from: try program(["com.apple.security.application-groups": ["group.example"]])) ?? [:]
        check(sideloaded.count == 1 && !AppEntitlements.allowCloudKit(sideloaded) && !AppEntitlements.allowDocuments(sideloaded), "sideloaded: \(sideloaded)")
        // what other tools make of it
        for wrong: (services: Any, containers: Any) in [("*", ["iCloud.example.app"]), (["CloudKit"], [String]()), (["CloudKit"], ["*"]), (["CloudKit"], "*"),
                                                       (["CloudDocuments"], ["iCloud.example.app"])] {
            let entitlements = AppEntitlements.read(from: try program(["com.apple.developer.icloud-services": wrong.services,
                                                                       "com.apple.developer.icloud-container-identifiers": wrong.containers])) ?? [:]
            check(entitlements.count == 2 && !AppEntitlements.allowCloudKit(entitlements), "\(wrong)")
        }

        check(AppEntitlements.read(from: try program(nil)) == nil, "a signature without entitlements")
        check(AppEntitlements.read(from: Data()) == nil, "an empty file")
        check(AppEntitlements.read(from: Data("#!/bin/sh\n".utf8)) == nil, "a script")
        // nothing of a damaged file may end the app
        for length in 0..<whole.count {
            _ = AppEntitlements.read(from: whole.prefix(length))
        }
        for offset in 0..<whole.count {
            var damaged = whole
            damaged[offset] = 0xff
            _ = AppEntitlements.read(from: damaged)
        }
        print("AppEntitlementsTests: ok")
    }

    static func program(_ entitlements: [String: Any]?) throws -> Data {
        func little(_ values: UInt32...) -> Data { values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } } }
        func big(_ values: UInt32...) -> Data { values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } } }

        // the code directory first, then the entitlements
        let directory = big(0xfade0c02, 12, 0)
        var parts = [(kind: UInt32(0), data: directory)]
        if let entitlements {
            let text = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
            parts.append((5, big(0xfade7171, UInt32(text.count + 8)) + text))
        }
        var index = Data(), content = Data()
        for part in parts {
            index += big(part.kind, UInt32(12 + parts.count * 8 + content.count))
            content += part.data
        }
        let signature = big(0xfade0cc0, UInt32(12 + index.count + content.count), UInt32(parts.count)) + index + content

        // a header, a command to skip, the command with the place of the signature
        let start = UInt32(32 + 16 + 16)
        return little(0xfeedfacf, 0x0100000c, 0, 2, 2, 32, 0, 0)
            + little(0x2a, 16, 0, 0)
            + little(0x1d, 16, start, UInt32(signature.count))
            + signature
    }

    static func check(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAILED: \(message)")
            exit(1)
        }
    }
}
