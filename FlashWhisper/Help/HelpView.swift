//
//  HelpView.swift
//  FlashWhisper
//

import SwiftUI

/// The Help page: how each part works, with the way to its settings. Laid out
/// like the release notes.
struct HelpView: View {
    @Environment(AppNavigation.self) private var navigation
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Help") {
                Text("How FlashWhisper works")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    dictation
                    Divider()
                    HelpTopic("Text not inserted") {
                        Text("FlashWhisper needs Accessibility access to type in other apps. Without it, the text is copied for you to paste.")
                        Text("Text is also held back if you switch to another app before it is ready. Put the cursor where you want it and paste the last dictation.")
                        shortcutRow(.pasteLast)
                    } actions: {
                        Button("Permissions…") { navigation.openSettings(.permissions) }
                    }
                    Divider()
                    HelpTopic("Recordings") {
                        Text("Press the record button on Home to record your microphone. When you stop, the recording is transcribed and listed there. The others in a call are only on recordings made in Meetings.")
                        shortcutRow(.toggleRecording)
                    } actions: {
                        Button("Open Home") { navigation.selection = .home }
                    }
                    Divider()
                    HelpTopic("Files") {
                        Text("Drop audio or video files anywhere on the window, or choose them with ⌘O. A long transcription can be paused and picked up later.")
                    } actions: {
                        Button("Transcribe Files…") { navigation.importFiles() }
                    }
                    Divider()
                    HelpTopic("Meetings") {
                        Text("Press Record Meeting on the Meetings page to record your microphone and the sound of the call. The transcript shows who said what when the meeting ends.")
                        Text("A recording ends by itself after 10 minutes without speech.")
                        Text("FlashWhisper can also offer to record when a call starts, and show the meetings in your calendar. Let the others know that you are recording.")
                    } actions: {
                        Button("Open Meetings") { navigation.selection = .meetings }
                        Button("Meeting Settings…") { navigation.openSettings(.meetings) }
                    }
                    Divider()
                    HelpTopic("Models and language") {
                        Text("Models run on this Mac and work offline once downloaded. They differ in size and in the languages they know.")
                        Text("If text comes out in the wrong language, choose yours instead of Auto-detect. A recording you already have can be transcribed again with another model or language.")
                    } actions: {
                        Button("Models…") { navigation.openSettings(.models) }
                        Button("Language…") { navigation.openSettings(.dictation) }
                    }
                    Divider()
                    HelpTopic("Your recordings") {
                        Text("Text and audio stay on this Mac. You can keep the text only, keep no dictations at all, or have older audio deleted.")
                        Text("Dictations without speech are deleted after \(RecordingCleaner.daysWithoutText) days.")
                    } actions: {
                        Button("Storage…") { navigation.openSettings(.storage) }
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var dictation: some View {
        HelpTopic("Dictation") {
            if let primary = shortcuts.primary {
                Text(primary.isHeld
                    ? "Put the cursor where you want the text, hold the shortcut and talk. Release it to insert the text."
                    : "Put the cursor where you want the text, press the shortcut and talk. Press it again to insert the text.")
            } else {
                Text("Set a shortcut to dictate into any app.")
            }
            if shortcuts.primary?.isHeld == true, shortcuts.tapsToDictate {
                Text("For longer texts, tap the shortcut to start and tap it again to stop, for up to 20 minutes.")
            }
            VStack(alignment: .leading, spacing: 6) {
                if shortcuts.primary != nil { shortcutRow(shortcuts.primary?.isHeld == true ? .pushToTalk : .mouse) }
                shortcutRow(.cancelRecording)
                shortcutRow(.send)
            }
        } actions: {
            Button("Shortcuts…") { navigation.openSettings(.shortcuts) }
        }
    }

    /// What a shortcut does and its keys, or nothing if the user removed it.
    @ViewBuilder
    private func shortcutRow(_ action: ShortcutAction) -> some View {
        if let shortcut = shortcuts.shortcut(for: action) {
            HStack(spacing: 10) {
                Text(action.title)
                    .foregroundStyle(.primary)
                    .frame(width: 150, alignment: .leading)
                ShortcutKeycaps(shortcut: shortcut)
            }
            .accessibilityElement()
            .accessibilityLabel(Text(action.title))
            .accessibilityValue(Text(verbatim: shortcut.label))
        }
    }
}

/// A subject on the left, what there is to know beside it, and where to go.
private struct HelpTopic<Content: View, Actions: View>: View {
    let title: LocalizedStringKey
    let content: Content
    let actions: Actions

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .frame(width: 110, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                content
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { actions }
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 20)
    }
}

#Preview {
    HelpView()
        .environment(AppNavigation())
        .environment(PermissionsModel())
        .frame(width: 760, height: 700)
}
