//
//  Secret.swift
//  RemoteCloud
//
//  Created by rei8 on 2019/04/26.
//  Copyright © 2019 lithium03. All rights reserved.
//

import Foundation

/// The keys of this app at the services, empty when the build has none.
/// They are set in CryptCloudViewer/Secret.local.xcconfig, not here, and come through the Info.plist of the app.
class SecretItems {
    public class Dropbox {
        public static let client_id = value("DropboxClientID")
        public static let callbackUrlScheme = value("DropboxCallbackScheme")
    }
    public class OneDrive {
        public static let client_id = value("OneDriveClientID")
        public static let callbackUrlScheme = value("OneDriveCallbackScheme")
    }
    public class pCloud {
        public static let callbackUrlScheme = value("pCloudCallbackScheme")
        public static let client_id = value("pCloudClientID")
        public static let client_secret = value("pCloudClientSecret")
    }
    public class Drime {
        public static let client_id = value("DrimeClientID")
        public static let callbackUrlScheme = value("DrimeCallbackScheme")
    }

    private static func value(_ key: String) -> String {
        (FilesAccess.appBundle.object(forInfoDictionaryKey: "ServiceSecrets") as? [String: String])?[key] ?? ""
    }

    /// false when the service needs a key and this build has none: its sign-in cannot work, and the
    /// sign-in libraries end the app when they get an empty key.
    static func hasKeys(for service: CloudStorages) -> Bool {
        switch service {
        case .DropBox:
            !Dropbox.client_id.isEmpty && !Dropbox.callbackUrlScheme.isEmpty
        case .OneDrive:
            !OneDrive.client_id.isEmpty && !OneDrive.callbackUrlScheme.isEmpty
        case .pCloud:
            !pCloud.client_id.isEmpty && !pCloud.callbackUrlScheme.isEmpty
        case .Drime:
            !Drime.client_id.isEmpty && !Drime.callbackUrlScheme.isEmpty
        case .GoogleDrive:
            !(Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? "").isEmpty
        default:
            true
        }
    }
}
