//
//  OnboardingView.swift
//  FlashWhisper
//

import SwiftUI

/// First-run setup asks only for access needed by the chosen workflow.
struct OnboardingView: View {
    /// Called when the user finishes the last step.
    var onFinish: () -> Void

    @State private var step: OnboardingStep = .welcome
    @State private var goal: StartGoal = .dictation
    /// Kept here so it is still chosen after going back and forth.
    @State private var language = Locale.current.language.languageCode?.identifier ?? ""
    @State private var isGoingBack = false
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels

    private func finish(openPicker: Bool = true) {
        UserDefaults.standard.set(goal.rawValue, forKey: SettingsKey.startGoal)
        navigation.selection = goal == .meetings ? .meetings : .home
        onFinish()
        // Without its model yet, a file would only fail.
        if goal == .files && openPicker && speechModels.selectedModel != nil { navigation.importFiles() }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(PermissionsModel.self) private var permissions
    #endif

    var body: some View {
        ZStack {
            OnboardingBackground()

            Group {
                switch step {
                case .welcome:
                    WelcomeView(goal: $goal) { advance() }
                case .model:
                    FirstModelView(language: $language) { advance() }
                case .permissions:
                    PermissionsView(forMeeting: goal == .meetings) { advance() }
                case .microphone:
                    MicrophoneTestView { advance() }
                case .shortcut:
                    ShortcutTestView { advance() }
                }
            }
            .transition(reduceMotion ? .opacity : .onboardingStep(back: isGoingBack))
        }
        .overlay(alignment: .top) {
            if step != .welcome {
                let steps = OnboardingStep.steps(for: goal)
                StepDots(count: steps.count, current: steps.firstIndex(of: step) ?? 0)
                    .padding(.top, 20)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if step != .welcome {
                Button { go(to: step.previous(for: goal), back: true) } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                    .padding(18)
            }
        }
        .overlay(alignment: .topTrailing) {
            if step != .welcome, step != .model { ModelDownloadStatus().padding(18) }
        }
        .overlay(alignment: .bottom) {
            // The tests that follow have their own way past them.
            if step == .model || step == .permissions {
                Button("Set Up Later") { finish(openPicker: false) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 28)
            }
        }
        .frame(width: 520, height: 660)
        .preferredColorScheme(.dark)
        #if DEBUG
        // Leave either test before its microphone or shortcut access changes.
        .onChange(of: permissions.isResettingForTesting, initial: true) {
            if permissions.isResettingForTesting { step = .permissions }
        }
        .disabled(permissions.isResettingForTesting)
        #endif
    }

    private func advance() {
        if let next = step.next(for: goal) { go(to: next) } else { finish() }
    }

    private func go(to next: OnboardingStep, back: Bool = false) {
        isGoingBack = back
        // The step on screen has to know which way it leaves before it does.
        Task {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .smooth(duration: 0.45)) { step = next }
        }
    }
}

/// A page of the first-run setup.
enum OnboardingStep {
    case welcome, model, permissions, microphone, shortcut

    /// What comes after the welcome page, by what the user wants to do first.
    static func steps(for goal: StartGoal) -> [OnboardingStep] {
        switch goal {
        case .dictation: [.model, .permissions, .microphone, .shortcut]
        case .files: [.model]
        case .meetings: [.model, .permissions]
        }
    }

    /// `nil` after the last one.
    func next(for goal: StartGoal) -> OnboardingStep? {
        let steps = Self.steps(for: goal)
        if self == .welcome { return steps.first }
        return steps.firstIndex(of: self).flatMap { $0 + 1 < steps.count ? steps[$0 + 1] : nil }
    }

    func previous(for goal: StartGoal) -> OnboardingStep {
        let steps = Self.steps(for: goal)
        return steps.firstIndex(of: self).flatMap { $0 > 0 ? steps[$0 - 1] : nil } ?? .welcome
    }
}

private extension AnyTransition {
    /// The next step comes in from the right as the last one leaves to the
    /// left, and the other way round when going back.
    static func onboardingStep(back: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: back ? -60 : 60).combined(with: .opacity),
            removal: .offset(x: back ? 60 : -60).combined(with: .opacity)
        )
    }
}

/// The model that is still downloading while the setup goes on.
private struct ModelDownloadStatus: View {
    @Environment(SpeechModelManager.self) private var models

    var body: some View {
        ForEach(models.models) { model in
            switch models.installState(of: model) {
            case .downloading(let progress):
                Text("Model \(progress, format: .percent.precision(.fractionLength(0)))")
                    .monospacedDigit()
                    .help("\(model.name) is downloading")
            case .preparing:
                Text("Preparing model…")
            case .failed:
                Label("Download failed", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Go back to try again, or do so later in Settings.")
            default:
                EmptyView()
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// How far along the steps are. The current one is drawn wider.
private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index == current ? 0.8 : 0.2))
                    .frame(width: index == current ? 18 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

enum StartGoal: String, CaseIterable {
    case dictation, files, meetings

    var title: LocalizedStringKey {
        switch self {
        case .dictation: "Dictate in any app"
        case .files: "Transcribe audio or video"
        case .meetings: "Record a meeting"
        }
    }

    var symbol: String {
        switch self {
        case .dictation: "mic"
        case .files: "doc.badge.plus"
        case .meetings: "person.2"
        }
    }
}

private struct WelcomeView: View {
    @Binding var goal: StartGoal
    var onGetStarted: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 76, height: 76)
            Text(verbatim: "FlashWhisper")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Text("What would you like to do first?")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))

            VStack(spacing: 10) {
                ForEach(StartGoal.allCases, id: \.self) { choice in
                    Button {
                        goal = choice
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: choice.symbol).frame(width: 24)
                            Text(choice.title).fontWeight(.medium)
                            Spacer()
                            Image(systemName: goal == choice ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(goal == choice ? OnboardingStyle.accent : Color.gray)
                        }
                        .padding(18)
                        .background(.white.opacity(goal == choice ? 0.13 : 0.05), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 28)
            .frame(width: 380)
            Text(goal == .files ? "No microphone or Accessibility access needed." : "Your audio is processed on this Mac.")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 10)
            Spacer()

            Button("Get Started", action: onGetStarted)
                .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 64)
        }
        .padding(.horizontal, 24)
    }
}

enum OnboardingStyle {
    /// Marks what has worked, and the key to press.
    static let accent = Color.accentColor
}

struct OnboardingBackground: View {
    var body: some View {
        Color(red: 0.12, green: 0.12, blue: 0.13)
            .ignoresSafeArea()
    }
}

struct OnboardingButtonStyle: ButtonStyle {
    let isPrimary: Bool
    var isLarge = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: isLarge ? 14 : 12, weight: .semibold))
            .foregroundStyle(isPrimary ? .black : .white)
            .padding(.horizontal, isLarge ? 20 : 13)
            .frame(minWidth: 68, minHeight: isLarge ? 44 : 30)
            .background(.white.opacity(isPrimary ? 1 : 0.12), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

#Preview {
    OnboardingView(onFinish: {})
        .environment(PermissionsModel())
        .environment(AppNavigation())
        .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine()]))
}
