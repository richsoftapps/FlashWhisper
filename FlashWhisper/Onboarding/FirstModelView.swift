import SwiftUI

/// Pick by language first. No microphone, clipboard, or accessibility access is needed here.
struct FirstModelView: View {
    @Environment(SpeechModelManager.self) private var manager
    @Binding var language: String
    @State private var choice = ""
    @State private var ready = false
    let onContinue: () -> Void

    private var candidates: [SpeechModel] { manager.firstModels(for: language) }

    private var languages: [SpokenLanguage] {
        Set(manager.models.flatMap(\.selectableLanguages)).map { SpokenLanguage(code: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The rest of the setup does not need the model, which is put in use by
    /// itself once it is there.
    private var continueButton: some View {
        Button("Continue While It Downloads", action: onContinue)
            .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
            .keyboardShortcut(.defaultAction)
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform").font(.system(size: 42)).foregroundStyle(OnboardingStyle.accent)
            Text("What language do you speak?").font(.title.bold())
            Text("FlashWhisper downloads a model for it once. After that, transcription works offline.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if ready, let first = candidates.first {
                let model = candidates.first { $0.id == choice } ?? first
                let state = manager.installState(of: model)
                VStack(spacing: 16) {
                    Picker("Spoken language", selection: $language) {
                        Text("Auto-detect").tag("")
                        ForEach(languages) { Text(verbatim: $0.name).tag($0.code) }
                    }
                    .onChange(of: language) { choice = "" }
                    Picker("Model", selection: Binding(get: { model.id }, set: { choice = $0 })) {
                        ForEach(candidates) { item in
                            Text(verbatim: item.name).tag(item.id)
                        }
                    }
                    if model.id == first.id {
                        Label("Recommended", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Text(verbatim: "\(model.summary) · \(model.downloadSize.formatted(.byteCount(style: .file)))")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(20)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                .disabled(manager.installStates.values.contains { value in
                    switch value {
                    case .downloading, .preparing: true
                    default: false
                    }
                })

                switch state {
                case .installed:
                    Button("Continue") {
                        manager.selectedModelID = model.id
                        UserDefaults.standard.set(language, forKey: SettingsKey.dictationLanguage)
                        onContinue()
                    }
                    .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
                    .keyboardShortcut(.defaultAction)
                case .preparing:
                    ProgressView("Preparing the model…")
                    continueButton
                case .downloading(let progress):
                    ProgressView(value: progress) { Text("Downloading…") } currentValueLabel: {
                        Text(progress, format: .percent)
                    }
                    continueButton
                    Button("Cancel Download") { manager.cancelDownload(of: model) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                case .notInstalled, .failed:
                    if case .failed(let message) = state {
                        Text(verbatim: message).foregroundStyle(.orange).lineLimit(4).textSelection(.enabled)
                    }
                    Button("Download Model") {
                        choice = model.id
                        // Now, as setup can be left while it downloads.
                        UserDefaults.standard.set(language, forKey: SettingsKey.dictationLanguage)
                        manager.download(model)
                    }
                    .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                ProgressView()
            }
        }
        .frame(width: 396)
        // Clear of the button at the bottom of the window.
        .padding(.bottom, 24)
        .task {
            await manager.refresh()
            if !languages.contains(where: { $0.code == language }) { language = "" }
            for model in manager.models {
                switch manager.installState(of: model) {
                case .downloading, .preparing:
                    if !model.selectableLanguages.contains(language) { language = "" }
                    choice = model.id
                default: break
                }
            }
            ready = true
        }
    }
}

extension SpeechModelManager {
    /// Prefer an installed model, then a compact model for the chosen language.
    /// Automatic detection starts with the multilingual Whisper model.
    func firstModels(for language: String) -> [SpeechModel] {
        func priority(_ model: SpeechModel) -> Int {
            if installState(of: model) == .installed { return model == selectedModel ? 0 : 1 }
            if language.isEmpty && model.engineID == WhisperKitEngine.engineID { return 2 }
            if model.languages.count == 1 && !language.isEmpty { return 3 }
            if model.engineID == CohereEngine.engineID && model.staysLoaded { return 4 }
            return model.languages.isEmpty ? 5 : 6
        }
        return models.filter { language.isEmpty || $0.selectableLanguages.contains(language) }
            .sorted { (priority($0), $0.downloadSize) < (priority($1), $1.downloadSize) }
    }
}
