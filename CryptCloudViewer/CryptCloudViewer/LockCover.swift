//
//  LockCover.swift
//  CryptCloudViewer
//

import SwiftUI
import UIKit

/// The app lock when the app comes back from the background.
///
/// It is a window above everything, sheets and players included. The views below stay as they are, so
/// background playback, uploads and the current folder survive a lock. It is put up while the app goes to the
/// background, which also keeps the content out of the picture in the app switcher.
@MainActor
final class LockCover {
    static let shared = LockCover()
    
    /// UserDefaults key: true to stay unlocked until the app is closed
    static let keepUnlockedKey = "keepUnlockedInBackground"
    
    private var windows: [UIWindow] = []
    var isShown: Bool { !windows.isEmpty }
    
    private init() {}
    
    func appDidEnterBackground() {
        // at the launch the lock is already there (ContentView)
        guard windows.isEmpty, !UserStateObject.shared.locked,
              !UserDefaults.standard.bool(forKey: LockCover.keepUnlockedKey),
              UserStateObject.shared.isPassworded else {
            return
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            let locked = Binding<Bool>(get: { true }, set: { value in
                if !value {
                    LockCover.shared.remove()
                }
            })
            window.rootViewController = UIHostingController(rootView: ProtectUIView(locked: locked, startsInBackground: true))
            window.makeKeyAndVisible()
            // drawn now: the system takes the picture for the app switcher right after this
            window.layoutIfNeeded()
            windows.append(window)
        }
    }
    
    private func remove() {
        for window in windows {
            window.isHidden = true
            window.rootViewController = nil
            window.windowScene?.windows.first(where: { $0 !== window && !$0.isHidden })?.makeKey()
        }
        windows = []
    }
}
