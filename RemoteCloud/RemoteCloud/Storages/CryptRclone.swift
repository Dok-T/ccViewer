//
//  CryptRclone.swift
//  RemoteCloud
//
//  Created by rei6 on 2019/03/15.
//  Copyright © 2019 lithium03. All rights reserved.
//

import Foundation
import CommonCrypto
import SwiftUI
import AuthenticationServices
internal import UniformTypeIdentifiers

struct PasswordRcloneView: View {
    let callback: (String, String, String, String, String) async -> Void
    let onDismiss: () -> Void
    @State var ok = false

    let filenameModes = ["standard", "obfuscation", "off"]
    let encodrdingModes = ["base32", "base64", "base32768"]

    @State var isPresented = false
    @State var isAlertPresented = false
    @State var isAlertPresented2 = false

    @State var confPassword = ""
    @State var box = Data()
    @State var crypt_config: [RcloneCryptRemote] = []
    
    @State var showPassword = false
    @State var showSalt = false

    @State var password = ""
    @State var passwordBitsStr = "128"
    @State var passwordBits = 128
    @State var salt = ""
    @State var saltBitsStr = "128"
    @State var saltBits = 128
    @State var filenameEncryption = "standard"
    @State var suffix = ".bin"
    @State var filenameEncodingMode = "base32"

    func processConf(url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            return
        }
        defer {
            url.stopAccessingSecurityScopedResource()
        }
        guard let confstr = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }
        if RcloneConfigFile.isEncrypted(confstr) {
            guard let box = RcloneConfigFile.encryptedBox(confstr) else {
                return
            }
            self.box = box
            isAlertPresented.toggle()
            return
        }
        processConfigFile(confstr)
    }

    func processConfigFile(_ text: String) {
        crypt_config = RcloneConfigFile.cryptRemotes(text)
        isAlertPresented2.toggle()
    }

    func apply(_ remote: RcloneCryptRemote) {
        isAlertPresented2 = false
        password = remote.pass
        salt = remote.salt
        filenameEncryption = remote.filenameEncryption
        suffix = remote.suffix
        filenameEncodingMode = remote.filenameEncoding
    }

    var body: some View {
        ZStack {
            Form {
                Text("CryptRclone configuration")
                Button("Load config from file") {
                    isPresented.toggle()
                }
                .buttonStyle(.borderedProminent)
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
                    HStack {
                        Text("Random bits")
                        TextField("", text: $passwordBitsStr)
                            .frame(maxWidth: 100)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                passwordBits = Int(passwordBitsStr) ?? passwordBits
                                if passwordBits < 64 {
                                    passwordBits = 64
                                }
                                if passwordBits > 1024 {
                                    passwordBits = 1024
                                }
                                passwordBitsStr = String(passwordBits)
                            }
                        Spacer()
                        Button("Random generate") {
                            passwordBits = Int(passwordBitsStr) ?? passwordBits
                            if passwordBits < 64 {
                                passwordBits = 64
                            }
                            if passwordBits > 1024 {
                                passwordBits = 1024
                            }
                            passwordBitsStr = String(passwordBits)

                            var count = passwordBits / 8
                            if passwordBits % 8 != 0 {
                                count += 1
                            }
                            var data = Data(count: count)
                            let status = data.withUnsafeMutableBytes { body in
                                SecRandomCopyBytes(kSecRandomDefault, count, body.baseAddress!)
                            }
                            if status == errSecSuccess {
                                password = data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Section("Password2") {
                    HStack {
                        if showSalt {
                            TextField("salt", text: $salt)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                        }
                        else {
                            SecureField("salt", text: $salt)
                        }
                        Button {
                            showSalt.toggle()
                        } label: {
                            if showSalt {
                                Image(systemName: "eye.slash")
                            }
                            else {
                                Image(systemName: "eye")
                                    .tint(.gray)

                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    HStack {
                        Text("Random bits")
                        TextField("", text: $saltBitsStr)
                            .frame(maxWidth: 100)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                saltBits = Int(saltBitsStr) ?? saltBits
                                if saltBits < 64 {
                                    saltBits = 64
                                }
                                if saltBits > 1024 {
                                    saltBits = 1024
                                }
                                saltBitsStr = String(saltBits)
                            }
                        Spacer()
                        Button("Random generate") {
                            saltBits = Int(saltBitsStr) ?? saltBits
                            if saltBits < 64 {
                                saltBits = 64
                            }
                            if saltBits > 1024 {
                                saltBits = 1024
                            }
                            saltBitsStr = String(saltBits)

                            var count = saltBits / 8
                            if saltBits % 8 != 0 {
                                count += 1
                            }
                            var data = Data(count: count)
                            let status = data.withUnsafeMutableBytes { body in
                                SecRandomCopyBytes(kSecRandomDefault, count, body.baseAddress!)
                            }
                            if status == errSecSuccess {
                                salt = data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Section("Encrypt filename") {
                    Picker("Filename encrypt mode", selection: $filenameEncryption) {
                        ForEach(filenameModes, id: \.self) { str in
                            Text(str)
                        }
                    }
                    HStack {
                        Text("Filename suffix")
                        Spacer()
                        TextField("suffix", text: $suffix)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .frame(maxWidth: 100)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                    }
                    .disabled(filenameEncryption != "off")
                    Picker("Filename encoding", selection: $filenameEncodingMode) {
                        ForEach(encodrdingModes, id: \.self) { str in
                            Text(str)
                        }
                    }
                    .disabled(filenameEncryption != "standard")
                }
                Button("Select root folder") {
                    ok = true
                    Task {
                        await callback(password, salt, filenameEncryption, suffix, filenameEncodingMode)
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
        .alert("Encrypt config file", isPresented: $isAlertPresented) {
            SecureField("password", text: $confPassword)

            Button("Cancel", role: .cancel) {
                isAlertPresented = false
            }
            Button("OK") {
                isAlertPresented = false
                Task {
                    await Task.yield()
                    guard let plain = RcloneConfigFile.decrypt(box: box, configPassword: confPassword) else {
                        return
                    }
                    processConfigFile(plain)
                }
            }
        }
        .alert("Encrypt config file", isPresented: $isAlertPresented2) {
            ForEach(crypt_config, id: \.name) { remote in
                Button(remote.name) {
                    apply(remote)
                }
            }
            Button("Cancel", role: .cancel) {
                isAlertPresented2 = false
            }
        }
        .fileImporter(isPresented: $isPresented, allowedContentTypes: [UTType(filenameExtension: "conf")!]) { result in
            switch result {
            case .success(let url):
                processConf(url: url)
            case .failure(let error):
                print(error)
            }
        }
        .onDisappear {
            if ok { return }
            onDismiss()
        }
    }
}

/// A crypt remote read from an rclone.conf, its obscured secrets revealed.
public struct RcloneCryptRemote: Equatable, Sendable {
    public let name: String
    public let pass: String
    public let salt: String
    public let filenameEncryption: String
    public let suffix: String
    public let filenameEncoding: String
}

public enum RcloneConfigFile {
    public static func isEncrypted(_ text: String) -> Bool {
        text.components(separatedBy: .newlines).contains("RCLONE_ENCRYPT_V0:")
    }

    public static func encryptedBox(_ text: String) -> Data? {
        guard let base64 = text.components(separatedBy: .newlines).last(where: { !$0.isEmpty }),
              let box = Data(base64Encoded: base64), box.count >= 24+Secretbox.Overhead else {
            return nil
        }
        return box
    }

    public static func decrypt(box: Data, configPassword: String) -> String? {
        let data = Array("[\(configPassword)][rclone-config]".utf8)
        var configKey = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(data, CC_LONG(data.count), &configKey)

        let nonce = [UInt8](box.subdata(in: 0..<24))
        let key = Array(configKey[0..<32])
        guard let out = Secretbox.open(box: box.subdata(in: 24..<box.count), nonce: nonce, key: key) else {
            return nil
        }
        return String(bytes: out, encoding: .utf8)
    }

    /// The remotes of type crypt, by name. Missing options get rclone's defaults.
    public static func cryptRemotes(_ text: String) -> [RcloneCryptRemote] {
        var config = [String: [String: String]]()
        var aConfigName = ""
        guard let regex1 = try? NSRegularExpression(pattern: #"\[(.+)\]"#, options: []) else {
            return []
        }
        guard let regex2 = try? NSRegularExpression(pattern: #"(\S+)\s*=\s*(.*)"#, options: []) else {
            return []
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix(";") || line.hasPrefix("#") {
                continue
            }
            let targetStringRange = NSRange(location: 0, length: (line as NSString).length)
            if let match = regex1.firstMatch(in: line, options: [], range: targetStringRange) {
                aConfigName = (line as NSString).substring(with: match.range(at: 1))
                config[aConfigName] = [:]
                continue
            }
            if aConfigName != "", let match = regex2.firstMatch(in: line, options: [], range: targetStringRange) {
                config[aConfigName]?[(line as NSString).substring(with: match.range(at: 1))] = (line as NSString).substring(with: match.range(at: 2))
            }
        }
        return config.keys.sorted().compactMap { name in
            guard let items = config[name], items["type"] == "crypt" else { return nil }
            // rclone calls the mode "obfuscate"
            let mode = items["filename_encryption"].map { $0 == "obfuscate" ? "obfuscation" : $0 } ?? "standard"
            return RcloneCryptRemote(
                name: name,
                pass: reveal(ciphertext: items["password"] ?? "") ?? "",
                salt: reveal(ciphertext: items["password2"] ?? "") ?? "",
                filenameEncryption: mode,
                suffix: items["suffix"] ?? ".bin",
                filenameEncoding: items["filename_encoding"] ?? "base32")
        }
    }

    static func reveal(ciphertext: String) -> String? {
        let key: [UInt8] = [ 0x9c, 0x93, 0x5b, 0x48, 0x73, 0x0a, 0x55, 0x4d,
                             0x6b, 0xfd, 0x7c, 0x63, 0xc8, 0x86, 0xa9, 0x2b,
                             0xd3, 0x90, 0x19, 0x8e, 0xb8, 0x12, 0x8a, 0xfb,
                             0xf4, 0xde, 0x16, 0x2b, 0x8b, 0x95, 0xf6, 0x38,]
        var ciphertext_stdbase64 = ciphertext.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        switch ciphertext_stdbase64.count % 4 {
        case 1:
            return nil
        case 2:
            ciphertext_stdbase64.append(contentsOf: String(repeating: "=", count: 2))
        case 3:
            ciphertext_stdbase64.append(contentsOf: String(repeating: "=", count: 1))
        default:
            break
        }
        guard let cipher = Data(base64Encoded: ciphertext_stdbase64) else {
            return nil
        }
        guard cipher.count >= 16 else {
            return ciphertext
        }
        let buffer = cipher.subdata(in: 16..<cipher.count)
        let iv = cipher.subdata(in: 0..<16)
        guard let plain = try? AesCtr.compute(key: key, iv: [UInt8](iv), data: [UInt8](buffer)) else {
            return ciphertext
        }
        return String(bytes: plain, encoding: .utf8)
    }
}

public class CryptRclone: ChildStorage {
    
    public override func getStorageType() -> CloudStorages {
        return .CryptRclone
    }
    
    let nameCipherBlockSize = 16
    let fileMagic = "RCLONE\0\0".data(using: .ascii)!
    let fileMagicSize: Int64 = 8
    let fileNonceSize: Int64 = 24
    let fileHeaderSize: Int64 = 8 + 24
    let blockHeaderSize: Int64 = 16
    let blockDataSize: Int64 = 64 * 1024
    let chunkSize: Int64 = 16 + 64 * 1024
    let defaultSalt = Data.init([0xA8, 0x0D, 0xF4, 0x3A, 0x8F, 0xBD, 0x03, 0x08, 0xA7, 0xCA, 0xB8, 0x3E, 0x58, 0x1F, 0x86, 0xB1])
    let defaultSuffix = ".bin"

    var dataKey = [UInt8](repeating: 0, count: 32)
    var nameKey = [UInt8](repeating: 0, count: 32)
    var nameTweak = [UInt8](repeating: 0, count: 16)
    
    let encodeMap = Array("0123456789ABCDEFGHIJKLMNOPQRSTUV")
    let decodeMap: [Character: Int]
    
    enum NameEncryptionMode {
        case standard
        case obfuscated
        case off
    }
    enum NameEncodeMode {
        case base32
        case base64
        case base32768
    }

    var name_aes: AES_EME?
    var name_cryptmode = NameEncryptionMode.standard
    var name_encodemode = NameEncodeMode.base32
    var name_suffix: String = ".bin"
    
    override public init(name: String) async {
        var m: [Character: Int] = [:]
        encodeMap.enumerated().forEach { i, c in
            m[c] = i
        }
        m["="] = 0
        decodeMap = m

        await super.init(name: name)
        service = CloudFactory.getServiceName(service: .CryptRclone)
        storageName = name
        if await getKeyChain(key: "\(storageName ?? "")_password") != nil, await getKeyChain(key: "\(storageName ?? "")_salt") != nil {
            await generateKey()
        }
    }

    public override func auth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void,  webAuthenticationSession: WebAuthenticationSession, selectItem: @escaping () async -> (String, String)?) async -> Bool {
        let authRet = await withCheckedContinuation { authContinuation in
            Task {
                let presentRet = await withCheckedContinuation { continuation in
                    callback(PasswordRcloneView(callback: { password, salt, filenameEncryption, suffix, filenameEncodingMode in
                        if await super.auth(callback: callback, webAuthenticationSession: webAuthenticationSession, selectItem: selectItem) {
                            
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_password", value: password)
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_salt", value: salt)
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_suffix", value: suffix)
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_namecryptmode", value: filenameEncryption)
                            let _ = await self.setKeyChain(key: "\(self.storageName ?? "")_nameencode", value: filenameEncodingMode)
                            await self.generateKey()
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

    override public func logout() async {
        if let name = storageName {
            let _ = await delKeyChain(key: "\(name)_password")
            let _ = await delKeyChain(key: "\(name)_salt")
            let _ = await delKeyChain(key: "\(name)_suffix")
            let _ = await delKeyChain(key: "\(name)_cryptname")
            let _ = await delKeyChain(key: "\(name)_obfuscation")
            let _ = await delKeyChain(key: "\(name)_namecryptmode")
            let _ = await delKeyChain(key: "\(name)_nameencode")
        }
        await super.logout()
    }
    
    public override func configureExisting(backingStorage: String, backingFileId: String, config: EncryptedFolderConfig) async throws {
        guard case let .rclone(pass, salt, filenameEncryption, suffix, filenameEncoding) = config else {
            return try await super.configureExisting(backingStorage: backingStorage, backingFileId: backingFileId, config: config)
        }
        let items = try await readBackingFolder(storage: backingStorage, fileId: backingFileId)
        // the same keychain values auth() saves, applied without saving them yet
        name_cryptmode = .off
        applyConfig(pass: pass, salt: salt, suffix: suffix, nameCryptMode: filenameEncryption, nameEncode: filenameEncoding)
        if name_cryptmode != .off, let error = undecodableNamesError(format: .rclone, entryNames: items.compactMap(\.name), decodes: { self.DecryptName(ciphertext: $0) != nil }) {
            throw error
        }
        await saveBacking(storage: backingStorage, fileId: backingFileId)
        let _ = await setKeyChain(key: "\(storageName ?? "")_password", value: pass)
        let _ = await setKeyChain(key: "\(storageName ?? "")_salt", value: salt)
        let _ = await setKeyChain(key: "\(storageName ?? "")_suffix", value: suffix)
        let _ = await setKeyChain(key: "\(storageName ?? "")_namecryptmode", value: filenameEncryption)
        let _ = await setKeyChain(key: "\(storageName ?? "")_nameencode", value: filenameEncoding)
    }

    @concurrent
    func generateKey() async {
        if let b = await getKeyChain(key: "\(storageName ?? "")_cryptname"), b == "true" {
            name_cryptmode = .standard
        }
        else {
            name_cryptmode = .off
        }
        if let b = await getKeyChain(key: "\(storageName ?? "")_obfuscation"), b == "true" {
            name_cryptmode = .obfuscated
        }
        await applyConfig(
            pass: getKeyChain(key: "\(storageName ?? "")_password") ?? "",
            salt: getKeyChain(key: "\(storageName ?? "")_salt") ?? "",
            suffix: getKeyChain(key: "\(storageName ?? "")_suffix") ?? "",
            nameCryptMode: getKeyChain(key: "\(storageName ?? "")_namecryptmode") ?? "",
            nameEncode: getKeyChain(key: "\(storageName ?? "")_nameencode") ?? "")
    }

    func applyConfig(pass: String, salt saltstr: String, suffix: String, nameCryptMode: String, nameEncode: String) {
        if suffix != "" {
            name_suffix = "."+suffix
        }
        else {
            name_suffix = defaultSuffix
        }
        switch nameCryptMode {
        case "standard": name_cryptmode = .standard
        case "obfuscation": name_cryptmode = .obfuscated
        case "off": name_cryptmode = .off
        default: break
        }
        switch nameEncode {
        case "base32": name_encodemode = .base32
        case "base64": name_encodemode = .base64
        case "base32768": name_encodemode = .base32768
        default: break
        }

        let password = pass
        let salt: Data
        if saltstr != "" {
            salt = saltstr.data(using: .utf8)!
        }
        else {
            salt = defaultSalt
        }
        
        let keysize = dataKey.count + nameKey.count + nameTweak.count
        var key = [UInt8](repeating: 0, count: keysize)
        if password != "" {
            key = SCrypt.ComputeDerivedKey(key: [UInt8](password.data(using: .utf8)!), salt: [UInt8](salt), cost: 16384, blockSize: 8, derivedKeyLength: keysize)
        }
        dataKey = Array(key[0..<32])
        nameKey = Array(key[32..<64])
        nameTweak = Array(key[64..<80])
        
        name_aes = AES_EME(key: self.nameKey, IV: self.nameTweak)
    }
    
    override func ConvertDecryptName(name: String) -> String {
        DecryptName(ciphertext: name) ?? name    }
    
    override func ConvertDecryptSize(size: Int64) -> Int64 {
        CalcDecryptedSize(crypt_size: size)
    }

    override func ConvertEncryptName(name: String, folder: Bool) -> String {
        if folder && name_cryptmode == .off {
            return name
        }
        return EncryptName(plain: name) ?? name
    }
    
    override func ConvertEncryptSize(size: Int64) -> Int64 {
        return CalcEncryptedSize(org_size: size)
    }

    struct Base32768 {
        let blockBit = 5
        private let safeAlphabet = "ƀɀɠʀҠԀڀڠݠހ߀ကႠᄀᄠᅀᆀᇠሀሠበዠጠᎠᏀᐠᑀᑠᒀᒠᓀᓠᔀᔠᕀᕠᖀᖠᗀᗠᘀᘠᙀᚠᛀកᠠᡀᣀᦀ᧠ᨠᯀᰀᴀ⇠⋀⍀⍠⎀⎠⏀␀─┠╀╠▀■◀◠☀☠♀♠⚀⚠⛀⛠✀✠❀➀➠⠀⠠⡀⡠⢀⢠⣀⣠⤀⤠⥀⥠⦠⨠⩀⪀⪠⫠⬀⬠⭀ⰀⲀⲠⳀⴀⵀ⺠⻀㇀㐀㐠㑀㑠㒀㒠㓀㓠㔀㔠㕀㕠㖀㖠㗀㗠㘀㘠㙀㙠㚀㚠㛀㛠㜀㜠㝀㝠㞀㞠㟀㟠㠀㠠㡀㡠㢀㢠㣀㣠㤀㤠㥀㥠㦀㦠㧀㧠㨀㨠㩀㩠㪀㪠㫀㫠㬀㬠㭀㭠㮀㮠㯀㯠㰀㰠㱀㱠㲀㲠㳀㳠㴀㴠㵀㵠㶀㶠㷀㷠㸀㸠㹀㹠㺀㺠㻀㻠㼀㼠㽀㽠㾀㾠㿀㿠䀀䀠䁀䁠䂀䂠䃀䃠䄀䄠䅀䅠䆀䆠䇀䇠䈀䈠䉀䉠䊀䊠䋀䋠䌀䌠䍀䍠䎀䎠䏀䏠䐀䐠䑀䑠䒀䒠䓀䓠䔀䔠䕀䕠䖀䖠䗀䗠䘀䘠䙀䙠䚀䚠䛀䛠䜀䜠䝀䝠䞀䞠䟀䟠䠀䠠䡀䡠䢀䢠䣀䣠䤀䤠䥀䥠䦀䦠䧀䧠䨀䨠䩀䩠䪀䪠䫀䫠䬀䬠䭀䭠䮀䮠䯀䯠䰀䰠䱀䱠䲀䲠䳀䳠䴀䴠䵀䵠䶀䷀䷠一丠乀习亀亠什仠伀传佀你侀侠俀俠倀倠偀偠傀傠僀僠儀儠兀兠冀冠净几刀删剀剠劀加勀勠匀匠區占厀厠叀叠吀吠呀呠咀咠哀哠唀唠啀啠喀喠嗀嗠嘀嘠噀噠嚀嚠囀因圀圠址坠垀垠埀埠堀堠塀塠墀墠壀壠夀夠奀奠妀妠姀姠娀娠婀婠媀媠嫀嫠嬀嬠孀孠宀宠寀寠尀尠局屠岀岠峀峠崀崠嵀嵠嶀嶠巀巠帀帠幀幠庀庠廀廠开张彀彠往徠忀忠怀怠恀恠悀悠惀惠愀愠慀慠憀憠懀懠戀戠所扠技抠拀拠挀挠捀捠掀掠揀揠搀搠摀摠撀撠擀擠攀攠敀敠斀斠旀无昀映晀晠暀暠曀曠最朠杀杠枀枠柀柠栀栠桀桠梀梠检棠椀椠楀楠榀榠槀槠樀樠橀橠檀檠櫀櫠欀欠歀歠殀殠毀毠氀氠汀池沀沠泀泠洀洠浀浠涀涠淀淠渀渠湀湠満溠滀滠漀漠潀潠澀澠激濠瀀瀠灀灠炀炠烀烠焀焠煀煠熀熠燀燠爀爠牀牠犀犠狀狠猀猠獀獠玀玠珀珠琀琠瑀瑠璀璠瓀瓠甀甠畀畠疀疠痀痠瘀瘠癀癠皀皠盀盠眀眠着睠瞀瞠矀矠砀砠础硠碀碠磀磠礀礠祀祠禀禠秀秠稀稠穀穠窀窠竀章笀笠筀筠简箠節篠簀簠籀籠粀粠糀糠紀素絀絠綀綠緀締縀縠繀繠纀纠绀绠缀缠罀罠羀羠翀翠耀耠聀聠肀肠胀胠脀脠腀腠膀膠臀臠舀舠艀艠芀芠苀苠茀茠荀荠莀莠菀菠萀萠葀葠蒀蒠蓀蓠蔀蔠蕀蕠薀薠藀藠蘀蘠虀虠蚀蚠蛀蛠蜀蜠蝀蝠螀螠蟀蟠蠀蠠血衠袀袠裀裠褀褠襀襠覀覠觀觠言訠詀詠誀誠諀諠謀謠譀譠讀讠诀诠谀谠豀豠貀負賀賠贀贠赀赠趀趠跀跠踀踠蹀蹠躀躠軀軠輀輠轀轠辀辠迀迠退造遀遠邀邠郀郠鄀鄠酀酠醀醠釀釠鈀鈠鉀鉠銀銠鋀鋠錀錠鍀鍠鎀鎠鏀鏠鐀鐠鑀鑠钀钠铀铠销锠镀镠門閠闀闠阀阠陀陠隀隠雀雠需霠靀靠鞀鞠韀韠頀頠顀顠颀颠飀飠餀餠饀饠馀馠駀駠騀騠驀驠骀骠髀髠鬀鬠魀魠鮀鮠鯀鯠鰀鰠鱀鱠鲀鲠鳀鳠鴀鴠鵀鵠鶀鶠鷀鷠鸀鸠鹀鹠麀麠黀黠鼀鼠齀齠龀龠ꀀꀠꁀꁠꂀꂠꃀꃠꄀꄠꅀꅠꆀꆠꇀꇠꈀꈠꉀꉠꊀꊠꋀꋠꌀꌠꍀꍠꎀꎠꏀꏠꐀꐠꑀꑠ꒠ꔀꔠꕀꕠꖀꖠꗀꗠꙀꚠꛀ꜀꜠ꝀꞀꡀ"

        let encodeA: [UInt16]
        let encodeB: [UInt16]
        let decodeMap: [UInt16]
        let splitter: UInt16
        
        init() {
            let encode = safeAlphabet.unicodeScalars.map { r in
                UInt16(r.value)
            }.sorted()
            splitter = encode[4]
            encodeA = Array(encode[4...])
            encodeB = Array(encode[0..<4])
            var decodeMap = [UInt16](repeating: 0xFFFD, count: 2048)
            for i in 0..<encodeA.count {
                let idx = Int(encodeA[i] >> blockBit)
                if decodeMap[idx] != 0xFFFD {
                    fatalError("encoding alphabet have repeating character")
                }
                decodeMap[idx] = UInt16(i) << blockBit
            }
            for i in 0..<encodeB.count {
                let idx = Int(encodeB[i] >> blockBit)
                if decodeMap[idx] != 0xFFFD {
                    fatalError("encoding alphabet have repeating character")
                }
                decodeMap[idx] = UInt16(i) << blockBit
            }
            self.decodeMap = decodeMap
        }
    }
    let base32768 = Base32768()

    func EncodeBase32768(input: [UInt8]) -> String {
        func encodedLen(_ n: Int) -> Int {
            (8*n + 14) / 15 * 2
        }
        
        func encode15(_ src: UInt16) -> UInt16 {
            let src = src & 0x7FFF
            var dst = base32768.encodeA[Int(src>>base32768.blockBit)]
            dst |= UInt16(src & (1<<base32768.blockBit - 1))
            return dst
        }

        func encode7(_ src: UInt8) -> UInt16 {
            let src = src & 0x7F
            var dst = base32768.encodeB[Int(src>>base32768.blockBit)]
            dst |= UInt16(src & (1<<base32768.blockBit - 1))
            return dst
        }
        
        func encodeUint16(_ src: [UInt8]) -> [UInt16] {
            var dst = [UInt16]()
            var left: UInt8 = 0
            var leftn = 0
            var i = 0
            while i < src.count {
                var chunk: UInt16 = 0 // Chunk contains 15 bits
                chunk = UInt16(left) << (15 - leftn)
                chunk |= UInt16(src[i+0]) << (7 - leftn)
                if leftn < 7 && src.count > i+1 {
                    chunk |= UInt16(src[i+1]) >> (1 + leftn)
                    left = src[i+1] & (1<<(1+leftn) - 1)
                    leftn += 1
                    i += 2 // 2 bytes taken
                } else {
                    chunk |= 1<<(7-leftn) - 1 // Pad with 1s
                    left = 0
                    leftn = 0
                    i += 1 // 1 byte taken
                }
                dst.append(encode15(chunk))
            }
            // Remaining
            if leftn > 0 {
                left = left << (7 - leftn)
                left |= 1<<(7-leftn) - 1 // Pad with 1s
                dst.append(encode7(left))
            }
            return dst
        }

        let buf = encodeUint16(input).map { Character(UnicodeScalar($0)!) }
        return String(buf)
    }
    
    func EncodeBase64(input: [UInt8]) -> String {
        if input.isEmpty {
            return ""
        }
        return Data(input).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    func EncodeBase32(input: [UInt8]) -> String {
        let len = input.count
        if (len == 0) {
            return ""
        }
        
        var out = ""
        var offset = 0
        while len - offset > 0 {
            var b = [UInt8](repeating: 0, count: 8)
            let r = len - offset
            if r > 4 {
                b[7] = input[offset+4] & 0x1f
                b[6] = input[offset+4] >> 5
            }
            if r > 3 {
                b[6] |= (input[offset+3] << 3) & 0x1f
                b[5] = (input[offset+3] >> 2) & 0x1f
                b[4] = input[offset+3] >> 7
            }
            if r > 2 {
                b[4] |= (input[offset+2] << 1) & 0x1f
                b[3] = (input[offset+2] >> 4) & 0x1f
            }
            if r > 1 {
                b[3] |= (input[offset+1] << 4) & 0x1f
                b[2] = (input[offset+1] >> 1) & 0x1f
                b[1] = (input[offset+1] >> 6) & 0x1f
            }
            if r > 0 {
                b[1] |= (input[offset] << 2) & 0x1f
                b[0] = (input[offset] >> 3) & 0x1f
            }
            var outchars = b.map { encodeMap[Int($0)] }
            if r < 5 {
                outchars[7] = "="
                if r < 4 {
                    outchars[6] = "="
                    outchars[5] = "="
                    if r < 3 {
                        outchars[4] = "="
                        if r < 2 {
                            outchars[3] = "="
                            outchars[2] = "="
                        }
                    }
                }
                out += String(outchars)
                break
            }
            offset += 5
            out += String(outchars)
        }
        return out.replacingOccurrences(of: "=", with: "").lowercased()
    }

    func DecodeBase32768(input: String) -> Data? {
        func decode(_ src: UInt16) -> (UInt16, Bool, Bool) {
            let isTrailing = src < base32768.splitter
            var dst = base32768.decodeMap[Int(src>>base32768.blockBit)]
            if dst == 0xFFFD {
                return (dst, isTrailing, false)
            }
            dst |= src & (1<<base32768.blockBit - 1)
            return (dst, isTrailing, true)
        }

        func decodeUint16(_ src: [UInt16]) -> Data? {
            var dst = Data()
            var left: UInt8 = 0
            var leftn: Int = 0
            for chunk in src {
                let (d, trailing, success) = decode(chunk)
                guard success else {
                    return nil
                }
                if trailing {
                    // Left one byte
                    if leftn > 0 {
                        let buf = left<<(8-leftn) | UInt8((d >> (leftn-1)) & 0xff)
                        dst.append(buf)
                    }
                    return dst
                }
                // Read 15 bits
                if leftn > 0 {
                    let buf0 = (left<<(8-leftn)) | UInt8(d>>(7+leftn))
                    let buf1 = UInt8((d >> (leftn - 1)) & 0xff)
                    left = UInt8(d & (1<<(leftn-1) - 1))
                    leftn -= 1
                    dst.append(buf0)
                    dst.append(buf1)
                } else {
                    let buf = UInt8(d >> 7)
                    left = UInt8(d & 0x7F)
                    leftn = 7
                    dst.append(buf)
                }
            }
            return dst
        }
        return decodeUint16(Array(input.utf16))
    }

    func DecodeBase64(input: String) -> Data? {
        let len = input.count
        let padlen = ((len / 4) + 1) * 4 - len
        var inchar = Array(input)
        inchar.append(contentsOf: [Character](repeating: "=", count: padlen))
        return Data(base64Encoded: String(inchar).replacing("-", with: "+").replacing("_", with: "/"))
    }
    
    func DecodeBase32(input: String) -> Data? {
        let len = input.count
        let padlen = ((len / 8) + 1) * 8 - len
        if padlen == 7 || padlen == 5 || padlen == 2 {
            return nil
        }
        var inchar = Array(input.uppercased())
        inchar.append(contentsOf: [Character](repeating: "=", count: padlen))
        
        var out = Data()
        for offset in stride(from: 0, to: len, by: 8) {
            var dst = [UInt8](repeating: 0, count: 5)
            let buf = inchar[offset..<offset+8].map { decodeMap[$0] ?? 0 }
            dst[4] = UInt8((buf[6] << 5 | buf[7]) & 0xff)
            dst[3] = UInt8((buf[4] << 7 | buf[5] << 2 | buf[6] >> 3) & 0xff)
            dst[2] = UInt8((buf[3] << 4 | buf[4] >> 1) & 0xff)
            dst[1] = UInt8((buf[1] << 6 | buf[2] << 1 | buf[3] >> 4) & 0xff)
            dst[0] = UInt8((buf[0] << 3 | buf[1] >> 2) & 0xff)
            
            var c = 0;
            if (len - offset >= 8)
            {
                c = 5
            }
            else
            {
                switch (padlen)
                {
                case 1:
                    c = 4
                case 3:
                    c = 3
                case 4:
                    c = 2
                case 6:
                    c = 1
                default:
                    break
                }
            }

            out.append(contentsOf: dst[0..<c])
        }
        return out
    }
    
    func EncryptName(plain: String) -> String? {
        if plain == "" {
            return ""
        }
        if name_cryptmode == .obfuscated {
            var dir: UInt32 = 0
            for i in plain {
                dir += i.unicodeScalars.first!.value
            }
            dir = dir % 256
            
            var crypted = "\(dir)."
            for i in nameKey {
                dir += UInt32(i)
            }
            
            let obfuscQuoteRune:Character = "!"
            for runeValue in plain {
                switch runeValue {
                case obfuscQuoteRune:
                    crypted += String(obfuscQuoteRune)
                    crypted += String(obfuscQuoteRune)
                case "0"..."9":
                    // Number
                    let thisdir = (dir % 9) + 1
                    let newRune = Unicode.Scalar("0").value + (runeValue.unicodeScalars.first!.value - Unicode.Scalar("0").value + thisdir) % 10
                    crypted += String(Unicode.Scalar(newRune)!)
                case "A"..."Z","a"..."z":
                    // ASCII letter.  Try to avoid trivial A->a mappings
                    let thisdir = dir % 25 + 1
                    // Calculate the offset of this character in A-Za-z
                    var pos = runeValue.unicodeScalars.first!.value - Unicode.Scalar("A").value
                    if pos >= 26 {
                        pos -= 6 // It's lower case
                    }
                    // Rotate the character to the new location
                    pos = (pos + thisdir) % 52
                    if pos >= 26 {
                        pos += 6 // and handle lower case offset again
                    }
                    crypted += String(Unicode.Scalar(Unicode.Scalar("A").value + pos)!)
                case "\u{A0}"..."\u{FF}":
                    // Latin 1 supplement
                    let thisdir = (dir % 95) + 1
                    let newRune = 0xA0 + (runeValue.unicodeScalars.first!.value - 0xA0 - thisdir) % 96
                    crypted += String(Unicode.Scalar(newRune)!)
                case "\u{100}"...:
                    // Some random Unicode range; we have no good rules here
                    let thisdir = (dir % 127) + 1
                    let base = runeValue.unicodeScalars.first!.value - runeValue.unicodeScalars.first!.value % 256
                    let newRune = base + (runeValue.unicodeScalars.first!.value - base + thisdir) % 256
                    // If the new character isn't a valid UTF8 char
                    // then don't rotate it.  Quote it instead
                    if let rune = Unicode.Scalar(newRune) {
                        crypted += String(rune)
                    }
                    else {
                        crypted += String(obfuscQuoteRune)
                        crypted += String(runeValue)
                    }
                default:
                    // Leave character untouched
                    crypted += String(runeValue)
                }
            }
            return crypted
        }
        else if name_cryptmode == .standard {
            guard var input = plain.data(using: .utf8) else {
                return nil
            }
            var padlen = 16 - input.count % 16
            if padlen == 0 {
                padlen = 16
            }
            input.append(Data(repeating: UInt8(padlen), count: padlen))
            guard let output = name_aes?.encode(input: input) else {
                return nil
            }
            switch name_encodemode {
            case .base32:
                return EncodeBase32(input: [UInt8](output))
            case .base64:
                return EncodeBase64(input: [UInt8](output))
            case .base32768:
                return EncodeBase32768(input: [UInt8](output))
            }
        }
        else {
            return plain + name_suffix
        }
    }
    
    func DecryptName(ciphertext: String) -> String? {
        if ciphertext == "" {
            return ""
        }
        
        if name_cryptmode == .obfuscated {
            guard let range = ciphertext.range(of: ".") else {
                return nil
            }
            let num = ciphertext.components(separatedBy: ".")[0]
            let otext = ciphertext[range.upperBound...]
            if num == "!" {
                return String(otext)
            }
            guard var dir = Int(num) else {
                return nil
            }
            for i in nameKey {
                dir += Int(i)
            }
            var plain = ""
            var inQuote = false
            let obfuscQuoteRune:Character = "!"
            for runeValue in otext {
                if inQuote {
                    plain += String(runeValue)
                    inQuote = false
                }
                else {
                    switch runeValue {
                    case obfuscQuoteRune:
                        inQuote = true
                    case "0"..."9":
                        // Number
                        let thisdir = (dir % 9) + 1
                        var newRune = runeValue.unicodeScalars.first!.value - UInt32(thisdir)
                        if newRune < Unicode.Scalar("0").value {
                            newRune += 10
                        }
                        plain += String(Unicode.Scalar(newRune)!)
                    case "A"..."Z","a"..."z":
                        let thisdir = dir % 25 + 1
                        var pos = Int(runeValue.unicodeScalars.first!.value - Unicode.Scalar("A").value)
                        if pos >= 26 {
                            pos -= 6
                        }
                        pos = pos - thisdir
                        if pos < 0 {
                            pos += 52
                        }
                        if pos >= 26 {
                            pos += 6
                        }
                        plain += String(Unicode.Scalar(Unicode.Scalar("A").value + UInt32(pos))!)
                    case "\u{A0}"..."\u{FF}":
                        let thisdir = (dir % 95) + 1
                        var newRune = runeValue.unicodeScalars.first!.value - UInt32(thisdir)
                        if newRune < 0xA0 {
                            newRune += 96
                        }
                        plain += String(Unicode.Scalar(newRune)!)
                    case "\u{100}"...:
                        let thisdir = (dir % 127) + 1
                        let base = runeValue.unicodeScalars.first!.value - runeValue.unicodeScalars.first!.value % 256
                        var offset = Int(runeValue.unicodeScalars.first!.value - base) - thisdir
                        if offset < 0 {
                            offset += 256
                        }
                        let newRune = base + UInt32(offset)
                        plain += String(Unicode.Scalar(newRune)!)
                    default:
                        plain += String(runeValue)
                    }
                }
            }
            return plain
        }
        else if name_cryptmode == .standard {
            let rawcipher: Data?
            switch name_encodemode {
            case .base32:
                rawcipher = DecodeBase32(input: ciphertext)
            case .base64:
                rawcipher = DecodeBase64(input: ciphertext)
            case .base32768:
                rawcipher = DecodeBase32768(input: ciphertext)
            }
            guard let rawcipher else {
                return nil
            }
            guard rawcipher.count > 0 && rawcipher.count % (128 / 8) == 0 else {
                return nil
            }
            guard var Plaintext = name_aes?.decode(input: rawcipher) else {
                return nil
            }
            guard let padlen = Plaintext.last, padlen <= (128 / 8) else {
                return nil
            }
            Plaintext = Plaintext.subdata(in: 0..<Plaintext.count-Int(padlen))
            guard let filename = String(bytes: Plaintext, encoding: .utf8) else {
                return nil
            }
            return filename
        }
        else {
            if ciphertext.hasSuffix(name_suffix) {
                return String(ciphertext.prefix(ciphertext.count - name_suffix.count))
            }
            return ciphertext
        }
    }
    
    func CalcEncryptedSize(org_size: Int64) -> Int64 {
        if org_size < 1 {
            return fileHeaderSize
        }
        
        let chunk_num = (org_size - 1) / blockDataSize
        let last_chunk_size = (org_size - 1) % blockDataSize + 1
    
        return fileHeaderSize + chunkSize * chunk_num + (blockHeaderSize + last_chunk_size)
    }
    
    func CalcDecryptedSize(crypt_size: Int64) -> Int64 {
        let size = crypt_size - fileHeaderSize
        if size <= 0 {
            return size
        }
        
        let chunk_num = size / chunkSize;
        let last_chunk_size = size % chunkSize;
        
        if last_chunk_size == 0 {
            return chunk_num * blockDataSize
        }
        if last_chunk_size < blockHeaderSize {
            return -1
        }
        
        return chunk_num * blockDataSize + last_chunk_size - blockHeaderSize
    }
    
    public override func getRaw(fileId: String) async -> RemoteItem? {
        return await CryptRcloneRemoteItem(storage: storageName ?? "", id: fileId)
    }
    
    public override func getRaw(path: String) async -> RemoteItem? {
        return await CryptRcloneRemoteItem(path: path)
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
        
        var nonce = [UInt8](repeating: 0, count: Int(fileNonceSize))
        guard errSecSuccess == SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) else {
            return nil
        }
        
        // header
        var magic = [UInt8](fileMagic)
        guard magic.count == output.write(&magic, maxLength: magic.count) else {
            return nil
        }
        
        guard nonce.count == output.write(&nonce, maxLength: nonce.count) else {
            return nil
        }
        
        var buffer = [UInt8](repeating: 0, count: Int(blockDataSize))
        var chunkNo = 0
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
            
            guard let crypted = Secretbox.seal(message: Data(bytes: &buffer, count: len), nonce: addNonce(pos: chunkNo, nonce: nonce), key: dataKey) else {
                return nil
            }
            var outbuf = [UInt8](crypted)
            guard outbuf.count == output.write(&outbuf, maxLength: outbuf.count) else {
                return nil
            }
            
            chunkNo += 1
        } while len == blockDataSize
        
        return crypttarget
    }

    func addNonce(pos: Int, nonce: [UInt8])->[UInt8] {
        var nonce_count = nonce
        var pos1 = UInt64(pos)
        for i in 0..<nonce_count.count {
            if pos1 == 0 {
                break
            }
            let addcount = UInt16(pos1 & 0xff)
            let newdigit = UInt16(nonce_count[i]) + addcount
            pos1 >>= 8
            if newdigit & 0xff00 != 0 {
                pos1 += 1
            }
            nonce_count[i] = UInt8(newdigit & 0xff)
        }
        return nonce_count
    }
}

public class CryptRcloneRemoteItem: RemoteItem {
    let remoteStorage: CryptRclone
    
    override init?(storage: String, id: String) async {
        guard let s = await CloudFactory.shared.storageList.get(storage) as? CryptRclone else {
            return nil
        }
        remoteStorage = s
        await super.init(storage: storage, id: id)
    }
    
    public override func open() async -> RemoteStream {
        return await RemoteCryptRcloneStream(remote: self)
    }
}

public class RemoteCryptRcloneStream: SlotStream {
    let remote: CryptRcloneRemoteItem
    let OrignalLength: Int64
    let CryptedLength: Int64
    var nonce = [UInt8](repeating: 0, count: 24)
    let key: [UInt8]
    
    init(remote: CryptRcloneRemoteItem) async {
        self.remote = remote
        OrignalLength = remote.size
        CryptedLength = remote.remoteStorage.CalcEncryptedSize(org_size: OrignalLength)
        key = remote.remoteStorage.dataKey
        await super.init(size: OrignalLength)
    }
    
    override func cancelInternal() async {
        await remote.cancel()
    }
    
    override func fillHeader() async {
        guard let data = try? await remote.read(start: 0, length: remote.remoteStorage.fileHeaderSize) else {
            print("error on header null")
            await setError()
            await super.fillHeader()
            return
        }
        guard data.count >= remote.remoteStorage.fileMagic.count + nonce.count,
              remote.remoteStorage.fileMagic.elementsEqual(data.prefix(remote.remoteStorage.fileMagic.count)) else {
            print("error on header check")
            await setError()
            await super.fillHeader()
            return
        }
        nonce.replaceSubrange(0..<nonce.count, with: data.dropFirst(remote.remoteStorage.fileMagic.count).prefix(nonce.count))
        await super.fillHeader()
    }
    
    func addNonce(pos: Int64)->[UInt8] {
        var nonce_count = nonce
        var pos1 = UInt64(pos)
        for i in 0..<nonce_count.count {
            if pos1 == 0 {
                break
            }
            let addcount = UInt16(pos1 & 0xff)
            let newdigit = UInt16(nonce_count[i]) + addcount
            pos1 >>= 8
            if newdigit & 0xff00 != 0 {
                pos1 += 1
            }
            nonce_count[i] = UInt8(newdigit & 0xff)
        }
        return nonce_count
    }
    
    override func subFillBuffer(pos: ClosedRange<Int64>) async {
        guard await initialized.wait(timeout: .seconds(10)) == .success else {
            await setError()
            return
        }
        
        let chunksize = remote.remoteStorage.chunkSize
        let orgBlocksize = remote.remoteStorage.blockDataSize
        let headersize = Int64(remote.remoteStorage.fileHeaderSize)
        if await !buffer.dataAvailable(pos: pos) {
            guard pos.lowerBound >= 0 && pos.upperBound < size else {
                return
            }
            let len = min(size-1, pos.upperBound) - pos.lowerBound + 1
            let slot1 = pos.lowerBound / orgBlocksize
            let pos2 = slot1 * chunksize + headersize
            var clen = len / orgBlocksize * chunksize
            if len % orgBlocksize != 0 {
                clen += len % orgBlocksize + remote.remoteStorage.blockHeaderSize
            }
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
            var slot = slot1
            var plainBlock = Data()
            
            let dataStart = data.startIndex
            
            for offset in stride(from: 0, to: data.count, by: Int(chunksize)) {
                let chunkStart = dataStart + offset
                let chunkEnd = dataStart + min(offset + Int(chunksize), data.count)
                
                let chunk = data[chunkStart..<chunkEnd]
                
                guard let plain = Secretbox.open(box: chunk, nonce: addNonce(pos: slot), key: key) else {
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
