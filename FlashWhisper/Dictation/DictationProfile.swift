import SwiftUI
import UniformTypeIdentifiers

nonisolated enum DictationStorage: String, CaseIterable {
    case audioAndText, textOnly, off

    var keepsAudio: Bool { self == .audioAndText }
    var keepsText: Bool { self != .off }

    static var current: Self {
        UserDefaults.standard.string(forKey: SettingsKey.dictationStorage).flatMap(Self.init(rawValue:)) ?? .audioAndText
    }
}

nonisolated struct DictationProfile: Codable, Identifiable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case standard, message, email, code

        var title: LocalizedStringKey {
            switch self {
            case .standard: "Default"
            case .message: "Message"
            case .email: "Email"
            case .code: "Code"
            }
        }
    }

    var id: String
    var name: String
    var style: Style = .standard
    var language = "default"

    static func read(_ data: Data?) -> [Self] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    @MainActor static func current(for bundleID: String?) -> Self {
        let profiles = read(UserDefaults.standard.data(forKey: SettingsKey.appDictationRules))
        return profiles.first { $0.id == bundleID } ?? Self(id: "", name: "")
    }

    func options(defaultLanguage: String?) -> TranscriptionOptions {
        let spoken = language == "default" ? defaultLanguage : (language.isEmpty ? nil : language)
        let clean: Bool? = switch style {
        case .standard: nil
        case .message, .email: true
        case .code: false
        }
        return .init(language: spoken, detectsUnsupportedLanguage: true, cleanSpeech: clean)
    }

    func format(_ input: Transcript, after preceding: String?) -> Transcript {
        guard !input.text.isEmpty, style != .code else { return input }
        var result = input
        result.text = Autocapitalization.apply(to: input.text, after: preceding)
        if !result.segments.isEmpty {
            result.segments[0].text = Autocapitalization.apply(to: result.segments[0].text, after: preceding)
        }
        // Keep punctuation with semantic meaning, including ellipses, questions and initials.
        let ending = result.text.last
        let word = result.text.split(whereSeparator: \.isWhitespace).last ?? ""
        if style == .message, result.text.count > 1, ending == "." || ending == "。",
           !result.text.hasSuffix(".."), word.dropLast().contains(".") == false {
            result.text.removeLast()
            if let last = result.segments.indices.last, result.segments[last].text.last == ending {
                result.segments[last].text.removeLast()
            }
        } else if style == .email, ending?.isLetter == true {
            result.text.append(".")
            if let last = result.segments.indices.last, result.segments[last].text.last == ending {
                result.segments[last].text.append(".")
            }
        }
        return result
    }
}

struct DictationProfilesView: View {
    @AppStorage(SettingsKey.appDictationRules) private var stored = Data()
    @Environment(SpeechModelManager.self) private var models
    @State private var error: String?

    private var rules: [DictationProfile] { DictationProfile.read(stored) }

    var body: some View {
        SettingsSection(
            title: "App preferences",
            footer: "Message drops the final period. Email finishes a sentence with a period. Code keeps the original case. With Cohere, Message and Email also reduce fillers, and Code keeps the original words."
        ) {
            ForEach(rules) { rule in
                HStack {
                    Text(verbatim: rule.name).lineLimit(1).help(rule.id)
                    Spacer()
                    let style = binding(rule, \.style)
                    Picker("Style", selection: style) {
                        ForEach(DictationProfile.Style.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().fixedSize()
                    let language = binding(rule, \.language)
                    Picker("Language", selection: language) {
                        Text("Default language").tag("default")
                        Text("Auto-detect").tag("")
                        ForEach(SpokenLanguage.all(of: models.selectedModel)) { Text(verbatim: $0.name).tag($0.code) }
                        if rule.language != "default", !rule.language.isEmpty,
                           models.selectedModel?.selectableLanguages.contains(rule.language) != true {
                            Text("Auto (\(SpokenLanguage(code: rule.language).name) unavailable)").tag(rule.language)
                        }
                    }.labelsHidden().frame(maxWidth: 150)
                    Button {
                        save(rules.filter { $0.id != rule.id })
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).help("Remove preference")
                }
                .settingsRowPadding()
            }
            SettingsRow(title: "Switch automatically", detail: "Uses the app in front when you start speaking.", error: error) {
                Button("Add App…") { chooseApp() }
            }
        }
    }

    private func binding<T>(_ rule: DictationProfile, _ key: WritableKeyPath<DictationProfile, T>) -> Binding<T> {
        Binding {
            (rules.first { $0.id == rule.id } ?? rule)[keyPath: key]
        } set: { newValue in
            var updated = rules
            guard let index = updated.firstIndex(where: { $0.id == rule.id }) else { return }
            updated[index][keyPath: key] = newValue
            save(updated)
        }
    }

    private func save(_ rules: [DictationProfile]) {
        if let data = try? JSONEncoder().encode(rules) { stored = data }
        error = nil
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier else {
            error = String(localized: "Select an app with a bundle identifier.")
            return
        }
        guard !rules.contains(where: { $0.id == id }) else {
            error = String(localized: "This app is already listed.")
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        let style: DictationProfile.Style = switch id {
        case "com.apple.mail", "com.microsoft.Outlook": .email
        case "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.apple.Terminal": .code
        default: .message
        }
        save(rules + [DictationProfile(id: id, name: name, style: style)])
    }
}
