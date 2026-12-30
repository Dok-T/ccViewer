//
//  FilesApp.swift
//  CryptCloudViewer
//

import FileProvider
import Foundation
import Observation

import RemoteCloud

/// The calls to the system. Their answers come on a queue of the system, so nothing here belongs to the main actor.
nonisolated private enum FilesDomains {
    static func all() async throws -> [NSFileProviderDomain] {
        try await withCheckedThrowingContinuation { continuation in
            NSFileProviderManager.getDomainsWithCompletionHandler { @Sendable domains, error in
                if let error {
                    continuation.resume(throwing: error)
                }
                else {
                    continuation.resume(returning: domains)
                }
            }
        }
    }
    
    static func add(_ domain: NSFileProviderDomain) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSFileProviderManager.add(domain) { @Sendable error in
                if let error {
                    continuation.resume(throwing: error)
                }
                else {
                    continuation.resume()
                }
            }
        }
    }
    
    static func remove(_ domain: NSFileProviderDomain) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSFileProviderManager.remove(domain) { @Sendable error in
                if let error {
                    continuation.resume(throwing: error)
                }
                else {
                    continuation.resume()
                }
            }
        }
    }
    
    /// The system asks the extension what has changed
    static func signal(_ domain: NSFileProviderDomain) {
        NSFileProviderManager(for: domain)?.signalEnumerator(for: .workingSet) { @Sendable _ in }
    }
    
    /// The system tries again what the extension could not do without the new sign-in
    static func signInWorks(_ domain: NSFileProviderDomain) {
        NSFileProviderManager(for: domain)?.signalErrorResolved(NSFileProviderError(.notAuthenticated)) { @Sendable _ in }
    }
}

/// Which locations are shown in the Files app. FilesExtension does the work there, in a process of its own.
@MainActor
@Observable
final class FilesApp {
    static let shared = FilesApp()
    
    private static let key = "filesAppLocations"
    
    /// The names of the locations that the user turned on
    private(set) var chosen: Set<String> {
        didSet {
            UserDefaults.standard.set(chosen.sorted(), forKey: Self.key)
        }
    }
    /// Those that the user has turned off in the Files app itself
    private(set) var turnedOff: Set<String> = []
    private(set) var problem: String?
    private(set) var isWorking = false
    
    /// false when this copy of the app was signed without an app group: then the extension cannot get the sign-ins
    let isPossible = FilesAccess.group != nil
    
    private var last: Task<Void, Never>?
    
    private init() {
        chosen = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }
    
    func show(_ location: String, _ isShown: Bool) async {
        if isShown {
            chosen.insert(location)
        }
        else {
            chosen.remove(location)
        }
        await update()
    }
    
    func locationWasRenamed(from old: String, to new: String) async {
        guard !chosen.isEmpty else { return }
        if chosen.remove(old) != nil {
            chosen.insert(new)
        }
        await update()
    }
    
    func locationsWereRemoved(_ names: [String]) async {
        guard !chosen.isEmpty else { return }
        chosen.subtract(names)
        await update()
    }
    
    func hideAll() async {
        chosen = []
        await update()
    }
    
    /// After a new sign-in to a location, or a new password of an encrypted folder
    func signInWasChanged() async {
        guard !chosen.isEmpty else { return }
        await update()
        for domain in (try? await FilesDomains.all()) ?? [] {
            FilesDomains.signInWorks(domain)
            FilesDomains.signal(domain)
        }
    }
    
    func lookForChanges() {
        guard !chosen.isEmpty else { return }
        Task {
            for domain in (try? await FilesDomains.all()) ?? [] {
                FilesDomains.signal(domain)
            }
        }
    }
    
    /// Makes the Files app show what is chosen, one call after the other
    func update() async {
        let previous = last
        let task = Task {
            await previous?.value
            await apply()
        }
        last = task
        await task.value
    }
    
    private func apply() async {
        guard isPossible else { return }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do {
            let present = try await FilesDomains.all()
            guard !(present.isEmpty && chosen.isEmpty && FilesAccess.sharedLocations.isEmpty) else { return }
            // Without the list of the locations it is not known which ones are gone
            guard let usable = await FilesAccess.usableLocations() else { return }
            if !chosen.isSubset(of: usable) {
                chosen.formIntersection(usable)
            }
            let wanted = Dictionary(uniqueKeysWithValues: chosen.map { (FilesAccess.domainIdentifier(for: $0), $0) })
            for domain in present where wanted[domain.identifier.rawValue] == nil {
                try await FilesDomains.remove(domain)
            }
            // also when nothing is chosen: that takes the sign-ins back
            guard await FilesAccess.share(chosen) else {
                problem = String(localized: "The Files app could not get the sign-in of a location. Try again.")
                return
            }
            let known = Set(present.map(\.identifier.rawValue))
            for (id, name) in wanted where !known.contains(id) {
                try await FilesDomains.add(NSFileProviderDomain(identifier: NSFileProviderDomainIdentifier(rawValue: id), displayName: name))
            }
            turnedOff = Set(try await FilesDomains.all().filter { !$0.userEnabled }.compactMap { wanted[$0.identifier.rawValue] })
        }
        catch {
            problem = error.localizedDescription
        }
    }
}
