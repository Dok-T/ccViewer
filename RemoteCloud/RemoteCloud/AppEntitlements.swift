//
//  AppEntitlements.swift
//  RemoteCloud
//

import Foundation

/// What the running app may use of iCloud.
///
/// A tool that signs the app with another Apple ID (sideloading) drops the entitlements this account cannot have,
/// and iOS ends an app that opens CloudKit without them. FileManager.ubiquityIdentityToken does not tell: it is
/// there as soon as the device is signed in to iCloud. So this looks at the signature of the app.
public enum ICloudAccess {
#if targetEnvironment(simulator)
    // the simulator keeps the entitlements in another place, and does not enforce them
    public static let cloudKit = true
    public static let documents = true
#else
    private static let entitlements = Bundle.main.executableURL
        .flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
        .flatMap { AppEntitlements.read(from: $0) } ?? [:]

    /// CKContainer.default() may be called
    public static let cloudKit = AppEntitlements.allowCloudKit(entitlements)
    /// the app has a folder in iCloud Drive
    public static let documents = AppEntitlements.allowDocuments(entitlements)
#endif
}

/// Reads the entitlements in the code signature of a program for arm64 or x86_64 (Mach-O, one architecture).
enum AppEntitlements {
    static func allowCloudKit(_ entitlements: [String: Any]) -> Bool {
        // some tools write "*" in place of the list, which ends the app too
        guard let services = entitlements["com.apple.developer.icloud-services"] as? [String],
              let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] else {
            return false
        }
        return services.contains { $0 == "CloudKit" || $0 == "CloudKit-Anonymous" } && isNamed(containers)
    }

    static func allowDocuments(_ entitlements: [String: Any]) -> Bool {
        isNamed(entitlements["com.apple.developer.ubiquity-container-identifiers"] as? [String] ?? [])
    }

    private static func isNamed(_ containers: [String]) -> Bool {
        containers.first.map { !$0.isEmpty && !$0.contains("*") } ?? false
    }

    /// nil: no signature, no entitlements in it, or not such a program
    static func read(from program: Data) -> [String: Any]? {
        guard number(program, 0) == 0xfeedfacf, let commands = number(program, 16) else { return nil }
        // the load commands follow the header of 32 bytes
        var offset = 32
        for _ in 0..<commands {
            guard let command = number(program, offset), let size = number(program, offset + 4), size >= 8 else { return nil }
            if command == 0x1d { // LC_CODE_SIGNATURE
                guard let start = number(program, offset + 8), let length = number(program, offset + 12) else { return nil }
                return part(program, start, length).flatMap { entitlements(inSignature: $0) }
            }
            offset += size
        }
        return nil
    }

    /// A signature is a list of parts, each with its kind and place. Its numbers are big-endian.
    private static func entitlements(inSignature signature: Data) -> [String: Any]? {
        guard number(signature, 0, bigEndian: true) == 0xfade0cc0,
              let count = number(signature, 8, bigEndian: true), count <= signature.count / 8 else {
            return nil
        }
        for index in 0..<count where number(signature, 12 + index * 8, bigEndian: true) == 5 { // the entitlements as XML
            guard let start = number(signature, 16 + index * 8, bigEndian: true),
                  number(signature, start, bigEndian: true) == 0xfade7171,
                  let length = number(signature, start + 4, bigEndian: true), length >= 8,
                  let text = part(signature, start + 8, length - 8) else {
                return nil
            }
            return (try? PropertyListSerialization.propertyList(from: text, format: nil)) as? [String: Any]
        }
        return nil
    }

    private static func part(_ data: Data, _ start: Int, _ length: Int) -> Data? {
        guard start >= 0, length >= 0, start <= data.count, length <= data.count - start else { return nil }
        return Data(data.dropFirst(start).prefix(length))
    }

    private static func number(_ data: Data, _ offset: Int, bigEndian: Bool = false) -> Int? {
        guard let bytes = part(data, offset, 4), bytes.count == 4 else { return nil }
        return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
    }
}
