//
//  PhotoBackupUIView.swift
//  CryptCloudViewer
//

import SwiftUI
import UIKit

import RemoteCloud

struct PhotoBackupUIView: View {
    @Bindable private var backup = PhotoBackup.shared
    @State private var locations: [String] = []
    @State private var accessDenied = false
    @State private var confirmForget = false
    @State private var checking = false
    @State private var nothingToDelete = false
    
    private let sizes: [Int64] = [50, 100, 250, 500, 1000, 2000, 4000].map { $0 * 1_000_000 }
    
    private var example: String {
        let settings = backup.settings
        let date = Date()
        guard let folders = NamePattern(settings.folder).folders(date: date, device: settings.device, name: "IMG_0001") else {
            return String(localized: "\(settings.folder) is not the path of a folder.")
        }
        let file = NamePattern(settings.fileName).file(date: date, device: settings.device, original: "IMG_0001.HEIC")
        return (folders + [file]).joined(separator: "/")
    }
    
    var body: some View {
        Form {
            Section {
                Toggle("Back up photos automatically", isOn: Binding(get: { backup.settings.isOn }, set: { turn($0) }))
                    .disabled(backup.settings.location.isEmpty)
                Picker("Location", selection: $backup.settings.location) {
                    if !locations.contains(backup.settings.location) {
                        Text(verbatim: backup.settings.location).tag(backup.settings.location)
                    }
                    ForEach(locations, id: \.self) { name in
                        Text(verbatim: name).tag(name)
                    }
                }
            } footer: {
                Text("Photos are saved while the app is open, and from time to time in the background when iOS allows it. Files of the location are never replaced or deleted.")
            }
            
            if backup.settings.isOn {
                status
            }
            
            Section {
                LabeledContent("Folder") {
                    TextField("Folder", text: $backup.settings.folder)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("File name") {
                    TextField("File name", text: $backup.settings.fileName)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Device name") {
                    TextField("Device name", text: $backup.settings.device)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("Names")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Placeholders: \(NamePattern.placeholders.joined(separator: " "))")
                    Text("Example: \(example)")
                }
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            
            Section("What to save") {
                Toggle("Photos", isOn: $backup.settings.photos)
                Toggle("Videos", isOn: $backup.settings.videos)
                Toggle("Only new ones", isOn: Binding(get: { backup.settings.since != nil }, set: { backup.settings.since = $0 ? Date() : nil }))
                if let since = backup.settings.since {
                    DatePicker("Taken after", selection: Binding(get: { since }, set: { backup.settings.since = $0 }))
                }
                Picker("Largest file", selection: $backup.settings.maxSize) {
                    Text("No limit").tag(Int64(0))
                    ForEach(sizes, id: \.self) { size in
                        Text(verbatim: size.formatted(.byteCount(style: .file))).tag(size)
                    }
                }
                Toggle("Only over Wi-Fi", isOn: $backup.settings.wifiOnly)
            }
            
            Section {
                Button(role: .destructive) {
                    freeSpace()
                } label: {
                    HStack {
                        Text("Free up space")
                        if checking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(checking || backup.isRunning || backup.settings.location.isEmpty)
                Button("Back up everything again") {
                    confirmForget = true
                }
                .disabled(backup.settings.location.isEmpty)
            } footer: {
                Text("\"Free up space\" looks up which photos are completely stored in the location and deletes them from this device. iOS asks you first, and keeps them in \"Recently Deleted\" for 30 days. If you use iCloud Photos, they are also deleted from iCloud and your other devices.")
            }
        }
        .navigationTitle("Photo backup")
        .task {
            // the first call waits until the locations are loaded
            guard let order = try? await CloudFactory.shared.syncLocationPreferences().order else { return }
            let storages = await CloudFactory.shared.storageList.get()
            locations = order.filter { storages[$0] != nil }
        }
        .onDisappear {
            backup.settingsAreDone()
        }
        .alert("The app may not read your photos. Allow it in the Settings app.", isPresented: $accessDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("There is nothing to delete: no photo of this device is completely stored in the location.", isPresented: $nothingToDelete) {
            Button("OK") {}
        }
        .confirmationDialog("Back up everything again", isPresented: $confirmForget) {
            Button("Back up everything again") {
                Task {
                    await backup.forgetAll()
                    backup.start()
                }
            }
        } message: {
            Text("The app forgets which photos it has saved. Files that are still in the folder under the same name are not saved twice.")
        }
    }
    
    @ViewBuilder
    private var status: some View {
        Section("Status") {
            if backup.isRunning {
                ProgressView(value: Double(backup.done), total: Double(max(backup.total, 1))) {
                    Text("\(backup.done) of \(backup.total)")
                } currentValueLabel: {
                    Text(verbatim: backup.current ?? "")
                }
                Button("Stop", role: .cancel) {
                    backup.stop()
                }
            }
            else {
                if backup.problem == nil, backup.total > 0, backup.done == backup.total {
                    Label("All photos are saved", systemImage: "checkmark.circle")
                }
                Button("Back up now") {
                    backup.start()
                }
            }
            if let problem = backup.problem {
                Label {
                    Text(problem.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
    }
    
    private func turn(_ on: Bool) {
        guard on else {
            backup.settings.isOn = false
            return
        }
        Task {
            if await PhotoBackup.requestAccess() {
                backup.settings.isOn = true
                backup.start()
            }
            else {
                accessDenied = true
            }
        }
    }
    
    private func freeSpace() {
        checking = true
        Task {
            let ids = await backup.photosSafeToDelete()
            if ids.isEmpty {
                nothingToDelete = true
            }
            else {
                _ = await PhotoBackup.delete(ids)
            }
            checking = false
        }
    }
}
