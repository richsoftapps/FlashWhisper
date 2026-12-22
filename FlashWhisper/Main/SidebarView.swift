//
//  SidebarView.swift
//  FlashWhisper
//

import SwiftUI

struct SidebarView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SidebarItem.primary) { item in
                row(for: item)
            }

            Spacer(minLength: 16)

            // What a recording will use, as one group: where the sound comes
            // from, and what turns it into text.
            VStack(spacing: 0) {
                MicrophoneRow()
                Divider().padding(.leading, 36)
                CurrentModelRow(model: speechModels.selectedModel, loadState: speechModels.loadState) {
                    navigation.openSettings(.models)
                }
                .task { await speechModels.refresh() }
            }
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .padding(.bottom, 10)

            row(for: .whatsNew)
            row(for: .help)
            // Last, where it is in most apps. It opens a sheet, so it is
            // never the selected destination.
            SidebarRow(title: "Settings", symbolName: "gearshape", tint: nil, isSelected: false) {
                navigation.openSettings()
            }
            .help("Settings (⌘,)")

            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                Text(verbatim: "FlashWhisper")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
        }
        .padding(.horizontal, 8)
        // Clears the window's traffic-light buttons.
        .padding(.top, 42)
        .padding(.bottom, 12)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground)
    }

    private func row(for item: SidebarItem) -> some View {
        SidebarRow(
            title: item.title,
            symbolName: item.symbolName,
            tint: item.isPrimary ? item.tint : nil,
            isSelected: navigation.selection == item,
            // Seen from any page: a recording goes on in the background.
            showsRecording: item == .meetings && meetings.isRecording
        ) {
            navigation.selection = item
        }
    }
}

/// Shows which microphone records, and changes it from a menu.
private struct MicrophoneRow: View {
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""

    @State private var microphones: [AudioDevices.Microphone] = []
    /// Name of the microphone the system records from by default.
    @State private var defaultName: String?
    @State private var isHovered = false

    var body: some View {
        Menu {
            Picker("Microphone", selection: $microphoneUID) {
                if let defaultName {
                    Text("System Default (\(defaultName))").tag("")
                } else {
                    Text("System Default").tag("")
                }
                Divider()
                ForEach(microphones) { microphone in
                    Text(verbatim: microphone.name).tag(microphone.uid)
                }
                // Chosen earlier and unplugged since.
                if isDisconnected {
                    Text("Not Connected").tag(microphoneUID)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isDisconnected ? "microphone.slash" : "microphone")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDisconnected ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .frame(width: 20, height: 20)
                // The whole name, on two lines if it has to be, as the
                // model's below.
                Text(verbatim: currentName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(.primary.opacity(isHovered ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering in
            isHovered = hovering
            // Microphones come and go: look again before the menu opens.
            if hovering { refresh() }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .help("Choose the microphone")
    }

    private var isDisconnected: Bool {
        !microphoneUID.isEmpty && !microphones.contains { $0.uid == microphoneUID }
    }

    /// The microphone a recording would use right now.
    private var currentName: String {
        if let chosen = microphones.first(where: { $0.uid == microphoneUID }) { return chosen.name }
        return defaultName ?? String(localized: "No Microphone")
    }

    private func refresh() {
        microphones = AudioDevices.microphones()
        defaultName = AudioDevices.defaultDevice(.input).flatMap(AudioDevices.name(of:))
    }
}

/// Shows which speech model transcribes, and changes it from a menu of the
/// models on disk. Downloading more is a step away, in Settings.
private struct CurrentModelRow: View {
    let model: SpeechModel?
    let loadState: SpeechModelManager.LoadState
    /// Opens the full model list.
    var onManage: () -> Void

    @Environment(SpeechModelManager.self) private var models
    @State private var isHovered = false

    private var installedModels: [SpeechModel] {
        models.models.filter { models.installState(of: $0) == .installed }
    }

    var body: some View {
        Menu {
            if !installedModels.isEmpty {
                // Choosing one here puts it in use everywhere, as in Settings.
                Picker("Transcription Model", selection: Binding { models.selectedModelID } set: { models.selectedModelID = $0 }) {
                    ForEach(installedModels) { model in
                        ModelMenuLabel(model: model).tag(Optional(model.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
            }
            Button(installedModels.isEmpty ? "Download a Model…" : "Manage Models…", action: onManage)
        } label: {
            HStack(spacing: 8) {
                Group {
                    if model != nil, loadState == .loading {
                        ProgressView().controlSize(.mini)
                    } else if let model, !hasProblem {
                        EngineIcon(engineID: model.engineID, size: 16)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }
                .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Group {
                        if let model {
                            // The whole name, on two lines if it has to be.
                            Text(verbatim: model.name)
                        } else {
                            Text("No model selected")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    // A model that is ready needs no words.
                    if model != nil, loadState == .loading {
                        ModelLoadStatusText()
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let status {
                        status
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if model != nil, loadState == .loading {
                        ModelLoadProgressBar()
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(.primary.opacity(isHovered ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isHovered = $0 }
        .help("Choose the transcription model")
    }

    private var hasProblem: Bool {
        if model == nil { return true }
        if case .failed = loadState { return true }
        return false
    }

    /// What is going on with the model, or `nil` when there is nothing to say.
    private var status: Text? {
        guard model != nil else { return Text("Choose one to start") }
        return switch loadState {
        case .loading: Text("Loading…")
        case .failed: Text("Failed to load")
        case .loaded, .unloaded: nil
        }
    }
}

private struct SidebarRow: View {
    let title: LocalizedStringKey
    let symbolName: String
    /// Color of the icon plate, or `nil` for the plain round icon of the
    /// utility rows.
    let tint: Color?
    let isSelected: Bool
    /// Marks the row with a red dot.
    var showsRecording = false
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                Text(title)
                    .font(.system(size: 13, weight: tint == nil ? .regular : .medium))
                    .foregroundStyle(.primary.opacity(isSelected ? 1 : tint == nil ? 0.65 : 0.8))
                Spacer(minLength: 0)
                if showsRecording {
                    Circle()
                        .fill(.red)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("Recording")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, tint == nil ? 4 : 6)
            .background(
                .primary.opacity(isSelected ? 0.12 : isHovered ? 0.06 : 0),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        if let tint {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5.5))
        } else {
            // No plate: the utility rows stay quieter than the destinations.
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(isSelected ? 0.8 : 0.5))
                .frame(width: 20, height: 20)
        }
    }
}

#Preview {
    SidebarView()
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .frame(height: 620)
}
