//
//  FilesAppUIView.swift
//  CryptCloudViewer
//

import SwiftUI

import RemoteCloud

struct FilesAppUIView: View {
    private let files = FilesApp.shared
    @State private var locations: [String]?
    
    var body: some View {
        Form {
            if files.isPossible {
                choice
            }
            else {
                Section {
                    Text("This copy of the app was signed without an app group. The Files app cannot show its locations.")
                }
            }
        }
        .navigationTitle("Files app")
        .task {
            await files.update()
            guard let order = try? await CloudFactory.shared.syncLocationPreferences().order else { return }
            let usable = await FilesAccess.usableLocations() ?? []
            locations = order.filter { usable.contains($0) }
        }
    }
    
    @ViewBuilder
    private var choice: some View {
        Section {
            if let locations {
                ForEach(locations, id: \.self) { name in
                    Toggle(isOn: Binding(get: { files.chosen.contains(name) }, set: { isShown in
                        Task { await files.show(name, isShown) }
                    })) {
                        VStack(alignment: .leading) {
                            Text(verbatim: name)
                            if files.turnedOff.contains(name) {
                                Text("Turned off in the Files app. Turn it on there: Browse, the button with the three dots, Edit.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .disabled(files.isWorking)
                if locations.isEmpty {
                    Text("There is no location that the Files app can show.")
                        .foregroundStyle(.secondary)
                }
            }
            else {
                ProgressView()
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = files.problem {
                    Text(verbatim: problem)
                        .foregroundStyle(.red)
                }
                Text("The Files app and the file dialogs of other apps show the locations that are turned on. Files can be opened, added, changed, renamed, moved and deleted there.")
                Text("This does not work for Local, which the Files app shows without it, for folders of other apps, for Google Drive, and for encrypted folders on these.")
            }
        }
        Section {
            Text("The lock of this app does not protect these locations in the Files app. iOS keeps the names of their files and copies of opened files on this device, unencrypted by this app, also for encrypted folders.")
        } header: {
            Text("Privacy")
        } footer: {
            Text("When you turn off a location, iOS deletes its copies. Changes that have not been sent yet are lost.")
        }
    }
}
