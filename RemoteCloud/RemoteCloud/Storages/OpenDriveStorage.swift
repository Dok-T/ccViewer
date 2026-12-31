//
//  OpenDriveStorage.swift
//  RemoteCloud
//

import Foundation
import AuthenticationServices
import os.log
import CoreData
import CryptoKit
import SwiftUI

private struct OpenDriveLoginView: View {
    let authContinuation: CheckedContinuation<Bool, Never>
    let callback: (String, String) async -> Bool
    let onDismiss: () -> Void
    /// signing in again: the account stays the same
    var presetUser: String? = nil

    @State private var ok = false
    @State private var textUser = ""
    @State private var textPass = ""

    var body: some View {
        ZStack {
            Form {
                Section("Username") {
                    TextField("name@example.com", text: $textUser)
                        .disabled(presetUser != nil)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }
                Section {
                    SecureField("Password", text: $textPass)
                        .textContentType(.password)
                } header: {
                    Text("Password")
                } footer: {
                    Text("An account with two-step verification needs an app password.")
                }
                Button("Connect") {
                    if textUser.isEmpty || textPass.isEmpty { return }
                    ok = true
                    Task {
                        authContinuation.resume(returning: await callback(textUser, textPass))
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
        .onAppear {
            if let presetUser { textUser = presetUser }
        }
        .onDisappear {
            if ok { return }
            onDismiss()
        }
    }
}

/// OpenDrive (https://www.opendrive.com)
///
/// API: https://www.opendrive.com/wp-content/uploads/guides/OpenDrive_API_guide.pdf
/// The id of an item is "d:" and the FolderID, or "f:" and the FileId. The root folder is "", "0" at the service.
public class OpenDriveStorage: NetworkStorage {
    public override func getStorageType() -> CloudStorages {
        .OpenDrive
    }

    public convenience init(name: String) {
        self.init()
        service = CloudFactory.getServiceName(service: .OpenDrive)
        storageName = name
    }

    private let apiBase = "https://dev.opendrive.com/api/v1"
    let uploadSemaphore = Semaphore(value: 3)

    // MARK: - session

    /// The session of the signed-in user. Several calls that need a new one wait for the same sign-in.
    private actor Session {
        private var id: String?
        private var signIn: Task<String?, Never>?

        func get(_ login: @escaping @Sendable () async -> String?) async -> String? {
            if let id { return id }
            let task = signIn ?? Task { await login() }
            signIn = task
            let new = await task.value
            if signIn == task {
                signIn = nil
                id = new
            }
            return new
        }

        func set(_ new: String?) {
            id = new
            signIn = nil
        }

        /// The service does not know this session any more
        func drop(_ old: String) {
            if id == old { id = nil }
        }
    }
    private let session = Session()

    private func user() async -> String {
        await getKeyChain(key: "\(storageName ?? "")_accessUsername") ?? ""
    }

    private func currentSession() async -> String? {
        await session.get { [weak self] in
            guard let self, !self.reauthRefused else { return nil }
            let user = await self.user()
            guard user != "", let pass = await self.getKeyChain(key: "\(self.storageName ?? "")_accessPassword"), pass != "" else { return nil }
            switch await self.login(user: user, pass: pass) {
            case .success(let answer):
                return answer.session
            case .failure(let failure):
                // asked again and again, a wrong password locks the account
                self.reauthRefused = failure.refused
                return nil
            }
        }
    }

    private struct LoginFailure: Error {
        var refused: Bool
        var message: String
    }

    private func login(user: String, pass: String) async -> Result<(session: String, account: String), LoginFailure> {
        os_log("%{public}@", log: log, type: .debug, "login(OpenDrive:\(storageName ?? ""))")
        var request = URLRequest(url: URL(string: "\(apiBase)/session/login.json")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["username": user, "passwd": pass])
        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            return .failure(LoginFailure(refused: false, message: NetworkStorage.notReached("OpenDrive")))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let session = OpenDriveStorage.text(json, "SessionID"), session != "" else {
            let message = (json["error"] as? [String: Any])?["message"] as? String
            os_log("%{public}@", log: log, type: .error, "login(OpenDrive:\(storageName ?? "")) \(status) \(message ?? "")")
            return .failure(LoginFailure(refused: status == 401, message: NetworkStorage.notSignedIn("OpenDrive", message ?? "\(status)")))
        }
        if OpenDriveStorage.text(json, "Active2FA") == "1" {
            return .failure(LoginFailure(refused: true, message: String(localized: "This account uses two-step verification. Sign in with an app password.")))
        }
        return .success((session, OpenDriveStorage.text(json, "UserID") ?? ""))
    }

    override func checkToken() async -> Bool {
        await currentSession() != nil
    }

    // MARK: - auth

    private func signIn(_ user: String, _ pass: String) async -> Bool {
        switch await login(user: user, pass: pass) {
        case .success(let answer):
            guard await acceptAccount(answer.account) else { return false }
            guard await setKeyChain(key: "\(storageName ?? "")_accessUsername", value: user),
                  await setKeyChain(key: "\(storageName ?? "")_accessPassword", value: pass) else {
                lastAuthError = String(localized: "Could not save the sign-in.")
                return false
            }
            await saveAccountEmail(user)
            await session.set(answer.session)
            reauthRefused = false
            return true
        case .failure(let failure):
            lastAuthError = failure.message
            return false
        }
    }

    private func showLogin(presetUser: String?, callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void) async -> Bool {
        await withCheckedContinuation { authContinuation in
            Task {
                let presentRet = await withCheckedContinuation { continuation in
                    callback(OpenDriveLoginView(authContinuation: authContinuation, callback: signIn, onDismiss: {
                        authContinuation.resume(returning: false)
                    }, presetUser: presetUser), continuation)
                }
                if !presentRet {
                    authContinuation.resume(returning: false)
                }
            }
        }
    }

    public override func auth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void, webAuthenticationSession: WebAuthenticationSession, selectItem: @escaping () async -> (String, String)?) async -> Bool {
        lastAuthError = nil
        return await showLogin(presetUser: nil, callback: callback)
    }

    public override var canReauth: Bool {
        get async { true }
    }

    public override func needsReauth() async -> Bool {
        reauthRefused
    }

    public override func reauth(callback: @escaping (any View, CheckedContinuation<Bool, Never>) -> Void, webAuthenticationSession: WebAuthenticationSession) async -> ReauthResult {
        lastAuthError = nil
        signedInDifferentAccount = false
        if await showLogin(presetUser: await user(), callback: callback) { return .success }
        if signedInDifferentAccount { return .differentAccount }
        if let lastAuthError { return .failed(lastAuthError) }
        return .cancelled
    }

    public override func logout() async {
        if let id = await session.get({ nil }) {
            var request = URLRequest(url: URL(string: "\(apiBase)/session/logout.json")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["session_id": id])
            _ = try? await URLSession.shared.data(for: request)
        }
        await session.set(nil)
        if let name = storageName {
            for key in ["accessUsername", "accessPassword", "accountId", "accountEmail"] {
                _ = await delKeyChain(key: "\(name)_\(key)")
            }
        }
        await super.logout()
    }

    // MARK: - API call

    /// A value of an answer as text. The service writes numbers sometimes as text, and "FileId" sometimes as "FileID".
    static func text(_ json: [String: Any], _ key: String) -> String? {
        guard let value = json[key] ?? json.first(where: { $0.key.lowercased() == key.lowercased() })?.value else { return nil }
        return value as? String ?? (value as? NSNumber)?.stringValue
    }

    static func number(_ json: [String: Any], _ key: String) -> Int64? {
        text(json, key).flatMap { Int64($0) }
    }

    static func encode(_ value: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// 401: a new session. 423 (a folder in use), 429 and 5xx: wait. Other errors are answers about the request.
    private func check(_ response: URLResponse, _ data: Data, session id: String) async throws {
        guard let http = response as? HTTPURLResponse else { throw RetryError.Retry }
        switch http.statusCode {
        case 200..<300:
            return
        case 401:
            await session.drop(id)
            throw RetryError.Retry
        case 507, 509:
            // the storage is full, or the traffic of the account is used up
            throw RetryError.Failed
        case 408, 423, 429, 500...:
            let wait = min(30, max(1, Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1))
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
            throw RetryError.Retry
        default:
            os_log("%{public}@", log: log, type: .error, "OpenDrive:\(storageName ?? "") \(http.statusCode) \(String(decoding: data.prefix(300), as: UTF8.self))")
            throw RetryError.Failed
        }
    }

    /// A call that answers with a JSON object. `path` and `json` get the session.
    private func call(_ method: String, _ path: @escaping (String) -> String, json: [String: Any]? = nil, semaphore: Semaphore? = nil) async throws -> [String: Any] {
        try await callWithRetry(action: { [self] in
            guard let id = await currentSession() else { throw RetryError.Failed }
            var request = URLRequest(url: URL(string: "\(apiBase)\(path(id))")!)
            request.httpMethod = method
            if var json {
                json["session_id"] = id
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: json)
            }
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { throw RetryError.Retry }
            try await check(response, data, session: id)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }, semaphore: semaphore, maxCall: 10)
    }

    private func post(_ path: String, _ json: [String: Any], semaphore: Semaphore? = nil) async throws -> [String: Any] {
        try await call("POST", { _ in path }, json: json, semaphore: semaphore)
    }

    /// nil when it is not the id of a folder
    private static func folderId(_ id: String) -> String? {
        id == "" ? "0" : id.hasPrefix("d:") ? String(id.dropFirst(2)) : nil
    }

    private static func fileId(_ id: String) -> String? {
        id.hasPrefix("f:") ? String(id.dropFirst(2)) : nil
    }

    static func folder(_ json: [String: Any]) -> ListedItem? {
        guard let id = text(json, "FolderID"), id != "", let name = text(json, "Name") else { return nil }
        return ListedItem(id: "d:\(id)", name: name, folder: true, size: 0, date: date(json))
    }

    static func file(_ json: [String: Any]) -> ListedItem? {
        guard let id = text(json, "FileId"), id != "", let name = text(json, "Name") else { return nil }
        return ListedItem(id: "f:\(id)", name: name, folder: false, size: number(json, "Size") ?? 0, date: date(json))
    }

    private static func date(_ json: [String: Any]) -> Date? {
        number(json, "DateModified").flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil }
    }

    // MARK: - list

    override func listChildren(fileId: String, path: String) async {
        guard let folder = OpenDriveStorage.folderId(fileId) else { return }
        os_log("%{public}@", log: log, type: .debug, "listChildren(OpenDrive:\(storageName ?? "") \(fileId))")
        // without an offset the answer holds all items
        guard let json = try? await call("GET", { "/folder/list.json/\(OpenDriveStorage.encode($0))/\(OpenDriveStorage.encode(folder))" }),
              json["Folders"] != nil || json["Files"] != nil else { return }
        let folders = (json["Folders"] as? [[String: Any]] ?? []).compactMap(OpenDriveStorage.folder)
        let files = (json["Files"] as? [[String: Any]] ?? []).compactMap(OpenDriveStorage.file)
        await replaceChildren(of: fileId, path: path, with: folders + files)
        noteListed(fileId)
    }

    // MARK: - read

    override func readFile(fileId: String, start: Int64? = nil, length: Int64? = nil) async throws -> Data? {
        guard let file = OpenDriveStorage.fileId(fileId) else { return nil }
        let s = start ?? 0
        if let cache = await CloudFactory.shared.cache.getCache(storage: storageName!, id: fileId, offset: s, size: length ?? -1),
           let data = try? Data(contentsOf: cache) {
            return data
        }
        return try? await callWithRetry(action: { [self] in
            os_log("%{public}@", log: log, type: .debug, "readFile(OpenDrive:\(storageName ?? "") \(fileId) \(s) \(length ?? -1)")
            guard let id = await currentSession() else { throw RetryError.Failed }
            var request = URLRequest(url: URL(string: "\(apiBase)/download/file.json/\(OpenDriveStorage.encode(file))?session_id=\(OpenDriveStorage.encode(id))")!)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue("bytes=\(s)-\(length.map { "\(s + $0 - 1)" } ?? "")", forHTTPHeaderField: "Range")
            guard var (data, response) = try? await URLSession.shared.data(for: request) else { throw RetryError.Retry }
            try await check(response, data, session: id)
            if (response as? HTTPURLResponse)?.statusCode == 200, s > 0 || length != nil {
                // the range was ignored and this is the whole file: take the part
                guard s <= data.count else { throw RetryError.Failed }
                data = data.subdata(in: Int(s)..<(length.map { min(Int(s + $0), data.count) } ?? data.count))
            }
            if let length, data.count != length { throw RetryError.Retry }
            await CloudFactory.shared.cache.saveCache(storage: storageName!, id: fileId, offset: s, data: data)
            return data
        })
    }

    public override func getRaw(fileId: String) async -> RemoteItem? {
        await NetworkRemoteItem(storage: storageName ?? "", id: fileId)
    }

    public override func getRaw(path: String) async -> RemoteItem? {
        await NetworkRemoteItem(path: path)
    }

    // MARK: - edit

    private func cached(_ fileId: String, in context: NSManagedObjectContext) -> RemoteData? {
        let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
        request.predicate = NSPredicate(format: "id == %@ && storage == %@", fileId, storageName ?? "")
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    /// Writes an item of an answer into the cache, over the one with the id `old`
    private func save(_ item: ListedItem, over old: String?, parentId: String, parentPath: String) async {
        let context = CloudFactory.shared.data.backgroundContext
        await context.perform { [self] in
            store(item, over: cached(old ?? item.id, in: context) ?? cached(item.id, in: context), parentId: parentId, parentPath: parentPath, in: context)
            try? context.save()
        }
    }

    /// The id and path of the folder that holds an item
    private func place(of fileId: String) async -> (parent: String, parentPath: String)? {
        let context = CloudFactory.shared.data.backgroundContext
        return await context.perform { [self] in
            guard let item = cached(fileId, in: context), let parent = item.parent else { return nil }
            return (parent, item.path?.components(separatedBy: "/").dropLast().joined(separator: "/") ?? "")
        }
    }

    public override func makeFolder(parentId: String, parentPath: String, newname: String) async -> String? {
        guard let parent = OpenDriveStorage.folderId(parentId) else { return nil }
        os_log("%{public}@", log: log, type: .debug, "makeFolder(OpenDrive:\(storageName ?? "") \(parentId) \(newname))")
        // without folder_is_public a folder in the root can be opened by everyone who has its link
        guard let json = try? await post("/folder.json", [
            "folder_name": newname, "folder_sub_parent": parent, "folder_is_public": 0,
            "folder_public_upl": 0, "folder_public_display": 0, "folder_public_dnl": 0,
        ]), let folder = OpenDriveStorage.folder(json) else { return nil }
        await save(folder, over: nil, parentId: parentId, parentPath: parentPath)
        return folder.id
    }

    override func deleteItem(fileId: String) async -> Bool {
        os_log("%{public}@", log: log, type: .debug, "deleteItem(OpenDrive:\(storageName ?? "") \(fileId))")
        // to the trash of OpenDrive, where the user can restore it
        if fileId != "", let folder = OpenDriveStorage.folderId(fileId) {
            guard (try? await post("/folder/trash.json", ["folder_id": folder])) != nil else { return false }
        } else if let file = OpenDriveStorage.fileId(fileId) {
            guard (try? await post("/file/trash.json", ["file_id": file])) != nil else { return false }
        } else {
            return false
        }
        let context = CloudFactory.shared.data.backgroundContext
        await context.perform { [self] in
            if let item = cached(fileId, in: context) {
                OpenDriveStorage.cascadeDelete(item: item, in: context)
            }
            try? context.save()
        }
        await CloudFactory.shared.cache.remove(storage: storageName!, id: fileId)
        return true
    }

    override func renameItem(fileId: String, newname: String) async -> String? {
        guard fileId != "", let (parent, parentPath) = await place(of: fileId) else { return nil }
        os_log("%{public}@", log: log, type: .debug, "renameItem(OpenDrive:\(storageName ?? "") \(fileId) \(newname))")
        let item: ListedItem?
        if let folder = OpenDriveStorage.folderId(fileId) {
            item = (try? await post("/folder/rename.json", ["folder_id": folder, "folder_name": newname])).flatMap(OpenDriveStorage.folder)
        } else if let file = OpenDriveStorage.fileId(fileId) {
            item = (try? await post("/file/rename.json", ["file_id": file, "new_file_name": newname])).flatMap(OpenDriveStorage.file)
        } else {
            item = nil
        }
        guard let item else { return nil }
        await save(item, over: fileId, parentId: parent, parentPath: parentPath)
        await relistIfFolder(item, path: "\(parentPath)/\(item.name)")
        await CloudFactory.shared.cache.remove(storage: storageName!, id: fileId)
        return item.id
    }

    override func moveItem(fileId: String, fromParentId: String, toParentId: String) async -> String? {
        guard fromParentId != toParentId, fileId != "", let target = OpenDriveStorage.folderId(toParentId) else { return nil }
        os_log("%{public}@", log: log, type: .debug, "moveItem(OpenDrive:\(storageName ?? "") \(fileId) \(fromParentId) \(toParentId))")
        var targetPath = "\(storageName ?? ""):"
        if toParentId != "" {
            guard let path = await getParentPath(parentId: toParentId) else { return nil }
            targetPath = path
        }
        let item: ListedItem?
        if let folder = OpenDriveStorage.folderId(fileId) {
            item = (try? await post("/folder/move_copy.json", ["folder_id": folder, "dst_folder_id": target, "move": "true"])).flatMap(OpenDriveStorage.folder)
        } else if let file = OpenDriveStorage.fileId(fileId) {
            item = (try? await post("/file/move_copy.json", ["src_file_id": file, "dst_folder_id": target, "move": "true", "overwrite_if_exists": "false"]))
                .flatMap(OpenDriveStorage.file)
        } else {
            item = nil
        }
        guard let item else { return nil }
        await save(item, over: fileId, parentId: toParentId, parentPath: targetPath)
        await relistIfFolder(item, path: "\(targetPath)/\(item.name)")
        await CloudFactory.shared.cache.remove(storage: storageName!, id: fileId)
        return item.id
    }

    /// The cached paths of what is in a renamed or moved folder are old
    private func relistIfFolder(_ item: ListedItem, path: String) async {
        if item.folder { await listChildren(fileId: item.id, path: path) }
    }

    override func changeTime(fileId: String, newdate: Date) async -> String? {
        guard let file = OpenDriveStorage.fileId(fileId) else { return nil }
        os_log("%{public}@", log: log, type: .debug, "changeTime(OpenDrive:\(storageName ?? "") \(fileId) \(newdate))")
        let seconds = Int64(newdate.timeIntervalSince1970)
        guard (try? await call("PUT", { _ in "/file/filesettings.json" }, json: ["file_id": file, "file_modification_time": "\(seconds)"])) != nil else { return nil }
        let context = CloudFactory.shared.data.backgroundContext
        await context.perform { [self] in
            cached(fileId, in: context)?.mdate = Date(timeIntervalSince1970: Double(seconds))
            try? context.save()
        }
        return fileId
    }

    // MARK: - upload

    /// Is a file of this name in the list of the folder?
    private func isListed(_ name: String, in parentId: String) async -> Bool {
        let storage = storageName ?? ""
        let context = CloudFactory.shared.data.backgroundContext
        return await context.perform {
            let request = NSFetchRequest<RemoteData>(entityName: "RemoteData")
            request.predicate = NSPredicate(format: "parent == %@ && storage == %@ && name == %@ && folder == NO", parentId, storage, name)
            request.fetchLimit = 1
            return ((try? context.fetch(request)) ?? []).isEmpty == false
        }
    }

    /// The API guide says that 12 MiB is taken with every speed limit of an account. This stays below.
    private static let chunkSize = 8 * 1024 * 1024

    override func uploadFile(parentId: String, uploadname: String, target: URL, progress: ((Int64, Int64) async throws -> Void)? = nil) async throws -> String? {
        defer {
            try? FileManager.default.removeItem(at: target)
        }
        guard let folder = OpenDriveStorage.folderId(parentId) else { return nil }
        os_log("%{public}@", log: log, type: .debug, "uploadFile(OpenDrive:\(storageName ?? "") \(uploadname) -> \(parentId) \(target))")
        let handle = try FileHandle(forReadingFrom: target)
        defer {
            try? handle.close()
        }
        let size = Int64(try handle.seekToEnd())
        try handle.seek(toOffset: 0)
        try await progress?(0, size)

        // a file with this name gets a new version
        var isNew = true
        let wasListed = await isListed(uploadname, in: parentId)
        var created: [String: Any]
        do {
            created = try await post("/upload/create_file.json", ["folder_id": folder, "file_name": uploadname, "file_size": size], semaphore: uploadSemaphore)
        } catch RetryError.Failed {
            isNew = false
            created = try await post("/upload/create_file.json", ["folder_id": folder, "file_name": uploadname, "file_size": size, "open_if_exists": 1], semaphore: uploadSemaphore)
        }
        guard let file = OpenDriveStorage.text(created, "FileId"), file != "" else { return nil }
        do {
            let opened = try await post("/upload/open_file_upload.json", ["file_id": file, "file_size": size], semaphore: uploadSemaphore)
            guard let location = OpenDriveStorage.text(opened, "TempLocation"), location != "" else { throw RetryError.Failed }

            var hash = Insecure.MD5()
            var offset: Int64 = 0
            while offset < size {
                try Task.checkCancellation()
                guard let chunk = try handle.readPart(upToCount: OpenDriveStorage.chunkSize), !chunk.isEmpty else { throw CocoaError(.fileReadUnknown) }
                hash.update(data: chunk)
                try await uploadChunk(chunk, file: file, location: location, offset: offset)
                offset += Int64(chunk.count)
                try await progress?(offset, size)
            }
            let md5 = hash.finalize().map { String(format: "%02x", $0) }.joined()
            let closed = try await post("/upload/close_file_upload.json", ["file_id": file, "file_size": size, "temp_location": location, "file_hash": md5], semaphore: uploadSemaphore)
            let done = OpenDriveStorage.text(closed, "FileId") ?? file
            // Without the first answer it is not known who made the file: a try that was cut off may have.
            if isNew || !wasListed {
                _ = try await post("/file/access.json", ["file_id": done, "file_ispublic": 0], semaphore: uploadSemaphore)
            }
            let old = isNew ? nil : "f:\(file)"
            if let old { await CloudFactory.shared.cache.remove(storage: storageName!, id: old) }
            let item = ListedItem(id: "f:\(done)", name: OpenDriveStorage.text(closed, "Name") ?? uploadname, folder: false, size: size,
                                  date: OpenDriveStorage.file(closed)?.date ?? Date())
            await save(item, over: old, parentId: parentId, parentPath: await getParentPath(parentId: parentId) ?? "")
            return item.id
        } catch {
            // an unfinished new file must not stay there as if it was stored
            if isNew {
                let request = Task.detached { [self] in try? await post("/file/trash.json", ["file_id": file]) }
                _ = await request.value
            }
            throw error
        }
    }

    private func uploadChunk(_ chunk: Data, file: String, location: String, offset: Int64) async throws {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file_data\"; filename=\"chunk\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body.append(chunk)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let form = body
        let end = offset + Int64(chunk.count)
        try await callWithRetry(action: { [self] in
            guard let id = await currentSession() else { throw RetryError.Failed }
            let query = "temp_location=\(OpenDriveStorage.encode(location))&chunk_offset=\(offset)&chunk_size=\(chunk.count)"
            var request = URLRequest(url: URL(string: "\(apiBase)/upload/upload_file_chunk2.json/\(OpenDriveStorage.encode(id))/\(OpenDriveStorage.encode(file))?\(query)")!)
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            // an account with a speed limit answers late
            request.timeoutInterval = 900
            guard let (data, response) = try? await URLSession.shared.upload(for: request, from: form) else { throw RetryError.Retry }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if (response as? HTTPURLResponse)?.statusCode == 400,
               let message = (json["error"] as? [String: Any])?["message"] as? String, message.contains("uploaded=\(end),") {
                // the chunk had arrived, only its answer was lost
                return
            }
            try await check(response, data, session: id)
            guard OpenDriveStorage.number(json, "TotalWritten") == Int64(chunk.count) else { throw RetryError.Failed }
        }, semaphore: uploadSemaphore, maxCall: 10)
    }
}
