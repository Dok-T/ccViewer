//
//  Cryptomator.swift
//  RemoteCloud
//
//  Created by rei8 on 2019/04/30.
//  Copyright © 2019 lithium03. All rights reserved.
//

import Foundation
import CommonCrypto
import CoreData
import os.log
import SwiftUI
import AuthenticationServices
import CryptoKit

struct PasswordCryptometorView: View {
    let callback: (String) async -> Void
    let onDismiss: () -> Void
    @State var ok = false

    @State var showPassword = false
    @State var password = ""

    var body: some View {
        ZStack {
            Form {
                Text("CryptCryptometor configuration")
                Section("Password") {
                    HStack {
                        if showPassword {
                            TextField("password", text: $password)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                        }
                        else {
                            SecureField("password", text: $password)
                        }
                        Button {
                            showPassword.toggle()
                        } label: {
                            if showPassword {
                                Image(systemName: "eye.slash")
                            }
                            else {
                                Image(systemName: "eye")
                                    .tint(.gray)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Select root folder") {
                    ok = true
                    Task {
                        await callback(password)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(ok)

            if ok {
                ProgressView()
                    .padding(30)
                    .background {
                        Color(uiColor: .systemBackground)
                            .opacity(0.9)
                    }
                    .scaleEffect(3)
                    .cornerRadius(10)
            }
        }
        .onDisappear {
            if ok { return }
            onDismiss()
        }
    }
}

public class Cryptomator: ChildStorage {
    
    fileprivate var encryptionMasterKey = [UInt8]()
    fileprivate var macMasterKey = [UInt8]()
    fileprivate var scryptSalt = [UInt8]()
    fileprivate var kek = [UInt8]()
    fileprivate var scryptCostParam = 32768
    fileprivate var scryptBlockSize = 8
    private var KEY_LEN_BYTES = 32
    
    var shorteningThreshold = 220
    var cipherCombo = "SIV_GCM"
    let DATA_DIR_NAME = "d"
    var masterkey_filename = "masterkey.cryptomator"
    let vault_cryptomator = "vault.cryptomator"
    let normal_ext = ".c9r"
    let shortened_ext = ".c9s"

    enum ItemType {
        case regular
        case directory
        case symlink
        case broken
    }
    
    public override func getStorageType() -> CloudStorages {
        return .Cryptomator
    }
    
    override var derivedKey: [UInt8]? {
        kek
    }
    
    public override init(name: String) async {
        await super.init(name: name)
        service = CloudFactory.getServiceName(service: .Cryptomator)
        storageName = name
        
        if let saved = await savedDerivedKey() {
            kek = saved
        }
        if let password = await getKeyChain(key: "\(storageName ?? "")_password"), let datastr = await getKeyChain(key: "\(storageName ?? "")_masterKey"), let datastr2 = await getKeyChain(key: "\(storageName ?? "")_vault"){
            guard let data = datastr.data(using: .utf8) else {
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                return
            }
            guard let masterkey = json as? [String: Any] else {
                return
            }
            
            guard let (_, payload) = decodeJWT(datastr2) else { return }

            let jsondata = masterkey.merging(payload, uniquingKeysWith: { $1 })

            if await restoreMasterKeyFromJson(password: password, json: jsondata) {
                os_log("%{public}@", log: log, type: .debug, "restore_Key(cryptomator:\(storageName ?? "")) restore key success")
            }
            else {
                os_log("%{public}@", log: log, type: .debug, "restore_Key(cryptomator:\(storageName ?? "")) restore key failed")
            }
        }
    }

    public override func auth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void,  webAuthenticationSession: WebAuthenticationSession, selectItem: @escaping () async -> (String, String)?) async -> Bool {
        let authRet = await withCheckedContinuation { authContinuation in
            Task {
                let presentRet = await withCheckedContinuation { continuation in
                    callback(PasswordCryptometorView(callback: { pass in
                        if await super.auth(callback: callback, webAuthenticationSession: webAuthenticationSession, selectItem: selectItem) {
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_password", value: pass)
                            guard await self.generateKey() else {
                                authContinuation.resume(returning: false)
                                return
                            }
                            authContinuation.resume(returning: true)
                        }
                        else {
                            authContinuation.resume(returning: false)
                        }
                    }, onDismiss: {
                        authContinuation.resume(returning: false)
                    }), continuation)
                }
                guard presentRet else {
                    authContinuation.resume(returning: false)
                    return
                }
            }
        }
        return authRet
    }
    
    public override func configureExisting(backingStorage: String, backingFileId: String, config: EncryptedFolderConfig) async throws {
        guard case let .cryptomator(pass) = config else {
            return try await super.configureExisting(backingStorage: backingStorage, backingFileId: backingFileId, config: config)
        }
        let items = try await readBackingFolder(storage: backingStorage, fileId: backingFileId)
        if let error = missingVaultConfigError(format: .cryptomator, entryNames: items.compactMap(\.name)) {
            throw error
        }
        // readMasterKeyFile reads the vault through the base; it saves the vault keys only once they verify
        baseRootStorage = backingStorage
        baseRootFileId = backingFileId
        guard let json = await readMasterKeyFile(pass: pass), await restoreMasterKeyFromJson(password: pass, json: json) else {
            baseRootStorage = ""
            baseRootFileId = ""
            throw EncryptedFolderValidationError.invalidCredentials(format: EncryptedFolderFormat.cryptomator.displayName)
        }
        await saveBacking(storage: backingStorage, fileId: backingFileId)
        let _ = await setKeyChain(key: "\(storageName ?? "")_password", value: pass)
    }

    public override func createNew(backingStorage: String, backingFileId: String, config: EncryptedFolderConfig) async throws {
        guard case let .cryptomator(pass) = config else {
            return try await super.createNew(backingStorage: backingStorage, backingFileId: backingFileId, config: config)
        }
        let items = try await readBackingFolder(storage: backingStorage, fileId: backingFileId)
        if let error = nonEmptyVaultFolderError(format: .cryptomator, entryNames: items.compactMap(\.name)) {
            throw error
        }
        guard let (json, jwt) = generateMasterKey(password: pass) else {
            throw EncryptedFolderValidationError.vaultCreationFailed(format: EncryptedFolderFormat.cryptomator.displayName)
        }
        baseRootStorage = backingStorage
        baseRootFileId = backingFileId
        let wroteMasterKey = await writeMasterKeyFile(json: json)
        let wroteVault = wroteMasterKey ? await writeVaultCryptomatorFile(jwt: jwt) : false
        let madeRoot = wroteVault ? await makeRootFolder() : false
        guard wroteMasterKey && wroteVault && madeRoot else {
            baseRootStorage = ""
            baseRootFileId = ""
            throw EncryptedFolderValidationError.vaultCreationFailed(format: EncryptedFolderFormat.cryptomator.displayName)
        }
        await saveBacking(storage: backingStorage, fileId: backingFileId)
        let _ = await setKeyChain(key: "\(storageName ?? "")_password", value: pass)
    }

    override public func logout() async {
        if let name = storageName {
            let _ = await delKeyChain(key: "\(name)_password")
            let _ = await delKeyChain(key: "\(name)_masterKey")
            let _ = await delKeyChain(key: "\(name)_vault")
        }
        await super.logout()
    }
    
    func wrapKey(_ rawKey: [UInt8], kek: [UInt8]) -> [UInt8] {
        var wrappedKeyLen = CCSymmetricWrappedSize(CCWrappingAlgorithm(kCCWRAPAES), rawKey.count)
        var wrappedKey = [UInt8](repeating: 0x00, count: wrappedKeyLen)
        let status = CCSymmetricKeyWrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, rawKey, rawKey.count, &wrappedKey, &wrappedKeyLen)
        if status == kCCSuccess {
            return wrappedKey
        } else {
            return []
        }
    }

    func unwrapKey(_ wrappedKey: [UInt8], kek: [UInt8]) -> [UInt8] {
        var unwrappedKeyLen = CCSymmetricUnwrappedSize(CCWrappingAlgorithm(kCCWRAPAES), wrappedKey.count)
        var unwrappedKey = [UInt8](repeating: 0x00, count: unwrappedKeyLen)
        let status = CCSymmetricKeyUnwrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen, kek, kek.count, wrappedKey, wrappedKey.count, &unwrappedKey, &unwrappedKeyLen)
        if status == kCCSuccess {
            assert(unwrappedKeyLen == kCCKeySizeAES256)
            return unwrappedKey
        } else {
            return []
        }
    }

    func checkVaultVersion(versionMac: String, version: Int, macKey: [UInt8]) -> Bool {
        guard let storedVersionMac = Data(base64Encoded: versionMac), storedVersionMac.count == CC_SHA256_DIGEST_LENGTH else {
            return false
        }
        var calculatedVersionMac = [UInt8](repeating: 0x00, count: Int(CC_SHA256_DIGEST_LENGTH))
        guard let version32 = UInt32(exactly: version) else { return false }
        let versionBytes = withUnsafeBytes(of: version32.bigEndian, Array.init)
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), macKey, macKey.count, versionBytes, versionBytes.count, &calculatedVersionMac)
        var diff: UInt8 = 0x00
        for i in 0 ..< calculatedVersionMac.count {
            diff |= calculatedVersionMac[i] ^ storedVersionMac[i]
        }
        return diff == 0x00
    }

    func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func base64URLDecode(_ string: String) -> Data? {
        var stringtoDecode = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        switch stringtoDecode.count % 4 {
        case 2:
            stringtoDecode += "=="
        case 3:
            stringtoDecode += "="
        default:
            break
        }
        return Data(base64Encoded: stringtoDecode, options: [])
    }

    func encodeJWT(header: [String: Any], payload: [String: Any], key: [UInt8]) -> String {
        guard let alg = header["alg"] as? String else {
            return ""
        }
        guard let headerData = try? JSONSerialization.data(withJSONObject: header) else {
            return ""
        }
        let segment0 = base64URLEncode(headerData)
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload) else {
            return ""
        }
        let segment1 = base64URLEncode(payloadData)
        let signatureInput = "\(segment0).\(segment1)"

        let sign = HMACSign([UInt8](signatureInput.data(using: .utf8)!), key: key, alg: alg)
        let segment2 = base64URLEncode(Data(sign))
        return "\(segment0).\(segment1).\(segment2)"
    }
    
    func decodeJWT(_ token: String) -> (header: [String: Any], payload: [String: Any])? {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else {
            return nil
        }
        guard let headerData = base64URLDecode(String(segments[0])) else {
            return nil
        }
        guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any] else {
            return nil
        }
        guard let payloadData = base64URLDecode(String(segments[1])) else {
            return nil
        }
        guard let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }
        return (header: header, payload: payload)
    }

    func verifyJWT(_ token: String, key: [UInt8], alg: String) -> Bool {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else {
            return false
        }
        let signatureInput = "\(segments[0]).\(segments[1])"
        
        guard let signature = base64URLDecode(String(segments[2])) else {
            return false
        }
        
        let mac = HMACSign([UInt8](signatureInput.data(using: .utf8)!), key: key, alg: alg)

        guard mac.count == signature.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<mac.count {
            diff |= mac[i] ^ signature[i]
        }
        return diff == 0
    }

    func generateMasterKey(password: String) -> (masterKey: [String: Any], vault: String)? {
        encryptionMasterKey = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, encryptionMasterKey.count, &encryptionMasterKey) == errSecSuccess else {
            return nil
        }
        macMasterKey = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, macMasterKey.count, &macMasterKey) == errSecSuccess else {
            return nil
        }
        scryptSalt = [UInt8](repeating: 0, count: 8)
        guard SecRandomCopyBytes(kSecRandomDefault, scryptSalt.count, &scryptSalt) == errSecSuccess else {
            return nil
        }
        let rawKey = encryptionMasterKey + macMasterKey
        let kek = SCrypt.ComputeDerivedKey(key: [UInt8](password.data(using: .utf8)!), salt: scryptSalt, cost: scryptCostParam, blockSize: scryptBlockSize, derivedKeyLength: KEY_LEN_BYTES)
        let wrappedEncryptionMasterKey = wrapKey(encryptionMasterKey, kek: kek)
        let wrappedMacMasterKey = wrapKey(macMasterKey, kek: kek)
        
        let version = 999
        var verValue = UInt32(version).bigEndian
        let verData = Data(bytes: &verValue, count: MemoryLayout.size(ofValue: verValue))
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), macMasterKey, macMasterKey.count, [UInt8](verData), verData.count, &result)
        
        let jsonData: [String: Any] = [
            "version": version,
            "scryptSalt": Data(scryptSalt).base64EncodedString(),
            "scryptCostParam": scryptCostParam,
            "scryptBlockSize": scryptBlockSize,
            "primaryMasterKey": Data(wrappedEncryptionMasterKey).base64EncodedString(),
            "hmacMasterKey": Data(wrappedMacMasterKey).base64EncodedString(),
            "versionMac": Data(result).base64EncodedString(),
        ]
        let header: [String: Any] = [
            "typ": "JWT",
            "alg": "HS256",
            "kid": "masterkeyfile:masterkey.cryptomator",
        ]
        let payload: [String: Any] = [
            "format": 8,
            "shorteningThreshold": shorteningThreshold,
            "jti": UUID().uuidString,
            "cipherCombo": cipherCombo,
        ]
        
        return (masterKey: jsonData, vault: encodeJWT(header: header, payload: payload, key: rawKey))
    }
    
    @concurrent
    func restoreMasterKeyFromJson(password: String, json: [String: Any]) async -> Bool {
        guard let costParam = json["scryptCostParam"] as? Int else {
            return false
        }
        scryptCostParam = costParam
        guard let blockSize = json["scryptBlockSize"] as? Int else {
            return false
        }
        scryptBlockSize = blockSize
        guard let saltstr = json["scryptSalt"] as? String else {
            return false
        }
        guard let salt = Data(base64Encoded: saltstr) else {
            return false
        }
        scryptSalt = [UInt8](salt)
        guard let pmkstr = json["primaryMasterKey"] as? String else {
            return false
        }
        guard let pmk = Data(base64Encoded: pmkstr) else {
            return false
        }
        let wrappedEncryptionMasterKey = [UInt8](pmk)
        guard let hmkstr = json["hmacMasterKey"] as? String else {
            return false
        }
        guard let hmk = Data(base64Encoded: hmkstr) else {
            return false
        }
        let wrappedMacMasterKey = [UInt8](hmk)
        guard let shorteningThreshold = json["shorteningThreshold"] as? Int else {
            return false
        }
        self.shorteningThreshold = shorteningThreshold
        guard let cipherCombo = json["cipherCombo"] as? String else {
            return false
        }
        self.cipherCombo = cipherCombo

        if kek.isEmpty {
            guard !FilesAccess.isExtension else { return false }
            kek = SCrypt.ComputeDerivedKey(key: [UInt8](password.data(using: .utf8)!), salt: scryptSalt, cost: scryptCostParam, blockSize: scryptBlockSize, derivedKeyLength: KEY_LEN_BYTES)
        }
        guard kek.count == KEY_LEN_BYTES else {
            return false
        }
        encryptionMasterKey = unwrapKey(wrappedEncryptionMasterKey, kek: kek)
        macMasterKey = unwrapKey(wrappedMacMasterKey, kek: kek)
        return true
    }
        
    func loadMasterKey(password: String) async -> (Bool, Bool) {
        guard let json = await readMasterKey() else {
            return (false, false)
        }
        let ret = await restoreMasterKeyFromJson(password: password, json: json)
        return (true, ret)
    }
    
    @concurrent
    @discardableResult
    func generateKey() async -> Bool {
        let password = await getKeyChain(key: "\(storageName ?? "")_password") ?? ""
        let (loading, success) = await loadMasterKey(password: password)
        if loading {
            return success
        }
        // no vault files can also mean that the listing failed: only a folder that is known to be empty gets a new vault
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase,
              await bs.listConfirmed(fileId: baseRootFileId),
              await CloudFactory.shared.data.listData(storage: baseRootStorage, parentID: baseRootFileId).isEmpty else {
            return false
        }
        guard let (json, jwt) = generateMasterKey(password: password) else {
            return false
        }
        async let t1 = await writeMasterKeyFile(json: json)
        async let t2 = await writeVaultCryptomatorFile(jwt: jwt)
        async let t3 = await makeRootFolder()
        
        let (s1,s2,s3) = await (t1, t2, t3)
        return s1 && s2 && s3
    }
    
    // One listing operation (listChildren) walks the same base folders many times
    // (DATA_DIR_NAME, the 2 letter folders, the hash folders...).
    // Within one operation each base folder is reloaded only once; outside of it, always reloaded.
    actor ListSession {
        private var tasks: [String: Task<Bool, Never>] = [:]
        /// false when a folder or a name could not be read
        private(set) var isComplete = true

        /// - Parameter body: gives false when it could not read the folder
        func reload(_ id: String, _ body: @escaping @Sendable () async -> Bool) async {
            if let task = tasks[id] {
                // already reloaded, or being reloaded by another child task
                _ = await task.value
                return
            }
            let task = Task { await body() }
            tasks[id] = task
            if await !task.value {
                isComplete = false
            }
        }

        func noteFailure() {
            isComplete = false
        }
    }
    @TaskLocal static var listSession: ListSession?

    func findParentStorage(baseId: String = "") async -> [RemoteDataDTO] {
        let fixId = baseId == "" ? baseRootFileId: baseId
        let storage = baseRootStorage
        if let session = Cryptomator.listSession {
            await session.reload(fixId) {
                await (CloudFactory.shared.storageList.get(storage) as? RemoteStorageBase)?.listConfirmed(fileId: fixId) ?? false
            }
        }
        else {
            await CloudFactory.shared.storageList.get(storage)?.list(fileId: fixId)
        }
        return await CloudFactory.shared.data.listData(storage: storage, parentID: fixId)
    }

    func findParentStorage(path: ArraySlice<String>, baseId: String = "", expand: Bool = true) async -> [RemoteDataDTO] {
        if path.count == 0 {
            guard let item = await CloudFactory.shared.data.getData(storage: baseRootStorage, fileId: baseId == "" ? baseRootFileId : baseId) else {
                return []
            }
            if item.folder && expand {
                let items = await findParentStorage(baseId: baseId == "" ? baseRootFileId : baseId)
                let ret = await withTaskGroup { group in
                    for id in items.compactMap({ $0.id }) {
                        group.addTask {
                            await CloudFactory.shared.data.getData(storage: self.baseRootStorage, fileId: id)
                        }
                    }
                    return await group.reduce(into: []) { result, item in
                        result.append(item)
                    }
                }.compactMap({ $0 })
                return ret
            }
            return [item]
        }
        let result = await findParentStorage(baseId: baseId)
        let p = path.prefix(1).map { $0 }
        for item in result {
            guard let name = item.name, let id = item.id else {
                continue
            }
            if name == p[0] {
                return await findParentStorage(path: path.dropFirst(), baseId: id, expand: expand)
            }
        }
        return []
    }

    func makeParentStorage(path: ArraySlice<String>, baseId: String = "") async -> RemoteDataDTO? {
        if path.count == 0 {
            guard let item = await CloudFactory.shared.data.getData(storage: baseRootStorage, fileId: baseId == "" ? baseRootFileId : baseId) else {
                return nil
            }
            return item
        }
        let result = await findParentStorage(baseId: baseId)
        let p = path.prefix(1).map { $0 }
        for item in result {
            guard let name = item.name, let id = item.id else {
                continue
            }
            if name == p[0] {
                return await makeParentStorage(path: path.dropFirst(), baseId: id)
            }
        }
        guard let bs = await CloudFactory.shared.storageList.get(self.baseRootStorage) as? RemoteStorageBase else {
            return nil
        }
        guard let newid = await bs.mkdir(parentId: baseId == "" ? self.baseRootFileId : baseId, newname: p[0]) else {
            return nil
        }
        return await makeParentStorage(path: path.dropFirst(), baseId: newid)
    }
    
    func writeMasterKeyFile(json: [String: Any]) async -> Bool {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        guard let jsonStr = String(bytes: jsonData, encoding: .utf8) else {
            return false
        }
        let _ = await setKeyChain(key: "\(storageName ?? "")_masterKey", value: jsonStr)
        
        // generate temp file for upload
        let tempTarget = URL(filePath: NSTemporaryDirectory()).appendingPathComponent(UUID.init().uuidString)

        try? jsonStr.write(to: tempTarget, atomically: true, encoding: .utf8)
        
        // upload masterkey file
        let id = try? await CloudFactory.shared.storageList.get(baseRootStorage)?.upload(parentId: baseRootFileId, uploadname: masterkey_filename, target: tempTarget, progress: nil)
        return id != nil
    }

    func writeVaultCryptomatorFile(jwt: String) async -> Bool {
        let _ = await setKeyChain(key: "\(storageName ?? "")_vault", value: jwt)

        // generate temp file for upload
        let tempTarget = URL(filePath: NSTemporaryDirectory()).appendingPathComponent(UUID.init().uuidString)

        try? jwt.write(to: tempTarget, atomically: true, encoding: .utf8)
        
        // upload masterkey file
        let id = try? await CloudFactory.shared.storageList.get(baseRootStorage)?.upload(parentId: baseRootFileId, uploadname: vault_cryptomator, target: tempTarget, progress: nil)
        return id != nil
    }

    func generateFileIdSuffix(data: [UInt8]) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(data, CC_LONG(data.count), &digest)
        let base16 = digest.map({String(format: "%02X", $0)}).joined()
        return "." + base16.prefix(4)
    }
    
    func readMasterKey() async -> [String: Any]? {
        if let datastr = await getKeyChain(key: "\(storageName ?? "")_masterKey"), let datastr2 = await getKeyChain(key: "\(storageName ?? "")_vault") {
            guard let data = datastr.data(using: .utf8) else {
                return nil
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                return nil
            }
            guard let masterkey = json as? [String: Any] else {
                return nil
            }

            guard let (_, payload) = decodeJWT(datastr2) else { return nil }

            return masterkey.merging(payload, uniquingKeysWith: { $1 })
        }
        else {
            return await readMasterKeyFile()
        }
    }
    
    func readMasterKeyFile(pass: String? = nil) async -> [String: Any]? {
        var password = pass ?? ""
        if pass == nil {
            password = await getKeyChain(key: "\(self.storageName ?? "")_password") ?? ""
        }

        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else {
            return nil
        }
        let items = await CloudFactory.shared.data.listData(storage: baseRootStorage, parentID: baseRootFileId)
        var vaultItem: RemoteItem? = nil
        for item in items {
            if item.name == vault_cryptomator, let id = item.id {
                vaultItem = await bs.get(fileId: id)
            }
        }
        guard let vaultItem else {
            return nil
        }
        guard let token = try? await vaultItem.read() else {
            return nil
        }

        guard let tokenString = String(data: token, encoding: .utf8) else { return nil }
        guard let (header, payload) = decodeJWT(tokenString) else { return nil }
        guard let kid = header["kid"] as? String else { return nil }
        let name = kid.split(separator: ":")
        guard name.count == 2, name[0] == "masterkeyfile" else { return nil }
        masterkey_filename = String(name[1])

        var masterItem: RemoteItem? = nil
        for item in items {
            if item.name == masterkey_filename, let id = item.id {
                masterItem = await bs.get(fileId: id)
            }
        }
        guard let masterItem else {
            return nil
        }
        guard let masterkeyContent = try? await masterItem.read() else {
            return nil
        }

        guard let masterkey = try? JSONSerialization.jsonObject(with: masterkeyContent) as? [String: Any] else { return nil }
        guard let scryptSaltStr = masterkey["scryptSalt"] as? String else { return nil }
        guard let scryptSalt = Data(base64Encoded: scryptSaltStr) else { return nil }
        guard let scryptCostParam = masterkey["scryptCostParam"] as? Int else { return nil }
        guard let scryptBlockSize = masterkey["scryptBlockSize"] as? Int else { return nil }
        kek = SCrypt.ComputeDerivedKey(key: [UInt8](password.data(using: .utf8)!), salt: [UInt8](scryptSalt), cost: scryptCostParam, blockSize: scryptBlockSize, derivedKeyLength: KEY_LEN_BYTES)
        guard kek.count == KEY_LEN_BYTES else { return nil }
        guard let encryptionMasterKeyStr = masterkey["primaryMasterKey"] as? String else { return nil }
        guard let wrappedEncryptionMasterKey = Data(base64Encoded: encryptionMasterKeyStr) else { return nil }
        guard let macMasterKeyStr = masterkey["hmacMasterKey"] as? String else { return nil }
        guard let wrappedMacMasterKey = Data(base64Encoded: macMasterKeyStr) else { return nil }
        let encryptionMasterKey = unwrapKey([UInt8](wrappedEncryptionMasterKey), kek: kek)
        let macMasterKey = unwrapKey([UInt8](wrappedMacMasterKey), kek: kek)
        guard let version = masterkey["version"] as? Int else { return nil }
        guard let versionMac = masterkey["versionMac"] as? String else { return nil }
        guard checkVaultVersion(versionMac: versionMac, version: version, macKey: macMasterKey) else { return nil }
        let rawKey = encryptionMasterKey + macMasterKey
        guard let alg = header["alg"] as? String else { return nil }
        guard verifyJWT(tokenString, key: rawKey, alg: alg) else { return nil }

        let json = masterkey.merging(payload, uniquingKeysWith: { $1 })
        let _ = await setKeyChain(key: "\(storageName ?? "")_masterKey", value: String(bytes: masterkeyContent, encoding: .utf8) ?? "")
        let _ = await setKeyChain(key: "\(storageName ?? "")_vault", value: String(bytes: token, encoding: .utf8) ?? "")
        return json
    }

    private class func storeItem(parentId: String, item: RemoteDataDTO, name: String, isFolder: Bool, dirId: String, deflatedName: String, path: String, storage: String, baseStorage: String, existingItem: RemoteData? = nil, context: NSManagedObjectContext) {
        let newid = "\(dirId)/\(deflatedName)"
        let newsize = CalcDecryptedSize(crypt_size: item.size)
        
        let targetItem: RemoteData
        if let existing = existingItem {
            targetItem = existing
            targetItem.hashstr = nil
            targetItem.subinfo = nil
            targetItem.subid = nil
            targetItem.substart = 0
            targetItem.subend = 0
            targetItem.baseId = nil
            targetItem.baseStorage = nil
        } else {
            targetItem = RemoteData(context: context)
        }
        
        targetItem.storage = storage
        targetItem.id = newid
        targetItem.name = name
        
        let comp = name.components(separatedBy: ".")
        if comp.count >= 1 {
            targetItem.ext = comp.last!.lowercased()
        } else {
            targetItem.ext = ""
        }
        
        targetItem.cdate = item.cdate
        targetItem.mdate = item.mdate
        targetItem.folder = isFolder
        targetItem.size = newsize
        targetItem.hashstr = ""
        targetItem.parent = parentId
        
        targetItem.baseStorage = baseStorage
        targetItem.baseId = item.id
        
        if parentId == "" {
            targetItem.path = "\(storage):/\(name)"
        } else {
            targetItem.path = "\(path)/\(name)"
        }
    }
    
    private typealias ProcessedChild = (id: String, name: String, item: RemoteDataDTO, deflatedName: String, isFolder: Bool)
    
    /// one entry of an encrypted folder; nil when it is not a file of the vault or cannot be read
    private func processChild(_ item: RemoteDataDTO, dirId: String, dirIdHash: String, bs: RemoteStorageBase) async -> ProcessedChild? {
        guard let itemName = item.name, itemName != "dirid.c9r" else { return nil }
        let isLong = itemName.hasSuffix(shortened_ext)
        guard isLong || itemName.hasSuffix(normal_ext) else { return nil }
        
        var cipherName = itemName
        var subitems: [RemoteDataDTO] = []
        if isLong || item.folder {
            subitems = await findParentStorage(path: [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30)), itemName])
        }
        if isLong {
            guard let nameitemId = subitems.first(where: { $0.name == "name.c9s" })?.id else { return nil }
            guard let namedata = try? await bs.read(fileId: nameitemId) else {
                await Cryptomator.listSession?.noteFailure()
                return nil
            }
            guard let orgname = String(bytes: namedata, encoding: .utf8) else { return nil }
            cipherName = orgname
        }
        guard let decryptedName = decryptFilename(ciphertextName: cipherName.replacingOccurrences(of: normal_ext, with: ""), dirId: dirId) else { return nil }
        
        if let diridItemId = subitems.first(where: { $0.name == "dir.c9r" })?.id {
            guard let dirdata = try? await bs.read(fileId: diridItemId) else {
                await Cryptomator.listSession?.noteFailure()
                return nil
            }
            guard let subdirId = String(bytes: dirdata, encoding: .utf8),
                  let subdirIdHash = resolveDirectory(dirId: subdirId),
                  let dirTargetItem = await findParentStorage(path: [DATA_DIR_NAME, String(subdirIdHash.prefix(2)), String(subdirIdHash.suffix(30))], expand: false).first else { return nil }
            return (id: dirTargetItem.id ?? "", name: decryptedName, item: dirTargetItem, deflatedName: "\(itemName)/\(subdirId)", isFolder: true)
        }
        if isLong {
            guard let contentItem = subitems.first(where: { $0.name == "contents.c9r" }) else { return nil }
            return (id: contentItem.id ?? "", name: decryptedName, item: contentItem, deflatedName: itemName, isFolder: false)
        }
        guard !item.folder else { return nil }
        return (id: item.id ?? "", name: decryptedName, item: item, deflatedName: itemName, isFolder: false)
    }
    
    func subListChildren(dirId: String, fileId: String, path: String) async {
        guard let dirIdHash = resolveDirectory(dirId: dirId) else { return }
        
        let items = await findParentStorage(path: [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30))])
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return }
        
        // a folder and a long name each need requests of their own: several at once
        let processedItems = await items.concurrentCompactMap(limit: 5) { [self] item in
            await processChild(item, dirId: dirId, dirIdHash: dirIdHash, bs: bs)
        }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storageNameStr = storageName ?? ""
        let baseStorage = baseRootStorage
        
        await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "parent == %@ && storage == %@", fileId, storageNameStr)
            let existingItems = (try? viewContext.fetch(fetchRequest)) ?? []
            
            var existingDict = [String: RemoteData]()
            for item in existingItems {
                if let id = item.id { existingDict[id] = item }
            }
            
            for processed in processedItems {
                let genId = "\(dirId)/\(processed.deflatedName)"
                let existing = existingDict.removeValue(forKey: genId)
                Cryptomator.storeItem(parentId: fileId, item: processed.item, name: processed.name, isFolder: processed.isFolder, dirId: dirId, deflatedName: processed.deflatedName, path: path, storage: storageNameStr, baseStorage: baseStorage, existingItem: existing, context: viewContext)
            }
            
            for (_, orphan) in existingDict {
                Cryptomator.cascadeDelete(item: orphan, in: viewContext)
            }
            
            try? viewContext.save()
        }
    }
    
    override func listChildren(fileId: String, path: String) async {
        os_log("%{public}@", log: log, type: .debug, "ListChildren(cryptomator:\(storageName ?? "")) \(fileId)")
        await recoverBaseRootIfNeeded()

        // reload each base folder once in this listing, then use the cache
        // (only for listing: write operations must see the folders they have just made)
        let session = ListSession()
        await Cryptomator.$listSession.withValue(session) {
            if fileId == "" {
                await subListChildren(dirId: "", fileId: fileId, path: path)
            } else {
                let array = fileId.components(separatedBy: "/")
                let dirId = array.last!
                await subListChildren(dirId: dirId, fileId: fileId, path: path)
            }
        }
        if await session.isComplete {
            noteListed(fileId)
        }
    }
    
    func deflate(longFileName: String) -> String? {
        guard let longFileNameBytes = longFileName.data(using: .utf8) else {
            return nil
        }
        
        let length = Int(CC_SHA1_DIGEST_LENGTH)
        var digest = [UInt8](repeating: 0, count: length)
        let _ = longFileNameBytes.withUnsafeBytes { CC_SHA1($0.baseAddress!, CC_LONG(longFileNameBytes.count), &digest) }
        let encoded = Data(digest).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return encoded + shortened_ext
    }
    
    func resolveDirectory(dirId: String) -> String? {
        guard let inputdata = dirId.data(using: .utf8) else {
            return nil
        }
        let cleartextBytes = [UInt8](inputdata)
        guard let encryptedBytes = try? AesSiv.encrypt(aesKey: encryptionMasterKey, macKey: macMasterKey, plaintext: cleartextBytes) else {
            return nil
        }
        
        let length = Int(CC_SHA1_DIGEST_LENGTH)
        var digest = [UInt8](repeating: 0, count: length)
        let _ = encryptedBytes.withUnsafeBytes { CC_SHA1($0.baseAddress!, CC_LONG(encryptedBytes.count), &digest) }
        return BASE32.base32encode(input: Data(digest))
    }
    
    func encryptFilename(cleartextName: String, dirId: String) -> String? {
        guard let associatedData = dirId.data(using: .utf8) else {
            return nil
        }
        let cleartext = [UInt8](cleartextName.precomposedStringWithCanonicalMapping.utf8)
        guard let ciphertext = try? AesSiv.encrypt(aesKey: encryptionMasterKey, macKey: macMasterKey, plaintext: cleartext, ad: [UInt8](associatedData)) else {
            return nil
        }

        return Data(ciphertext).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }
    
    func decryptFilename(ciphertextName: String, dirId: String) -> String? {
        guard let ciphertextData = Data(base64Encoded: ciphertextName.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")) else {
            return nil
        }
        guard let associatedData = dirId.data(using: .utf8) else {
            return nil
        }
        
        guard let cleartext = try? AesSiv.decrypt(aesKey: encryptionMasterKey, macKey: macMasterKey, ciphertext: [UInt8](ciphertextData), ad: [UInt8](associatedData)) else {
            return nil
        }
        guard let cleartextString = String(bytes: cleartext, encoding: .utf8) else {
            return nil
        }
        return cleartextString
    }
    
    public override func getRaw(fileId: String) async -> RemoteItem? {
        return await CryptomatorRemoteItem(storage: storageName ?? "", id: fileId)
    }
    
    public override func getRaw(path: String) async -> RemoteItem? {
        return await CryptomatorRemoteItem(path: path)
    }

    func makeRootFolder() async -> Bool {
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else {
            return false
        }

        guard let dirIdHash = resolveDirectory(dirId: "") else {
            return false
        }

        let target = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        do {
            try Data().write(to: target)
        }
        catch {
            print(error)
            return false
        }
        guard let diridFile = processFile(target: target) else {
            return false
        }

        await bs.list(fileId: baseRootFileId)
        guard let item = await bs.get(fileId: baseRootFileId) else {
            return false
        }
        var parent = item
        for p in [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30))] {
            guard let id = await parent.mkdir(newname: p) else {
                return false
            }
            try? await Task.sleep(for: .seconds(1))
            await bs.list(fileId: parent.id)
            guard let item2 = await bs.get(fileId: id) else {
                return false
            }
            parent = item2
        }
        guard (try? await bs.upload(parentId: parent.id, uploadname: "dirid.c9r", target: diridFile)) != nil else {
            return false
        }
        await bs.list(fileId: parent.id)
        return true
    }
    
    public override func makeFolder(parentId: String, parentPath: String, newname: String) async -> String? {
        os_log("%{public}@", log: log, type: .debug, "makeFolder(\(String(describing: type(of: self))):\(storageName ?? "") \(parentId)(\(parentPath)) \(newname)")
        
        guard let s = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        
        let parentDirId = parentId == "" ? "" : parentId.components(separatedBy: "/").last!
        guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
        
        guard var encFilename = encryptFilename(cleartextName: newname, dirId: parentDirId) else { return nil }
        encFilename += normal_ext
        
        let newDirId = UUID().uuidString.lowercased()
        guard let dirIdHash = resolveDirectory(dirId: newDirId) else { return nil }
        guard let newCreateDirItem = await makeParentStorage(path: [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30))]), let newCreateDirItemId = newCreateDirItem.id else { return nil }
        
        let target = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        do { try newDirId.write(to: target, atomically: true, encoding: .utf8) } catch { return nil }
        
        guard let diridFile = processFile(target: target) else { return nil }
        guard (try? await s.upload(parentId: newCreateDirItemId, uploadname: "dirid.c9r", target: diridFile)) != nil else { return nil }
        
        var targetDeflatedName: String
        var uploadedDirItem: RemoteDataDTO?
        
        if encFilename.count > shorteningThreshold {
            let target2 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
            do { try encFilename.write(to: target2, atomically: true, encoding: .utf8) } catch { return nil }
            guard let deflatedName = deflate(longFileName: encFilename) else { return nil }
            guard let dirItem = await makeParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflatedName]), let dirItemId = dirItem.id else { return nil }
            
            guard (try? await s.upload(parentId: dirItemId, uploadname: "dir.c9r", target: target)) != nil else { return nil }
            guard (try? await s.upload(parentId: dirItemId, uploadname: "name.c9s", target: target2)) != nil else { return nil }
            
            targetDeflatedName = "\(dirItem.name ?? "")/\(newDirId)"
            uploadedDirItem = dirItem
        } else {
            guard let dirItem = await makeParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), encFilename]), let dirItemId = dirItem.id else { return nil }
            guard (try? await s.upload(parentId: dirItemId, uploadname: "dir.c9r", target: target)) != nil else { return nil }
            
            targetDeflatedName = "\(dirItem.name ?? "")/\(newDirId)"
            uploadedDirItem = dirItem
        }
        guard let uploadedDirItem else {
            return nil
        }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        let baseStrage = baseRootStorage
        return await viewContext.perform {
            let newid = "\(parentDirId)/\(targetDeflatedName)"
            
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", newid, storage)
            fetchRequest.fetchLimit = 1
            let existing = (try? viewContext.fetch(fetchRequest))?.first
            
            Cryptomator.storeItem(parentId: parentId, item: uploadedDirItem, name: newname, isFolder: true, dirId: parentDirId, deflatedName: targetDeflatedName, path: parentPath + "/" + newname, storage: storage, baseStorage: baseStrage, existingItem: existing, context: viewContext)
            
            try? viewContext.save()
            return newid
        }
    }
    
    override func deleteItem(fileId: String) async -> Bool {
        guard fileId != "" else { return false }
        
        os_log("%{public}@", log: log, type: .debug, "deleteItem(\(String(describing: type(of: self))):\(storageName ?? "") \(fileId)")
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return false }
        
        let array = fileId.components(separatedBy: "/")
        let parentDirId = array[0]
        let deflateId = array[1]
        
        guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return false }
        
        let items = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30))])
        guard let item = items.first(where: { $0.name == deflateId }), let itemId = item.id else { return false }
        
        if array.count == 3, let folderDirId = array.last {
            // a folder: delete its contents first, subfolders included (deepest first), then its entry.
            // When a part fails the entry stays, so deleting it again finishes the rest.
            let done = await Cryptomator.$listSession.withValue(ListSession()) {
                await deleteCiphertextDirectory(dirId: folderDirId, visited: [], bs: bs)
            }
            guard done else { return false }
        }
        
        guard await bs.delete(fileId: itemId) else { return false }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        var targetObjectID: NSManagedObjectID? = nil
        
        await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            targetObjectID = (try? viewContext.fetch(fetchRequest))?.first?.objectID
        }
        
        await viewContext.perform {
            if let objID = targetObjectID, let existing = try? viewContext.existingObject(with: objID) as? RemoteData {
                Cryptomator.cascadeDelete(item: existing, in: viewContext)
            }
            try? viewContext.save()
        }
        
        return true
    }
    
    // Delete the ciphertext directory of a folder, after those of all its subfolders (deepest first),
    // as the official apps do: each folder's contents live in their own directory (d/XX/YYYY...),
    // so deleting only the top one would leave the data of nested folders in the vault, unreachable.
    // Returns false when a part could not be deleted; the caller then keeps the folder entry.
    private func deleteCiphertextDirectory(dirId: String, visited: Set<String>, bs: RemoteStorageBase) async -> Bool {
        // a folder referring back to one of its parents: stop instead of looping
        guard !visited.contains(dirId) else { return false }
        let visited = visited.union([dirId])
        guard let dirIdHash = resolveDirectory(dirId: dirId) else { return false }
        let dirPath = [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30))]
        guard let dirItem = await findParentStorage(path: ArraySlice(dirPath), expand: false).first, let dirItemId = dirItem.id else {
            // nothing there: already deleted
            return true
        }

        for item in await findParentStorage(path: ArraySlice(dirPath)) {
            // a subfolder is a folder "<name>.c9r" (or a long name "<hash>.c9s") holding dir.c9r;
            // files (and long-named files holding contents.c9r) go away with this directory
            guard item.folder, let name = item.name, name.hasSuffix(normal_ext) || name.hasSuffix(shortened_ext) else { continue }
            let subitems = await findParentStorage(path: ArraySlice(dirPath + [name]))
            guard let dirFile = subitems.first(where: { $0.name == "dir.c9r" }), let dirFileId = dirFile.id else { continue }
            guard let data = try? await bs.read(fileId: dirFileId), let subDirId = String(bytes: data, encoding: .utf8) else { return false }
            guard await deleteCiphertextDirectory(dirId: subDirId, visited: visited, bs: bs) else { return false }
        }
        return await bs.delete(fileId: dirItemId)
    }
    
    // Replace the name.c9s of a long-name folder. The new one is uploaded first and the old one deleted after,
    // so the folder is never left without its name. Storages that overwrite a file of the same name give it
    // the same id (kept); others (Google Drive) keep both files, and the old one could be read instead.
    private func replaceNameFile(folderId: String, encFilename: String, bs: RemoteStorageBase) async -> Bool {
        await bs.list(fileId: folderId)
        let oldIds = await CloudFactory.shared.data.listData(storage: baseRootStorage, parentID: folderId)
            .filter { $0.name == "name.c9s" }
            .compactMap(\.id)
        let target = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        do { try encFilename.write(to: target, atomically: true, encoding: .utf8) } catch { return false }
        guard let newId = try? await bs.upload(parentId: folderId, uploadname: "name.c9s", target: target) else { return false }
        for oldId in oldIds where oldId != newId {
            guard await bs.delete(fileId: oldId) else { return false }
        }
        return true
    }
    
    override func renameItem(fileId: String, newname: String) async -> String? {
        let newname = newname.precomposedStringWithCanonicalMapping
        guard fileId != "" else { return nil }
        
        os_log("%{public}@", log: log, type: .debug, "renameItem(\(String(describing: type(of: self))):\(storageName ?? "") \(fileId)->\(newname)")
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        
        let array = fileId.components(separatedBy: "/")
        let parentDirId = array[0]
        let deflateId = array[1]
        
        guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
        guard let parentBaseitem = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30))], expand: false).first, let parentBaseitemId = parentBaseitem.id else { return nil }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        let baseStorage = baseRootStorage
        var targetObjectID: NSManagedObjectID? = nil
        var parentId: String? = nil
        var oldItemProps: (cdate: Date?, mdate: Date?, size: Int64, folder: Bool, path: String?)? = nil
        
        await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            if let item = (try? viewContext.fetch(fetchRequest))?.first {
                targetObjectID = item.objectID
                parentId = item.parent
                oldItemProps = (item.cdate, item.mdate, item.size, item.folder, item.path)
            }
        }
        guard let c = oldItemProps else { return nil }
        
        var parentPath = ""
        if let pId = parentId, pId != "" {
            parentPath = await getParentPath(parentId: pId) ?? ""
        }
        
        guard var encFilename = encryptFilename(cleartextName: newname, dirId: parentDirId) else { return nil }
        encFilename += normal_ext
        
        guard let currentBaseItem = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId], expand: false).first, let currentBaseItemId = currentBaseItem.id else { return nil }
        
        var retId: String
        if encFilename.count > shorteningThreshold {
            guard let deflatedName = deflate(longFileName: encFilename) else { return nil }
            if deflateId.hasSuffix(normal_ext) {
                let target2 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
                do { try encFilename.write(to: target2, atomically: true, encoding: .utf8) } catch { return nil }
                if c.folder {
                    guard (try? await bs.upload(parentId: currentBaseItemId, uploadname: "name.c9s", target: target2)) != nil else { return nil }
                    guard await bs.rename(fileId: currentBaseItemId, newname: deflatedName) != nil else { return nil }
                    retId = "\(parentDirId)/\(deflatedName)/\(array[2])"
                } else {
                    guard let dirItem = await makeParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflatedName]), let dirItemId = dirItem.id else { return nil }
                    guard (try? await bs.upload(parentId: dirItemId, uploadname: "name.c9s", target: target2)) != nil else { return nil }
                    guard let renameId = await bs.rename(fileId: currentBaseItemId, newname: "contents.c9r") else { return nil }
                    await bs.list(fileId: parentBaseitemId)
                    guard await bs.move(fileId: renameId, fromParent: parentBaseitemId, toParent: dirItemId) != nil else { return nil }
                    retId = "\(parentDirId)/\(deflatedName)"
                }
            } else {
                guard await replaceNameFile(folderId: currentBaseItemId, encFilename: encFilename, bs: bs) else { return nil }
                guard await bs.rename(fileId: currentBaseItemId, newname: deflatedName) != nil else { return nil }
                retId = array.count == 3 ? "\(parentDirId)/\(deflatedName)/\(array[2])" : "\(parentDirId)/\(deflatedName)"
            }
        } else {
            if deflateId.hasSuffix(normal_ext) {
                guard await bs.rename(fileId: currentBaseItemId, newname: encFilename) != nil else { return nil }
                retId = array.count == 3 ? "\(parentDirId)/\(encFilename)/\(array[2])" : "\(parentDirId)/\(encFilename)"
            } else {
                if c.folder {
                    let nameItem = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId, "name.c9s"], expand: false).first
                    // rename first: a "<hash>.c9s" folder without its name.c9s could not be listed
                    guard await bs.rename(fileId: currentBaseItemId, newname: encFilename) != nil else { return nil }
                    if let nameItemId = nameItem?.id {
                        // not read in a "<name>.c9r" folder: if it cannot be deleted it is only left over
                        _ = await bs.delete(fileId: nameItemId)
                    }
                    retId = "\(parentDirId)/\(encFilename)/\(array[2])"
                } else {
                    if let nameItem = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId, "name.c9s"], expand: false).first, let nameItemId = nameItem.id {
                        guard await bs.delete(fileId: nameItemId) else { return nil }
                    }
                    guard let contentItem = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId, "contents.c9r"], expand: false).first, let contentItemId = contentItem.id else { return nil }
                    guard let renameId = await bs.rename(fileId: contentItemId, newname: encFilename) else { return nil }
                    await bs.list(fileId: currentBaseItemId)
                    guard await bs.move(fileId: renameId, fromParent: currentBaseItemId, toParent: parentBaseitemId) != nil else { return nil }
                    // the "<hash>.c9s" folder is empty now; if it cannot be deleted it is only left over (not listed)
                    _ = await bs.delete(fileId: currentBaseItemId)
                    retId = "\(parentDirId)/\(encFilename)"
                }
            }
        }
        
        await viewContext.perform {
            if let objID = targetObjectID, let existing = try? viewContext.existingObject(with: objID) as? RemoteData {
                Cryptomator.cascadeDelete(item: existing, in: viewContext)
            }
            
            let newitem = RemoteData(context: viewContext)
            newitem.storage = storage
            newitem.id = retId
            newitem.name = newname
            let comp = newname.components(separatedBy: ".")
            newitem.ext = comp.count > 1 ? comp.last!.lowercased() : ""
            newitem.cdate = c.cdate
            newitem.mdate = c.mdate
            newitem.folder = c.folder
            newitem.size = c.size
            newitem.parent = parentId
            
            newitem.baseStorage = baseStorage
            newitem.baseId = currentBaseItem.id
            
            newitem.path = "\(parentPath)/\(newname)"
            try? viewContext.save()
        }
        return retId
    }
    
    override func changeTime(fileId: String, newdate: Date) async -> String? {
        guard fileId != "" else { return nil }
        
        os_log("%{public}@", log: log, type: .debug, "changeTime(\(String(describing: type(of: self))):\(storageName ?? "") \(fileId)->\(newdate)")
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        
        let array = fileId.components(separatedBy: "/")
        let parentDirId = array[0]
        let deflateId = array[1]
        
        let newBaseId: String
        if array.count == 3 {
            let targetDirId = array[2]
            guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
            guard let item1 = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId], expand: false).first, let item1Id = item1.id else { return nil }
            newBaseId = item1Id
            guard let targetDirIdHash = resolveDirectory(dirId: targetDirId) else { return nil }
            guard let item = await findParentStorage(path: [DATA_DIR_NAME, String(targetDirIdHash.prefix(2)), String(targetDirIdHash.suffix(30))], expand: false).first, let itemId = item.id else { return nil }
            guard await bs.changeTime(fileId: itemId, newdate: newdate) != nil else { return nil }
        } else if deflateId.hasSuffix(normal_ext) {
            guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
            guard let item = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId], expand: false).first, let itemId = item.id else { return nil }
            guard let id = await bs.changeTime(fileId: itemId, newdate: newdate) else { return nil }
            newBaseId = id
        } else {
            guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
            guard let item1 = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId], expand: false).first, let item1Id = item1.id else { return nil }
            newBaseId = item1Id
            guard let item = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId, "contents.c9r"], expand: false).first, let itemId = item.id else { return nil }
            guard await bs.changeTime(fileId: itemId, newdate: newdate) != nil else { return nil }
        }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        let baseStorage = baseRootStorage
        var targetObjectID: NSManagedObjectID? = nil
        
        await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            targetObjectID = (try? viewContext.fetch(fetchRequest))?.first?.objectID
        }
        
        await viewContext.perform {
            var newcdate: Date? = nil
            var newmdate: Date? = nil
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", newBaseId, baseStorage)
            fetchRequest.fetchLimit = 1
            if let results = try? viewContext.fetch(fetchRequest), let baseItem = results.first {
                newcdate = baseItem.cdate
                newmdate = baseItem.mdate
            }
            
            if let objID = targetObjectID, let pitem = try? viewContext.existingObject(with: objID) as? RemoteData {
                pitem.cdate = newcdate ?? newdate
                pitem.mdate = newmdate ?? newdate
                pitem.baseId = newBaseId
                try? viewContext.save()
            }
        }
        return fileId
    }
    
    func getOrgName(fileId: String) async -> String? {
        var orgname: String? = nil
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        return await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            if let results = try? viewContext.fetch(fetchRequest) {
                if let item = results.first {
                    orgname = item.name
                }
            }
            return orgname
        }
    }
    
    override func moveItem(fileId: String, fromParentId: String, toParentId: String) async -> String? {
        guard fileId != "" else { return nil }
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        guard let orgname = await getOrgName(fileId: fileId) else { return nil }
        guard fromParentId != toParentId else { return nil }
        
        var toParentPath: String
        if toParentId != "" {
            guard let p = await getParentPath(parentId: toParentId) else { return nil }
            toParentPath = p
        } else {
            toParentPath = "\(storageName ?? ""):"
        }
        
        os_log("%{public}@", log: log, type: .debug, "moveItem(\(String(describing: type(of: self))):\(storageName ?? "") \(fileId) \(fromParentId)->\(toParentId)")
        
        let array = fileId.components(separatedBy: "/")
        let parentDirId = array[0]
        let deflateId = array[1]
        
        let toParentDirId = toParentId == "" ? "" : toParentId.components(separatedBy: "/")[2]
        guard let parentIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
        guard let toParentIdHash = resolveDirectory(dirId: toParentDirId) else { return nil }
        
        guard let toItem = await findParentStorage(path: [DATA_DIR_NAME, String(toParentIdHash.prefix(2)), String(toParentIdHash.suffix(30))], expand: false).first, let toItemId = toItem.id else { return nil }
        guard let item = await findParentStorage(path: [DATA_DIR_NAME, String(parentIdHash.prefix(2)), String(parentIdHash.suffix(30)), deflateId], expand: false).first, let itemId = item.id else { return nil }
        
        guard let newBaseId = await bs.move(fileId: itemId, fromParent: item.parent ?? "", toParent: toItemId) else { return nil }
        await bs.list(fileId: toItemId)
        
        guard var encFilename = encryptFilename(cleartextName: orgname, dirId: toParentDirId) else { return nil }
        encFilename += normal_ext
        
        let newid: String
        if encFilename.count > shorteningThreshold {
            // a long name stays long (the encrypted length depends only on the name): the moved item is a
            // "<hash>.c9s" folder whose name.c9s holds the name encrypted for the old folder
            guard let deflatedName = deflate(longFileName: encFilename) else { return nil }
            guard let newRenamedId = await bs.rename(fileId: newBaseId, newname: deflatedName) else { return nil }
            await bs.list(fileId: toItemId)
            guard await replaceNameFile(folderId: newRenamedId, encFilename: encFilename, bs: bs) else { return nil }
            newid = array.count == 3 ? "\(toParentDirId)/\(deflatedName)/\(array[2])" : "\(toParentDirId)/\(deflatedName)"
        } else {
            guard await bs.rename(fileId: newBaseId, newname: encFilename) != nil else { return nil }
            await bs.list(fileId: toItemId)
            newid = array.count == 3 ? "\(toParentDirId)/\(encFilename)/\(array[2])" : "\(toParentDirId)/\(encFilename)"
        }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        let baseStorage = baseRootStorage
        var targetObjectID: NSManagedObjectID? = nil
        var oldItemProps: (cdate: Date?, mdate: Date?, size: Int64, folder: Bool)? = nil
        
        await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storage)
            fetchRequest.fetchLimit = 1
            if let item = (try? viewContext.fetch(fetchRequest))?.first {
                targetObjectID = item.objectID
                oldItemProps = (item.cdate, item.mdate, item.size, item.folder)
            }
        }
        guard let props = oldItemProps else { return nil }
        
        return await viewContext.perform {
            if let objID = targetObjectID, let existing = try? viewContext.existingObject(with: objID) as? RemoteData {
                Cryptomator.cascadeDelete(item: existing, in: viewContext)
            }
            
            let newItem = RemoteData(context: viewContext)
            newItem.storage = storage
            newItem.id = newid
            newItem.name = orgname
            
            let comp = orgname.components(separatedBy: ".")
            newItem.ext = comp.count > 1 ? comp.last!.lowercased() : ""
            
            newItem.cdate = props.cdate
            newItem.mdate = props.mdate
            newItem.folder = props.folder
            newItem.size = props.size
            newItem.parent = toParentId
            
            newItem.baseStorage = baseStorage
            newItem.baseId = newBaseId
            
            newItem.path = "\(toParentPath)/\(orgname)"
            
            try? viewContext.save()
            return newid
        }
    }
    
    override func uploadFile(parentId: String, uploadname: String, target: URL, progress: ((Int64, Int64) async throws -> Void)? = nil) async throws -> String? {
        defer {
            try? FileManager.default.removeItem(at: target)
        }
        
        let uploadname = uploadname.precomposedStringWithCanonicalMapping
        os_log("%{public}@", log: log, type: .debug, "uploadFile(\(String(describing: type(of: self))):\(storageName ?? "") \(uploadname)->\(parentId) \(target)")
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        let parentPath = await getParentPath(parentId: parentId) ?? ""
        
        let parentDirId = parentId == "" ? "" : parentId.components(separatedBy: "/")[2]
        guard let parentDirIdHash = resolveDirectory(dirId: parentDirId) else { return nil }
        
        guard var encFilename = encryptFilename(cleartextName: uploadname, dirId: parentDirId) else { return nil }
        encFilename += normal_ext
        
        guard let crypttarget = processFile(target: target) else { return nil }
        
        var targetDeflatedName: String
        var uploadedContentId: String?
        
        if encFilename.count > shorteningThreshold {
            let target2 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
            do { try encFilename.write(to: target2, atomically: true, encoding: .utf8) } catch { return nil }
            guard let deflatedName = deflate(longFileName: encFilename) else { return nil }
            
            guard let dirItem = await makeParentStorage(path: [DATA_DIR_NAME, String(parentDirIdHash.prefix(2)), String(parentDirIdHash.suffix(30)), deflatedName]), let dirItemId = dirItem.id else { return nil }
            guard (try? await bs.upload(parentId: dirItemId, uploadname: "name.c9s", target: target2)) != nil else { return nil }
            
            guard let newContentId = try? await bs.upload(parentId: dirItemId, uploadname: "contents.c9r", target: crypttarget, progress: progress) else { return nil }
            // the item is the shortened folder "<hash>.c9s", as the listing names it
            targetDeflatedName = deflatedName
            uploadedContentId = newContentId
        } else {
            guard let item = await findParentStorage(path: [DATA_DIR_NAME, String(parentDirIdHash.prefix(2)), String(parentDirIdHash.suffix(30))], expand: false).first, let itemId = item.id else { return nil }
            guard let newBaseId = try? await bs.upload(parentId: itemId, uploadname: encFilename, target: crypttarget, progress: progress) else { return nil }
            targetDeflatedName = encFilename
            uploadedContentId = newBaseId
        }
        
        guard let newBaseId = uploadedContentId else { return nil }
        
        let viewContext = CloudFactory.shared.data.backgroundContext
        let storage = storageName ?? ""
        let baseStorage = baseRootStorage
        
        return await viewContext.perform {
            let fetchRequest = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            fetchRequest.predicate = NSPredicate(format: "id == %@ && storage == %@", newBaseId, baseStorage)
            fetchRequest.fetchLimit = 1
            if let results = try? viewContext.fetch(fetchRequest), let item = results.first {
                let newid = "\(parentDirId)/\(targetDeflatedName)"
                
                let existingFetch = NSFetchRequest<RemoteData>(entityName: "RemoteData")
                existingFetch.predicate = NSPredicate(format: "id == %@ && storage == %@", newid, storage)
                existingFetch.fetchLimit = 1
                let existing = (try? viewContext.fetch(existingFetch))?.first
                
                let itemDTO = RemoteDataDTO(cdate: item.cdate, ext: item.ext, folder: item.folder, hashstr: item.hashstr, id: item.id, mdate: item.mdate, name: item.name, parent: item.parent, parentDate: item.parentDate, path: item.path, size: item.size, storage: item.storage, subend: item.subend, subid: item.subid, subinfo: item.subinfo, substart: item.substart, baseStorage: baseStorage, baseId: newBaseId)
                
                Cryptomator.storeItem(parentId: parentId, item: itemDTO, name: uploadname, isFolder: false, dirId: parentDirId, deflatedName: targetDeflatedName, path: parentPath + "/" + uploadname, storage: storage, baseStorage: baseStorage, existingItem: existing, context: viewContext)
                
                try? viewContext.save()
                return newid
            }
            return nil
        }
    }
    
    override func processFile(target: URL) -> URL? {
        let crypttarget = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID.init().uuidString)
        
        guard let input = InputStream(url: target) else {
            return nil
        }
        input.open()
        defer {
            input.close()
        }
        guard let output = OutputStream(url: crypttarget, append: false) else {
            return nil
        }
        output.open()
        defer {
            output.close()
        }
        
        let cipher = CryptomatorCryptor(encryptionMasterKey: encryptionMasterKey, macMasterKey: macMasterKey)
        // header
        guard let header = cipher.createHeader() else {
            return nil
        }
        guard header.count == output.write(header, maxLength: header.count) else {
            return nil
        }
        
        var buffer = [UInt8](repeating: 0, count: CryptomatorCryptor.payloadSize)
        var chunkNo: UInt64 = 0
        var len = 0
        repeat {
            len = input.readFully(&buffer, maxLength: buffer.count)
            if len < 0 {
                print(input.streamError ?? "")
                return nil
            }
            if len == 0 {
                break
            }
            
            guard let crypted = cipher.encryptChunk(chunk: Data(bytes: &buffer, count: len), chunkId: chunkNo) else {
                return nil
            }
            var outbuf = [UInt8](crypted)
            guard outbuf.count == output.write(&outbuf, maxLength: outbuf.count) else {
                return nil
            }
            
            chunkNo += 1
        } while len == CryptomatorCryptor.payloadSize

        return crypttarget
    }
    
    override func readFile(fileId: String, start: Int64?, length: Int64?) async throws -> Data? {
        os_log("%{public}@", log: log, type: .debug, "readFile(cryptomator:\(storageName ?? "")) \(fileId)")
        
        guard let bs = await CloudFactory.shared.storageList.get(baseRootStorage) as? RemoteStorageBase else { return nil }
        let array = fileId.components(separatedBy: "/")
        let dirId = array[0]
        let deflateId = array[1]

        if deflateId == "" {
            return nil
        }

        guard let dirIdHash = resolveDirectory(dirId: dirId) else {
            return nil
        }

        let items = await findParentStorage(path: [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30))])
        for item in items {
            if item.name == deflateId {
                if item.folder {
                    let subItems = await findParentStorage(path: [DATA_DIR_NAME, String(dirIdHash.prefix(2)), String(dirIdHash.suffix(30)), deflateId])
                    if let contentItem = subItems.first(where: { $0.name == "contents.c9r" }), let contentItemId = contentItem.id {
                        return try await bs.read(fileId: contentItemId, start: start, length: length)
                    }
                } else {
                    if let itemId = item.id {
                        return try await bs.read(fileId: itemId, start: start, length: length)
                    }
                }
            }
        }
        return nil
    }
    
    override func ConvertDecryptSize(size: Int64) -> Int64 {
        return Cryptomator.CalcDecryptedSize(crypt_size: size)
    }
    
    override func ConvertEncryptSize(size: Int64) -> Int64 {
        return Cryptomator.CalcEncryptedSize(org_size: size)
    }

    class func CalcEncryptedSize(org_size: Int64) -> Int64 {
        if org_size < 0 {
            return 0
        }
        let cleartextChunkSize = Int64(CryptomatorCryptor.payloadSize)
        let ciphertextChunkSize = Int64(CryptomatorCryptor.chunkSize)
        let overheadPerChunk = ciphertextChunkSize - cleartextChunkSize
        let numFullChunks = org_size / cleartextChunkSize // floor by int-truncation
        let additionalCleartextBytes = org_size % cleartextChunkSize
        let additionalCiphertextBytes = (additionalCleartextBytes == 0) ? 0 : additionalCleartextBytes + overheadPerChunk;
        guard additionalCiphertextBytes >= 0 else {
            return 0
        }
        return ciphertextChunkSize * numFullChunks + additionalCiphertextBytes + Int64(CryptomatorCryptor.headerSize)
    }
    
    class func CalcDecryptedSize(crypt_size: Int64) -> Int64 {
        if crypt_size <= 0 {
            return 0
        }
        let size = crypt_size - Int64(CryptomatorCryptor.headerSize)
        if size < 0 {
            return 0
        }
        let cleartextChunkSize = Int64(CryptomatorCryptor.payloadSize)
        let ciphertextChunkSize = Int64(CryptomatorCryptor.chunkSize)
        let overheadPerChunk = ciphertextChunkSize - cleartextChunkSize
        let numFullChunks = size / ciphertextChunkSize // floor by int-truncation
        let additionalCiphertextBytes = size % ciphertextChunkSize
        if (additionalCiphertextBytes > 0 && additionalCiphertextBytes <= overheadPerChunk) {
            return 0
        }
        let additionalCleartextBytes = (additionalCiphertextBytes == 0) ? 0 : additionalCiphertextBytes - overheadPerChunk
        guard additionalCleartextBytes >= 0 else {
            return 0
        }
        return cleartextChunkSize * numFullChunks + additionalCleartextBytes;
    }
}

public class CryptomatorRemoteItem: RemoteItem {
    let remoteStorage: Cryptomator
    
    override init?(storage: String, id: String) async {
        guard let s = await CloudFactory.shared.storageList.get(storage) as? Cryptomator else {
            return nil
        }
        remoteStorage = s
        await super.init(storage: storage, id: id)
    }
    
    public override func open() async -> RemoteStream {
        return await RemoteCryptomatorStream(remote: self)
    }
}

class CryptomatorCryptor {
    static let nonceLen = 12
    static let payloadSize = 32 * 1024
    static let tagLen = 16
    static let chunkSize = CryptomatorCryptor.nonceLen + CryptomatorCryptor.payloadSize + CryptomatorCryptor.tagLen
    
    static let headerPayloadSize = 40
    static let contentKeyLen = 32
    static let contentKeyOffset = 8
    static let headerSize = CryptomatorCryptor.nonceLen + CryptomatorCryptor.headerPayloadSize + CryptomatorCryptor.tagLen

    let encryptionMasterKey: [UInt8]
    let macMasterKey: [UInt8]

    var headerNonce = [UInt8]()
    var contentKey = [UInt8]()

    init(encryptionMasterKey: [UInt8], macMasterKey: [UInt8]) {
        self.encryptionMasterKey = encryptionMasterKey
        self.macMasterKey = macMasterKey
    }
    
    func createHeader() -> [UInt8]? {
        // generate key
        headerNonce = [UInt8](repeating: 0, count: CryptomatorCryptor.nonceLen)
        guard SecRandomCopyBytes(kSecRandomDefault, headerNonce.count, &headerNonce) == errSecSuccess else {
            return nil
        }
        contentKey = [UInt8](repeating: 0, count: CryptomatorCryptor.contentKeyLen)
        guard SecRandomCopyBytes(kSecRandomDefault, contentKey.count, &contentKey) == errSecSuccess else {
            return nil
        }

        // not use now, set all 1
        let header_filesize_1 = [UInt8](repeating: 0xFF, count: CryptomatorCryptor.contentKeyOffset)
                
        // payload
        var payloadCleartext = [UInt8](repeating: 0, count: CryptomatorCryptor.headerPayloadSize)
        payloadCleartext[0..<header_filesize_1.count] = header_filesize_1[0...]
        payloadCleartext[header_filesize_1.count..<(header_filesize_1.count + contentKey.count)] = contentKey[0...]

        // encrypt payload
        guard let header = try? encryptHeader(payloadCleartext, key: encryptionMasterKey, nonce: headerNonce) else {
            print("header payload encryption error")
            return nil
        }
        return header
    }
    
    func encryptChunk(chunk: Data, chunkId: UInt64) -> [UInt8]? {
        // nonce
        var chunkNonce = [UInt8](repeating: 0, count: CryptomatorCryptor.nonceLen)
        guard SecRandomCopyBytes(kSecRandomDefault, chunkNonce.count, &chunkNonce) == errSecSuccess else {
            return nil
        }
        if let data = try? encryptChunk([UInt8](chunk), chunkNumber: chunkId, chunkNonce: chunkNonce, fileKey: contentKey, headerNonce: headerNonce) {
            return data
        }
        return nil
    }
    
    func decryptHeader(header: Data) -> Bool {
        guard header.count == CryptomatorCryptor.headerSize else {
            print("error on header size check")
            return false
        }
        let nonce = [UInt8](header.prefix(CryptomatorCryptor.nonceLen))
        guard let cleartext = try? decryptHeader([UInt8](header), key: encryptionMasterKey) else {
            return false
        }
        headerNonce = nonce
        contentKey = [UInt8](cleartext.dropFirst(CryptomatorCryptor.contentKeyOffset))
        return true
    }

    func decryptChunk(chunk: Data, chunkId: UInt64) -> Data? {
        if let data = try? decryptChunk([UInt8](chunk), chunkNumber: chunkId, fileKey: contentKey, headerNonce: headerNonce) {
            return Data(data)
        }
        return nil
    }

    func encryptHeader(_ header: [UInt8], key: [UInt8], nonce: [UInt8]) throws -> [UInt8] {
        return try encrypt(header, key: key, nonce: nonce, ad: [])
    }

    func decryptHeader(_ header: [UInt8], key: [UInt8]) throws -> [UInt8] {
        return try decrypt(header, key: key, ad: [])
    }

    func encryptChunk(_ chunk: [UInt8], chunkNumber: UInt64, chunkNonce: [UInt8], fileKey: [UInt8], headerNonce: [UInt8]) throws -> [UInt8] {
        let ad = ad(chunkNumber: chunkNumber, headerNonce: headerNonce)
        return try encrypt(chunk, key: fileKey, nonce: chunkNonce, ad: ad)
    }

    func decryptChunk(_ chunk: [UInt8], chunkNumber: UInt64, fileKey: [UInt8], headerNonce: [UInt8]) throws -> [UInt8] {
        let ad = ad(chunkNumber: chunkNumber, headerNonce: headerNonce)
        return try decrypt(chunk, key: fileKey, ad: ad)
    }

    func ad(chunkNumber: UInt64, headerNonce: [UInt8]) -> [UInt8] {
        return chunkNumber.bigEndian.byteArray() + headerNonce
    }

    func encrypt(_ chunk: [UInt8], key keyBytes: [UInt8], nonce nonceBytes: [UInt8], ad: [UInt8]) throws -> [UInt8] {
        let key = SymmetricKey(data: keyBytes)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let encrypted = try AES.GCM.seal(chunk, using: key, nonce: nonce, authenticating: ad)

        return [UInt8](encrypted.nonce + encrypted.ciphertext + encrypted.tag)
    }

    func decrypt(_ chunk: [UInt8], key keyBytes: [UInt8], ad: [UInt8]) throws -> [UInt8] {
        assert(chunk.count >= CryptomatorCryptor.nonceLen + CryptomatorCryptor.tagLen, "ciphertext chunk must at least contain nonce + tag")

        let key = SymmetricKey(data: keyBytes)
        let encrypted = try AES.GCM.SealedBox(combined: chunk)
        let decrypted = try AES.GCM.open(encrypted, using: key, authenticating: ad)

        return [UInt8](decrypted)
    }
}

public class RemoteCryptomatorStream: SlotStream {
    let remote: CryptomatorRemoteItem
    let OrignalLength: Int64
    let CryptedLength: Int64
    
    let cipher: CryptomatorCryptor
    
    init(remote: CryptomatorRemoteItem) async {
        self.remote = remote
        OrignalLength = remote.size
        CryptedLength = Cryptomator.CalcEncryptedSize(org_size: OrignalLength)
        cipher = CryptomatorCryptor(encryptionMasterKey: remote.remoteStorage.encryptionMasterKey, macMasterKey: remote.remoteStorage.macMasterKey)
        await super.init(size: OrignalLength)
    }
    
    override func cancelInternal() async {
        await remote.cancel()
    }
    
    override func fillHeader() async {
        guard let data = try? await remote.read(start: 0, length: Int64(CryptomatorCryptor.headerSize)) else {
            print("error on header null")
            await setError()
            await super.fillHeader()
            return
        }
        guard cipher.decryptHeader(header: data) else {
            await setError()
            await super.fillHeader()
            return
        }
        await super.fillHeader()
    }
    
    override func subFillBuffer(pos: ClosedRange<Int64>) async {
        guard await initialized.wait(timeout: .seconds(10)) == .success else {
            await setError()
            return
        }
        
        let chunksize = Int64(CryptomatorCryptor.chunkSize)
        let orgBlocksize = Int64(CryptomatorCryptor.payloadSize)
        let headersize = Int64(CryptomatorCryptor.headerSize)
        if await !buffer.dataAvailable(pos: pos) {
            guard pos.lowerBound >= 0 && pos.upperBound < size else {
                return
            }
            let len = min(size-1, pos.upperBound) - pos.lowerBound + 1
            let slot1 = pos.lowerBound / orgBlocksize
            let pos2 = slot1 * chunksize + headersize
            // the chunks holding the range (rounded up); the last chunk of the file is shorter, cut below
            var clen = (len + orgBlocksize - 1) / orgBlocksize * chunksize
            guard pos2 >= 0 && pos2 < CryptedLength else {
                return
            }
            if pos2 + clen > CryptedLength {
                clen = CryptedLength - pos2
            }
            guard clen >= 0 && clen < CryptedLength else {
                return
            }
            guard let data = try? await remote.read(start: pos2, length: clen) else {
                print("error on readFile")
                await setError()
                return
            }
            var slot = UInt64(slot1)
            var plainBlock = Data()
            
            let dataStart = data.startIndex
            for offset in stride(from: 0, to: data.count, by: Int(chunksize)) {
                let chunkStart = dataStart + offset
                let chunkEnd = dataStart + min(offset + Int(chunksize), data.count)
                
                let chunk = data[chunkStart..<chunkEnd]
                guard let plain = cipher.decryptChunk(chunk: chunk, chunkId: slot) else {
                    await setError()
                    return
                }
                plainBlock.append(plain)
                slot += 1
                guard !error else {
                    return
                }
            }
            await buffer.store(pos: pos.lowerBound, data: plainBlock)
        }
    }
}
