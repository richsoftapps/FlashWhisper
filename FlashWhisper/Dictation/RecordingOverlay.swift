//
//  RecordingOverlay.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

/// The small floating window shown over every app while dictating.
final class RecordingOverlay {
    private var panel: NSPanel?

    /// Shows, restyles or hides the window to match the controller's phase and
    /// the "Recording window" setting.
    func update(for controller: DictationController) {
        let style = UserDefaults.standard.string(forKey: SettingsKey.recordingWindowStyle)
            .flatMap(RecordingWindowStyle.init(rawValue:)) ?? .classic

        let hasMessage = controller.failure != nil || controller.cancelled != nil || controller.waitingText != nil || controller.unheard != nil
        // "None" leaves out the waveform, not what went wrong.
        guard controller.phase == .idle ? hasMessage : style != .none else {
            panel?.orderOut(nil)
            return
        }

        let panel = panel ?? makePanel()
        self.panel = panel
        let view = NSHostingView(rootView: RecordingOverlayView(controller: controller, style: style))
        panel.contentView = view
        // Only what has a button takes clicks; the rest lets them through.
        panel.ignoresMouseEvents = switch controller.phase {
        case .recording: !controller.isHandsFree
        case .transcribing: false
        case .idle:
            controller.failure == nil && controller.cancelled == nil
                && (controller.waitingText.map { $0 == .onClipboard } ?? (controller.unheard?.reason != .noSound))
        }
        panel.setContentSize(view.fittingSize)
        position(panel)
        panel.orderFrontRegardless()
    }

    /// Whether the pointer is on the message, which is then being read or is
    /// about to be clicked.
    var isPointedAt: Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.insetBy(dx: Self.margin, dy: Self.margin).contains(NSEvent.mouseLocation)
    }

    /// Room for the shadow, which the borderless panel does not draw itself.
    fileprivate static let margin: CGFloat = 24

    private func makePanel() -> NSPanel {
        // Non-activating, so the app being dictated into keeps keyboard focus.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    /// Bottom centre of the screen the pointer is on.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 40))
    }
}

struct RecordingOverlayView: View {
    let controller: DictationController
    let style: RecordingWindowStyle

    var body: some View {
        Group {
            if controller.phase == .idle, let failure = controller.failure {
                FailureMessage(controller: controller, failure: failure, isCompact: style != .classic)
            } else if controller.phase == .idle, controller.cancelled != nil {
                CancelledMessage(controller: controller, isCompact: style != .classic)
            } else if controller.phase == .idle, let text = controller.waitingText {
                WaitingTextMessage(controller: controller, text: text, isCompact: style != .classic)
            } else if controller.phase == .idle, let unheard = controller.unheard {
                UnheardMessage(controller: controller, unheard: unheard, isCompact: style != .classic)
            } else if style == .mini {
                mini
            } else {
                classic
            }
        }
        .padding(RecordingOverlay.margin)
    }

    private var classic: some View {
        VStack(spacing: 0) {
            Group {
                if controller.noMicrophoneSignal {
                    Label("No microphone signal", systemImage: "mic.slash")
                        .foregroundStyle(.white.opacity(0.8))
                } else if controller.phase == .recording {
                    Waveform(levels: controller.levels, color: .white.opacity(0.55), barWidth: 2)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 76)

            HStack(spacing: 8) {
                status
                    .lineLimit(1)
                Spacer(minLength: 12)
                if controller.phase == .transcribing {
                    cancelButton
                } else if controller.isHandsFree {
                    Button(action: controller.finish) {
                        shortcut("Insert", key: ShortcutStore.shared.shortcut(for: controller.startedBy)?.label)
                    }
                    .buttonStyle(.plain)
                    cancelButton
                        .padding(.leading, 6)
                } else {
                    if let started = ShortcutStore.shared.shortcut(for: controller.startedBy) {
                        shortcut("Release to insert", key: started.label)
                    }
                    if let cancel = ShortcutStore.shared.shortcut(for: .cancelRecording) {
                        shortcut("Cancel", key: cancel.label)
                            .padding(.leading, 6)
                    }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .padding(6)
        }
        .frame(width: 420)
        .background(Color(white: 0.07).opacity(0.97), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    }

    /// What is going on. How it is written is only said where that was chosen
    /// for the app.
    @ViewBuilder
    private var status: some View {
        if controller.phase == .transcribing {
            Text("Transcribing…")
        } else if controller.endsSoon {
            Text("Ends within a minute").foregroundStyle(.orange)
        } else {
            HStack(spacing: 6) {
                if controller.profile.style == .standard { Text("Dictate") } else { Text(controller.profile.style.title) }
                if let language = controller.profile.languageName {
                    Text(verbatim: language).foregroundStyle(.white.opacity(0.4))
                }
                if controller.isHandsFree {
                    Text(controller.startDate, style: .timer).monospacedDigit()
                }
            }
        }
    }

    private var cancelButton: some View {
        Button(action: controller.cancel) {
            shortcut("Cancel", key: ShortcutStore.shared.shortcut(for: .cancelRecording)?.label)
        }
        .buttonStyle(.plain)
    }

    private func shortcut(_ title: LocalizedStringKey, key: String?) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if let key {
                Text(verbatim: key)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .fixedSize()
        .contentShape(Rectangle())
    }

    /// The buttons are there when no key is held that would do the same.
    private var mini: some View {
        HStack(spacing: 2) {
            if controller.phase == .transcribing || controller.isHandsFree {
                miniButton("Cancel", symbolName: "xmark", action: controller.cancel)
            }
            miniStatus
                .frame(width: 64)
            if controller.isHandsFree {
                miniButton("Insert", symbolName: "checkmark", action: controller.finish)
            }
        }
        .frame(height: 26)
        .background(.black.opacity(0.88), in: Capsule())
        .overlay {
            Capsule().strokeBorder(controller.endsSoon ? .orange : .white.opacity(0.14))
        }
    }

    private func miniButton(_ title: LocalizedStringKey, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    private var miniStatus: some View {
        Group {
            if controller.noMicrophoneSignal {
                Image(systemName: "mic.slash")
                    .foregroundStyle(.white)
                    .accessibilityLabel("No microphone signal")
            } else if controller.phase == .recording {
                Waveform(levels: controller.levels, barCount: 12)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
            }
        }
    }
}

/// Takes the place of the waveform when a dictation ended without text.
private struct UnheardMessage: View {
    let controller: DictationController
    let unheard: UnheardDictation
    let isCompact: Bool

    var body: some View {
        let isSilent = unheard.reason == .noSound
        HStack(spacing: isCompact ? 8 : 12) {
            Image(systemName: isSilent ? "mic.slash.fill" : "waveform.slash")
                .font(.system(size: isCompact ? 12 : 16, weight: .medium))
                .foregroundStyle(isSilent ? AnyShapeStyle(.orange) : AnyShapeStyle(.white.opacity(0.7)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // The name below says from which microphone, where there is room for it.
                Text(!isSilent ? "Didn't catch that" : isCompact ? "No sound from the microphone" : "No sound heard from")
                    .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                    .foregroundStyle(.white)
                if !isCompact {
                    Text(verbatim: unheard.microphone)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .truncationMode(.middle)
                }
            }
            .lineLimit(1)
            if isSilent {
                if !isCompact { Spacer(minLength: 8) }
                Menu {
                    MicrophoneOptions()
                        .pickerStyle(.inline)
                        .labelsHidden()
                } label: {
                    Text("Change…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: isCompact ? 20 : 26)
                        .background(.white.opacity(0.16), in: Capsule())
                        .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Change Microphone")
            }
        }
        .padding(.leading, isCompact ? 12 : 18)
        .padding(.trailing, isCompact ? (isSilent ? 5 : 12) : (isSilent ? 14 : 18))
        .frame(height: isCompact ? 30 : 60)
        .frame(width: isSilent && !isCompact ? 320 : nil)
        .frame(maxWidth: 360)
        .fixedSize()
        .background(Color(white: 0.07).opacity(0.97), in: RoundedRectangle(cornerRadius: isCompact ? 15 : 18))
        .overlay {
            RoundedRectangle(cornerRadius: isCompact ? 15 : 18).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(isCompact ? 0 : 0.45), radius: 12, y: 6)
        // It must not go away under an open menu.
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            controller.keepUnheard()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            controller.hideUnheard(after: .seconds(1))
        }
        .onAppear {
            let message = isSilent
                ? String(localized: "No sound from the microphone") : String(localized: "Didn't catch that")
            AccessibilityNotification.Announcement(message).post()
        }
    }
}

/// Shown when a dictation failed, with the way out if there is one.
struct FailureMessage: View {
    let controller: DictationController
    let failure: DictationFailure
    let isCompact: Bool

    var body: some View {
        OverlayMessage(
            symbolName: "exclamationmark.triangle.fill", tint: .orange,
            title: failure.title, detail: failure.detail, isCompact: isCompact
        ) {
            switch failure.remedy {
            case .chooseModel:
                OverlayButton(title: "Choose Model", isCompact: isCompact, action: controller.chooseModel)
            case .retry:
                OverlayButton(title: "Try Again", isCompact: isCompact, action: controller.retry)
            case nil:
                EmptyView()
            }
            OverlayDismissButton(isCompact: isCompact, action: controller.dismissMessage)
        }
    }
}

/// Shown when a dictation was cancelled, which a key pressed by mistake does too.
struct CancelledMessage: View {
    let controller: DictationController
    let isCompact: Bool

    var body: some View {
        OverlayMessage(
            symbolName: "xmark.circle", title: String(localized: "Dictation canceled"),
            detail: String(localized: "Undo to insert the text."), isCompact: isCompact
        ) {
            OverlayButton(title: "Undo", isCompact: isCompact, action: controller.undoCancel)
            OverlayDismissButton(isCompact: isCompact, action: controller.dismissMessage)
        }
    }
}

/// Shown when the text was not inserted, because the user had gone to another
/// app before it was ready, or nothing there takes text.
struct WaitingTextMessage: View {
    let controller: DictationController
    let text: WaitingText
    let isCompact: Bool

    var body: some View {
        switch text {
        case .inHistory:
            OverlayMessage(
                symbolName: "text.badge.xmark", title: String(localized: "Text not inserted"),
                detail: String(localized: "You switched apps."), isCompact: isCompact
            ) {
                // The window does not take the focus, so this goes where the cursor is.
                OverlayButton(
                    title: "Paste Here", shortcut: ShortcutStore.shared.shortcut(for: .pasteLast)?.label,
                    isCompact: isCompact, action: controller.pasteLast
                )
            }
        case .onClipboard:
            OverlayMessage(
                symbolName: "doc.on.clipboard",
                title: isCompact ? String(localized: "Text copied. Press ⌘V to paste.") : String(localized: "Text copied, not inserted"),
                detail: String(localized: "You switched apps. Press ⌘V to paste it."), isCompact: isCompact
            ) { EmptyView() }
        case .noTextField(_, let isKept):
            // It was pasted all the same: only the app itself knows for sure.
            OverlayMessage(
                symbolName: "text.badge.xmark", title: String(localized: "No text field selected"),
                detail: detail(isKept: isKept), isCompact: isCompact
            ) {
                OverlayButton(title: "Copy", isCompact: isCompact, action: controller.copyWaitingText)
                OverlayDismissButton(isCompact: isCompact, action: controller.dismissMessage)
            }
        }
    }

    private func detail(isKept: Bool) -> String {
        guard isKept, let key = ShortcutStore.shared.shortcut(for: .pasteLast)?.label else {
            return String(localized: "Copy the text to paste it yourself.")
        }
        return String(localized: "Click where the text should go, then press \(key).")
    }
}

/// What takes the place of the waveform when there is something to say.
private struct OverlayMessage<Actions: View>: View {
    let symbolName: String
    var tint = Color.white.opacity(0.7)
    let title: String
    /// Left out of the small window, except for VoiceOver.
    let detail: String
    let isCompact: Bool
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: isCompact ? 8 : 12) {
            Image(systemName: symbolName)
                .font(.system(size: isCompact ? 12 : 16, weight: .medium))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !isCompact {
                    Text(verbatim: detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Not a spacer, which would take its own spacing from the text.
            .frame(maxWidth: isCompact ? nil : .infinity, alignment: .leading)
            actions
        }
        .padding(.leading, isCompact ? 12 : 18)
        .padding(.trailing, isCompact ? (Actions.self == EmptyView.self ? 12 : 5) : 14)
        .padding(.vertical, isCompact ? 0 : 12)
        .frame(minHeight: isCompact ? 30 : 60)
        .frame(width: isCompact ? nil : 380)
        .fixedSize()
        .background(Color(white: 0.07).opacity(0.97), in: RoundedRectangle(cornerRadius: isCompact ? 15 : 18))
        .overlay {
            RoundedRectangle(cornerRadius: isCompact ? 15 : 18).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(isCompact ? 0 : 0.45), radius: 12, y: 6)
        .onAppear {
            AccessibilityNotification.Announcement("\(title). \(detail)").post()
        }
    }
}

private struct OverlayButton: View {
    let title: LocalizedStringKey
    var shortcut: String?
    let isCompact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if !isCompact, let shortcut {
                    Text(verbatim: shortcut)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: isCompact ? 20 : 26)
            .background(.white.opacity(0.16), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

private struct OverlayDismissButton: View {
    let isCompact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: isCompact ? 9 : 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }
}

/// Vertical bars, one per recent microphone level. Silence shows as a dotted line.
struct Waveform: View {
    let levels: [Float]
    var barCount = DictationController.levelCount
    var color: Color = .white
    /// Fixed bar width; `nil` lets the bars fill the space between gaps.
    var barWidth: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            // Keep the newest levels visible even in the narrow Home tile.
            let gap: CGFloat = 2
            let capacity = Int((geometry.size.width + gap) / ((barWidth ?? 2) + gap))
            let visible = levels.suffix(min(barCount, max(1, capacity)))
            HStack(alignment: .center, spacing: gap) {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(color)
                        .frame(width: barWidth, height: 2 + CGFloat(level) * max(0, geometry.size.height - 2))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.linear(duration: 0.05), value: levels)
    }
}
