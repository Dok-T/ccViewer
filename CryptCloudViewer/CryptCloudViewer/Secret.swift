//
//  Secret.swift
//  CryptCloudViewer
//
//  Created by rei9 on 2025/10/29.
//

import Foundation

/// The values are set in Secret.local.xcconfig, not here: see Secret.xcconfig.
class SecretItems {
    static let kReceiverAppID = value("kReceiverAppID")
    static let GIDSigninDebugKey = value("GIDSigninDebugKey")

    private static func value(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: "ServiceSecrets") as? [String: String])?[key] ?? ""
    }
}
