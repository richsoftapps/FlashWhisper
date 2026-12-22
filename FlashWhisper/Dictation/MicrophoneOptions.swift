//
//  MicrophoneOptions.swift
//  FlashWhisper
//

import Observation
import SwiftUI

/// The microphones connected right now, kept up to date as they come and go.
@Observable
final class ConnectedMicrophones {
    static let shared = ConnectedMicrophones()

    private(set) var all: [AudioDevices.Microphone] = []
    /// Name of the microphone the system records from by default.
    private(set) var defaultName: String?

    private init() {
        refresh()
        AudioDevices.observeInputs {
            Task { @MainActor in ConnectedMicrophones.shared.refresh() }
        }
    }

    /// Whether the microphone with this `uid` was chosen earlier and has been
    /// unplugged since. Empty stands for the system's default.
    func isDisconnected(_ uid: String) -> Bool {
        !uid.isEmpty && !all.contains { $0.uid == uid }
    }

    /// The microphone a recording would use right now if `uid` is chosen.
    func nameInUse(for uid: String) -> String {
        all.first { $0.uid == uid }?.name ?? defaultName ?? String(localized: "No Microphone")
    }

    private func refresh() {
        all = AudioDevices.microphones()
        defaultName = AudioDevices.defaultDevice(.input).flatMap(AudioDevices.name(of:))
    }
}

/// The `Picker` of microphones, for a menu: inline in one of its own, or as a
/// submenu.
struct MicrophoneOptions: View {
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        Picker("Microphone", selection: $microphoneUID) {
            if let name = microphones.defaultName {
                Text("System Default (\(name))").tag("")
            } else {
                Text("System Default").tag("")
            }
            Divider()
            ForEach(microphones.all) { microphone in
                Text(verbatim: microphone.name).tag(microphone.uid)
            }
            if microphones.isDisconnected(microphoneUID) {
                Text("Not Connected").tag(microphoneUID)
            }
        }
    }
}
