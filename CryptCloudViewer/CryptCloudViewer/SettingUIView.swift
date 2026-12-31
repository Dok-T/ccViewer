//
//  SettingUIView.swift
//  CryptCloudViewer
//
//  Created by rei9 on 2025/10/20.
//

import SwiftUI
import RemoteCloud

struct SettingUIView: View {
    @Binding var env: UserEnvObject

    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    let appname = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? ""

    let formatter2 = {
        let formatter2 = ByteCountFormatter()
        formatter2.allowedUnits = [.useAll]
        formatter2.countStyle = .file
        return formatter2
    }()

    @State var password = ""
    @State var allowDeviceAuth = true
    @AppStorage(LockCover.keepUnlockedKey) var keepUnlocked = false
    @State var uploadInBackground = UserDefaults.standard.bool(forKey: "uploadInBackground")
    @State var downloadInBackground = UserDefaults.standard.bool(forKey: "downloadInBackground")
    @State var castInBackground = UserDefaults.standard.bool(forKey: "castInBackground")
    @State var useImageViewer = UserDefaults.standard.bool(forKey: "ImageViewer")
    @State var usePDFViewer = UserDefaults.standard.bool(forKey: "PDFViewer")
    @State var useMediaViewer = UserDefaults.standard.bool(forKey: "MediaViewer")
    @State var useFFplayer = UserDefaults.standard.bool(forKey: "FFplayer")
    @State var firstFFplayer = UserDefaults.standard.bool(forKey: "firstFFplayer")
    @State var tapPlaySingle = UserDefaults.standard.bool(forKey: "tapPlaySingle")
    @State var playSkipForwardSec = UserDefaults.standard.integer(forKey: "playSkipForwardSec") {
        didSet {
            if oldValue == playSkipForwardSec {
                return
            }
            playSkipForwardSec = max(1, playSkipForwardSec)
            UserDefaults.standard.set(playSkipForwardSec, forKey: "playSkipForwardSec")
        }
    }
    @State var playSkipBackwardSec = UserDefaults.standard.integer(forKey: "playSkipBackwardSec") {
        didSet {
            if oldValue == playSkipBackwardSec {
                return
            }
            playSkipBackwardSec = max(1, playSkipBackwardSec)
            UserDefaults.standard.set(playSkipBackwardSec, forKey: "playSkipBackwardSec")
        }
    }
    @State var aribText = UserDefaults.standard.bool(forKey: "ARIB_subtitle_convert_to_text")
    @State var loudnorm = UserDefaults.standard.bool(forKey: "ffplay loudnorm")
    @State var alwaysPlayback = UserDefaults.standard.bool(forKey: "ffplay alwaysPlayback")
    @State var thumbnailMode = UserDefaults.standard.integer(forKey: "thumbnailMode")

    @State var aribTextCast = UserDefaults.standard.bool(forKey: "ARIB_subtitle_convert_to_text_cast")
    @State var castTextImageIdx = UserDefaults.standard.integer(forKey: "Cast_text_image_idx") {
        didSet {
            if oldValue == castTextImageIdx {
                return
            }
            castTextImageIdx = max(-1, castTextImageIdx)
            UserDefaults.standard.set(castTextImageIdx, forKey: "Cast_text_image_idx")
        }
    }

    @State var savePlaypos = UserDefaults.standard.bool(forKey: "savePlaypos")
    @State var cloudPlaypos = UserDefaults.standard.bool(forKey: "cloudPlaypos")

    @State var cloudPlaylist = UserDefaults.standard.bool(forKey: "cloudPlaylist")

    @State var startOffsetHour = 0
    @State var startOffsetMin = 0
    @State var startOffsetSec = 0
    @State var startOffset = 0 {
        didSet {
            UserDefaults.standard.set(startOffset, forKey: "playStartSkipSec")
        }
    }
    @State var stopDurationHour = 0
    @State var stopDurationMin = 0
    @State var stopDurationSec = 0
    @State var stopDuration = 0 {
        didSet {
            UserDefaults.standard.set(stopDuration, forKey: "playStopAfterSec")
        }
    }

    @State var deleteConfirmation = false
    
    @State var networkCacheSize = 0
    var networkCacheSizeStr: String {
        if networkCacheSize > 0 {
            formatter2.string(fromByteCount: Int64(networkCacheSize))
        }
        else {
            String(localized: "not use")
        }
    }
    
    /// The name of the language that the app shows, in that language
    var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code
    }

    @State var networkCacheSizeLimit = CloudFactory.shared.cache.cacheMaxSize
    /// in bytes, 0 is no cache
    let cacheSizes = [0, 1, 5, 10, 50, 100, 200, 500, 1000, 2000, 3000, 5000, 10000, 15000, 20000, 25000, 30000, 40000, 50000].map { $0 * 1000 * 1000 }

    func getKeyChain(key: String) -> String? {
        
        let dic: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrAccount as String: key,
                                  kSecReturnData as String: kCFBooleanTrue as Any]
        
        var data: AnyObject?
        let matchingStatus = withUnsafeMutablePointer(to: &data){
            SecItemCopyMatching(dic as CFDictionary, UnsafeMutablePointer($0))
        }
        
        if matchingStatus == errSecSuccess {
            if let getData = data as? Data,
                let getStr = String(data: getData, encoding: .utf8) {
                return getStr
            }
            return nil
        } else {
            return nil
        }
    }

    @discardableResult
    func setKeyChain(key: String, value: String) -> Bool {
        guard let _data = value.data(using: .utf8) else {
            return false
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]

        let matchingStatus = SecItemCopyMatching(query as CFDictionary, nil)
        let itemAddStatus: OSStatus

        if matchingStatus == errSecItemNotFound {
            var addDic = query
            addDic[kSecValueData as String] = _data
            addDic[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            itemAddStatus = SecItemAdd(addDic as CFDictionary, nil)
        } else if matchingStatus == errSecSuccess {
            itemAddStatus = SecItemUpdate(query as CFDictionary, [
                kSecValueData as String: _data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            ] as CFDictionary)
        } else {
            print("保存失敗: \(matchingStatus)")
            return false
        }

        if itemAddStatus == errSecSuccess {
            return true
        } else {
            print("保存失敗: \(itemAddStatus)")
            return false
        }
    }

    static func doDelete() async {
        await PhotoBackup.shared.reset()
        await ThumbnailLoader.shared.purge()
        await CloudFactory.shared.cache.deleteAllCache()
        try? await CloudFactory.shared.data.clearAllData()
    }
    
    static func doAllDelete() async {
        await FilesApp.shared.hideAll()
        await ThumbnailLoader.shared.purge()
        await CloudFactory.shared.cache.deleteAllCache()
        try? await CloudFactory.shared.data.clearAllData()
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        await CloudFactory.shared.removeAllAuth()
        await CloudFactory.shared.initializeDatabase()
    }

    static func doFactoryReset() async {
        // LocalStorage
        if let docURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            if let items = try? FileManager.default.contentsOfDirectory(at: docURL, includingPropertiesForKeys: nil) {
                for item in items {
                    try? FileManager.default.removeItem(at: item)
                }
            }
        }
        await doAllDelete()
    }
    
    var body: some View {
        Form {
            Section {
                SecureField("password", text: $password)
                    .onChange(of: password) {
                        setKeyChain(key: "password", value: password)
                    }
                Toggle("Allow Face ID / Passcode", isOn: $allowDeviceAuth)
                    .disabled(password.isEmpty)
                    .onChange(of: allowDeviceAuth) {
                        setKeyChain(key: "allowDeviceAuth", value: allowDeviceAuth ? "true" : "false")
                    }
                Toggle("Lock again after leaving the app", isOn: Binding(get: { !keepUnlocked }, set: { keepUnlocked = !$0 }))
                    .disabled(password.isEmpty)
            } header: {
                Text("Protect on Launch")
            } footer: {
                if !password.isEmpty && !allowDeviceAuth {
                    Text("Only the app password can unlock the app, even after reinstalling. If you forget it, you will need to reset all app data.")
                }
            }

            Section {
                Text(verbatim: "\(appname) \(version)(\(build))")
            } header: {
                Text("App infomation")
            }

            Section {
                Toggle("Upload in background", isOn: $uploadInBackground)
                    .onChange(of: uploadInBackground) {
                        UserDefaults.standard.set(uploadInBackground, forKey: "uploadInBackground")
                    }
                Toggle("Download in background", isOn: $downloadInBackground)
                    .onChange(of: downloadInBackground) {
                        UserDefaults.standard.set(downloadInBackground, forKey: "downloadInBackground")
                    }
                Toggle("Cast in background", isOn: $castInBackground)
                    .onChange(of: castInBackground) {
                        UserDefaults.standard.set(castInBackground, forKey: "castInBackground")
                    }
            } header: {
                Text("Background task")
            }
            .disabled(ProcessInfo.processInfo.isiOSAppOnMac)

            Section {
                Toggle("Use Image viewer", isOn: $useImageViewer)
                    .onChange(of: useImageViewer) {
                        UserDefaults.standard.set(useImageViewer, forKey: "ImageViewer")
                    }
                Toggle("Use PDF viewer", isOn: $usePDFViewer)
                    .onChange(of: usePDFViewer) {
                        UserDefaults.standard.set(usePDFViewer, forKey: "PDFViewer")
                    }
                Toggle("Use Media player", isOn: $useMediaViewer)
                    .onChange(of: useMediaViewer) {
                        UserDefaults.standard.set(useMediaViewer, forKey: "MediaViewer")
                    }
                Toggle("Use FFmpeg player", isOn: $useFFplayer)
                    .onChange(of: useFFplayer) {
                        UserDefaults.standard.set(useFFplayer, forKey: "FFplayer")
                    }
                Toggle("Give priority to FFmpeg player over Media player", isOn: $firstFFplayer)
                    .disabled(!useFFplayer)
                    .onChange(of: firstFFplayer) {
                        UserDefaults.standard.set(firstFFplayer, forKey: "firstFFplayer")
                    }
                Toggle("Play only the tapped file (no continuous play)", isOn: $tapPlaySingle)
                    .onChange(of: tapPlaySingle) {
                        UserDefaults.standard.set(tapPlaySingle, forKey: "tapPlaySingle")
                    }
            } header: {
                Text("Viewer")
            }

            Section {
                Picker("Item list", selection: $thumbnailMode) {
                    Text("List").tag(ThumbnailMode.list.rawValue)
                    Text("Grid (thumbnails of images)").tag(ThumbnailMode.images.rawValue)
                    Text("Grid (thumbnails of images, videos and PDFs)").tag(ThumbnailMode.imagesAndVideos.rawValue)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: thumbnailMode) {
                    UserDefaults.standard.set(thumbnailMode, forKey: "thumbnailMode")
                }
                Button(role: .destructive) {
                    Task {
                        await ThumbnailLoader.shared.purge()
                    }
                } label: {
                    Text("Delete thumbnails")
                }
            } header: {
                Text("Item list")
            } footer: {
                Text("To make a thumbnail, an image or a PDF is downloaded whole and a video in part (several MB each). Thumbnails are stored encrypted on this device.")
            }

            Section {
                HStack {
                    Toggle("Normalize volume", isOn: $loudnorm)
                        .onChange(of: loudnorm) {
                            UserDefaults.standard.set(loudnorm, forKey: "ffplay loudnorm")
                        }
                }
                HStack {
                    Toggle("Use PiP and background play on the speaker (plays sound even in silent mode)", isOn: $alwaysPlayback)
                        .onChange(of: alwaysPlayback) {
                            UserDefaults.standard.set(alwaysPlayback, forKey: "ffplay alwaysPlayback")
                        }
                }
                HStack {
                    Toggle("ARIB subtitle convert to text", isOn: $aribText)
                        .onChange(of: aribText) {
                            UserDefaults.standard.set(aribText, forKey: "ARIB_subtitle_convert_to_text")
                        }
                    if aribText {
                        Text("Plain text")
                    }
                    else {
                        Text("Image")
                    }
                }
                HStack {
                    Text("Skip foward (sec)")
                    Spacer()
                    if #available(iOS 26.0, *) {
                        Button {
                            playSkipForwardSec -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            playSkipForwardSec -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                    }
                    Text("\(playSkipForwardSec)")
                    if #available(iOS 26.0, *) {
                        Button {
                            playSkipForwardSec += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            playSkipForwardSec += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                    }
                }
                HStack {
                    Text("Skip backward (sec)")
                    Spacer()
                    if #available(iOS 26.0, *) {
                        Button {
                            playSkipBackwardSec -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            playSkipBackwardSec -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                    }
                    Text("\(playSkipBackwardSec)")
                    if #available(iOS 26.0, *) {
                        Button {
                            playSkipBackwardSec += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            playSkipBackwardSec += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                    }
                }
            } header: {
                Text("Player control")
            }

            Section {
                HStack {
                    Toggle("ARIB subtitle convert to text", isOn: $aribTextCast)
                        .onChange(of: aribTextCast) {
                            UserDefaults.standard.set(aribTextCast, forKey: "ARIB_subtitle_convert_to_text_cast")
                        }
                    if aribTextCast {
                        Text("Plain text")
                    }
                    else {
                        Text("Image")
                    }
                }
                HStack {
                    Text("Image subtile selection")
                    Spacer()
                    if #available(iOS 26.0, *) {
                        Button {
                            castTextImageIdx -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            castTextImageIdx -= 1
                        } label: {
                            Image(systemName: "arrowtriangle.down")
                        }
                    }
                    Text("\(castTextImageIdx)")
                    if #available(iOS 26.0, *) {
                        Button {
                            castTextImageIdx += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            castTextImageIdx += 1
                        } label: {
                            Image(systemName: "arrowtriangle.up")
                        }
                    }
                }
            } header: {
                Text("Cast control")
            }

            Section {
                HStack {
                    Spacer()
                    HStack {
                        Picker(selection: $startOffsetHour) {
                            ForEach(0..<26, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Hour")
                        }
                        Text(":")
                        Picker(selection: $startOffsetMin) {
                            ForEach(0..<60, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Min")
                        }
                        Text(":")
                        Picker(selection: $startOffsetSec) {
                            ForEach(0..<60, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Sec")
                        }
                    }
                    .frame(width: 350)
                }
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        startOffsetHour = 0
                        startOffsetMin = 0
                        startOffsetSec = 0
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } header: {
                Text("Start offset")
            }
            .onChange(of: startOffsetHour) {
                startOffset = startOffsetHour * 3600 + startOffsetMin * 60 + startOffsetSec
            }
            .onChange(of: startOffsetMin) {
                startOffset = startOffsetHour * 3600 + startOffsetMin * 60 + startOffsetSec
            }
            .onChange(of: startOffsetSec) {
                startOffset = startOffsetHour * 3600 + startOffsetMin * 60 + startOffsetSec
            }
            Section {
                HStack {
                    Spacer()
                    HStack {
                        Picker(selection: $stopDurationHour) {
                            ForEach(0..<26, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Hour")
                        }
                        Text(":")
                        Picker(selection: $stopDurationMin) {
                            ForEach(0..<60, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Min")
                        }
                        Text(":")
                        Picker(selection: $stopDurationSec) {
                            ForEach(0..<60, id: \.self) {
                                Text("\($0)")
                            }
                        } label: {
                            Text("Sec")
                        }
                    }
                    .frame(width: 350)
                }
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        stopDurationHour = 0
                        stopDurationMin = 0
                        stopDurationSec = 0
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } header: {
                Text("Stop duration")
            }
            .onChange(of: stopDurationHour) {
                stopDuration = stopDurationHour * 3600 + stopDurationMin * 60 + stopDurationSec
            }
            .onChange(of: stopDurationMin) {
                stopDuration = stopDurationHour * 3600 + stopDurationMin * 60 + stopDurationSec
            }
            .onChange(of: stopDurationSec) {
                stopDuration = stopDurationHour * 3600 + stopDurationMin * 60 + stopDurationSec
            }

            Section {
                HStack {
                    Text("Current cache size")
                    Spacer()
                    Text(networkCacheSizeStr)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    Task {
                        networkCacheSize = await CloudFactory.shared.cache.getCacheSize()
                    }
                }
                HStack {
                    Text("Cache limit")
                    Spacer()
                    Picker("limit size", selection: $networkCacheSizeLimit) {
                        ForEach(cacheSizes, id: \.self) { size in
                            Text(verbatim: size == 0 ? String(localized: "Not use") : Int64(size).formatted(.byteCount(style: .file))).tag(size)
                        }
                    }
                    .onChange(of: networkCacheSizeLimit) {
                        CloudFactory.shared.cache.cacheMaxSize = networkCacheSizeLimit
                        Task {
                            await CloudFactory.shared.cache.increseFreeSpace()
                            networkCacheSize = await CloudFactory.shared.cache.getCacheSize()
                        }
                    }
                }
                Button(role: .destructive) {
                    Task {
                        await CloudFactory.shared.cache.deleteAllCache()
                        networkCacheSize = await CloudFactory.shared.cache.getCacheSize()
                    }
                } label: {
                    Text("Purge cache")
                }
            } header: {
                Text("Network cache")
            }

            Section {
                NavigationLink("Photo backup", value: HomePath.photoBackup)
                NavigationLink("Files app", value: HomePath.filesApp)
            }

            Section {
                // iOS keeps the language of each app on the page of the app in Settings
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    LabeledContent("Language", value: languageName)
                }
            }

            Section {
                Toggle("Save play mark", isOn: $savePlaypos)
                    .onChange(of: savePlaypos) {
                        UserDefaults.standard.set(savePlaypos, forKey: "savePlaypos")
                    }
                Toggle("Sync with iCloud", isOn: $cloudPlaypos)
                    .onChange(of: cloudPlaypos) {
                        UserDefaults.standard.set(cloudPlaypos, forKey: "cloudPlaypos")
                    }
                    .disabled(!savePlaypos || !ICloudAccess.cloudKit)
            } header: {
                Text("Record played item mark")
            }

            Section {
                Toggle("Sync with iCloud", isOn: $cloudPlaylist)
                    .onChange(of: cloudPlaylist) {
                        UserDefaults.standard.set(cloudPlaylist, forKey: "cloudPlaylist")
                    }
                    .disabled(!ICloudAccess.documents)
            } header: {
                Text("Playlist sync")
            } footer: {
                if !ICloudAccess.cloudKit || !ICloudAccess.documents {
                    Text("This copy of the app was signed without iCloud, as sideloaded apps are. Marks and playlists stay on this device.")
                }
            }

            Section {
                Button(role: .destructive) {
                    Task {
                        await SettingUIView.doDelete()
                        while !env.path.isEmpty {
                            env.path.removeLast()
                            await Task.yield()
                        }
                    }
                } label: {
                    Text("Clear Cache")
                }
            } header: {
                Text("Data")
            }

            Section {
                Button(role: .destructive) {
                    deleteConfirmation.toggle()
                } label: {
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                        Text("Clear Credentials & Cache")
                    }
                }
                .alert("Delete All Data", isPresented: $deleteConfirmation) {
                    if #available(iOS 26.0, *) {
                        Button(role: .destructive) {
                            Task {
                                await SettingUIView.doAllDelete()
                                while !env.path.isEmpty {
                                    env.path.removeLast()
                                    await Task.yield()
                                }
                            }
                        }
                        Button(role: .cancel) {
                            deleteConfirmation = false
                        }
                    } else {
                        Button("Delete", role: .destructive) {
                            Task {
                                await SettingUIView.doAllDelete()
                                while !env.path.isEmpty {
                                    env.path.removeLast()
                                    await Task.yield()
                                }
                            }
                        }
                        Button("Cancel", role: .cancel) {
                            deleteConfirmation = false
                        }
                    }
                } message: {
                    Text("Are you sure you want to remove all credentials and cached data from this app? You will need to sign in again.")
                }
            } header: {
                Text("Danger Zone")
            }
        }
        .onAppear {
            password = getKeyChain(key: "password") ?? ""
            allowDeviceAuth = (getKeyChain(key: "allowDeviceAuth") != "false")
            startOffset = UserDefaults.standard.integer(forKey: "playStartSkipSec")
            startOffsetHour = startOffset / 3600
            startOffsetMin = (startOffset % 3600) / 60
            startOffsetSec = startOffset % 60
            stopDuration = UserDefaults.standard.integer(forKey: "playStopAfterSec")
            stopDurationHour = stopDuration / 3600
            stopDurationMin = (stopDuration % 3600) / 60
            stopDurationSec = stopDuration % 60
        }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            networkCacheSize = await CloudFactory.shared.cache.getCacheSize()
        }
        .toolbar {
            ToolbarItem() {
                NavigationLink(value: HomePath.shop) {
                    Image(systemName: "cart")
                }
            }
        }
    }
}

#Preview {
    @Previewable @State var env = UserEnvObject()
    SettingUIView(env: $env)
}
