//
//  DictationViews.swift
//  FlashWhisper
//

import SwiftUI

/// Home's dictation tile: shows that fn starts a dictation, and what is
/// happening while one runs. Clicking it explains how dictation works.
struct DictateTile: View {
    @Environment(DictationController.self) private var dictation
    @State private var isHelpShown = false

    var body: some View {
        HomeTile(
            title: "Dictate",
            subtitle: subtitle,
            symbolName: "mic.fill",
            tint: dictation.phase == .recording ? .red : .blue
        ) {
            isHelpShown = true
        } accessory: {
            switch dictation.phase {
            case .idle:
                Keycap(label: "fn")
            case .recording:
                Waveform(levels: dictation.levels, color: .accentColor)
                    .frame(width: 72, height: 22)
            case .transcribing:
                ProgressView().controlSize(.small)
            }
        }
        .popover(isPresented: $isHelpShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Hold fn in any app and speak. Release it to insert the text at the cursor.")
                    .font(.callout)
                Text("If fn also opens the emoji picker or changes the input source, set “Press 🌐 key to” to “Do Nothing” in System Settings › Keyboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(width: 300)
        }
    }

    private var subtitle: LocalizedStringKey {
        switch dictation.phase {
        case .idle: "Hold fn and speak"
        case .recording: "Listening…"
        case .transcribing: "Transcribing…"
        }
    }
}

/// Whatever needs the user's attention before or after dictating. Shows
/// nothing when all is well.
struct DictationNotices: View {
    /// Opens Settings on the Models pane.
    var onOpenModels: () -> Void

    @Environment(DictationController.self) private var dictation
    @Environment(SpeechModelManager.self) private var speechModels

    var body: some View {
        if speechModels.selectedModel == nil {
            notice("Choose a transcription model before dictating or importing.", symbol: "exclamationmark.triangle.fill", tint: .orange) {
                Button("Choose Model", action: onOpenModels)
            }
        }
        if let error = dictation.lastError {
            notice(LocalizedStringKey(error), symbol: "xmark.octagon.fill", tint: .red)
        }
        if dictation.lastTextIsOnClipboard {
            notice(
                "The text was copied instead of inserted, because FlashWhisper does not have Accessibility access. Press ⌘V to paste it.",
                symbol: "doc.on.clipboard", tint: .orange
            )
        }
    }

    private func notice(
        _ text: LocalizedStringKey, symbol: String, tint: Color, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// One past dictation: its text, the app it went into and how long ago.
struct DictationRow: View {
    let dictation: Dictation
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if dictation.text.isEmpty {
                Text("No voice found in recording")
                    .font(.body)
                    .italic()
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: dictation.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                if !dictation.appName.isEmpty {
                    if let icon = Self.icon(forBundleID: dictation.appBundleID) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 14, height: 14)
                    }
                    Text(verbatim: dictation.appName)
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                }
                // Re-rendered every half minute so "1m ago" keeps counting.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(dictation.createdAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                }
                Spacer(minLength: 8)
                if !dictation.text.isEmpty {
                    CopyButton { dictation.text }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .contextMenu {
            if !dictation.text.isEmpty {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dictation.text, forType: .string)
                }
            }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    /// App icons by bundle identifier, `nil` for an app that is not installed.
    /// Looking one up asks Launch Services, which is too slow to do each time
    /// a row is drawn.
    private static var icons: [String: NSImage?] = [:]

    private static func icon(forBundleID bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        if let cached = icons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            NSWorkspace.shared.icon(forFile: $0.path(percentEncoded: false))
        }
        icons[bundleID] = icon
        return icon
    }
}

extension View {
    /// The rounded, faintly filled panel used for cards on the main pages.
    func cardBackground() -> some View {
        background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }
    }
}
