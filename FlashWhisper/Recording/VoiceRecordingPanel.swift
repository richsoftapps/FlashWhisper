//
//  VoiceRecordingPanel.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

/// The floating window shown over every app while the microphone is recorded:
/// what is heard, for how long, and the buttons to pause and stop. It can be
/// dragged out of the way, and stays where it was put.
final class VoiceRecordingPanel {
    private var panel: NSPanel?
    private var hasShown = false

    func show(for recording: VoiceRecordingController) {
        let panel = panel ?? makePanel(for: recording)
        self.panel = panel
        // Moved by the user it stays there, unless that screen is gone.
        if !hasShown || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            position(panel)
        }
        hasShown = true
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel(for recording: VoiceRecordingController) -> NSPanel {
        // Non-activating, so the app in front keeps keyboard focus.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(rootView: VoiceRecordingPanelView(recording: recording))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        return panel
    }

    /// Top centre of the screen the pointer is on: the bottom is where a
    /// dictation shows its own window.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height))
    }
}

private struct VoiceRecordingPanelView: View {
    let recording: VoiceRecordingController

    var body: some View {
        HStack(spacing: 12) {
            if recording.phase == .saving {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
                Text("Saving the recording…")
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 0)
            } else if recording.phase == .idle, let error = recording.errorMessage {
                VoiceRecordingFailure(message: error, onDismiss: recording.dismissError)
            } else {
                Circle()
                    .fill(recording.isPaused ? .white.opacity(0.35) : .red)
                    .frame(width: 9, height: 9)
                    .accessibilityLabel(recording.isPaused ? "Paused" : "Recording")
                RecordingTime(recording: recording)
                    .foregroundStyle(.white.opacity(recording.isPaused ? 0.5 : 1))
                    .frame(minWidth: 40, alignment: .leading)
                Waveform(
                    levels: recording.levels, barCount: VoiceRecordingController.levelCount,
                    color: .white.opacity(recording.isPaused ? 0.25 : 0.6), barWidth: 2
                )
                .frame(height: 26)
                .accessibilityHidden(true)
                Button {
                    recording.setPaused(!recording.isPaused)
                } label: {
                    Image(systemName: recording.isPaused ? "play.fill" : "pause.fill")
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.14), in: Circle())
                        .contentShape(Circle())
                }
                .help(recording.isPaused ? "Resume" : "Pause")
                .accessibilityLabel(recording.isPaused ? "Resume" : "Pause")
                Button {
                    Task { await recording.stop() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10))
                        Text("Stop")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(.red, in: Capsule())
                    .contentShape(Capsule())
                }
                .help("Stop recording and transcribe it")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(width: 340, height: 48)
        .background(Color(white: 0.09).opacity(0.97), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        // Room for the shadow, which the borderless panel does not draw itself.
        .padding(20)
    }
}

/// Why there is no recording, in place of its controls.
struct VoiceRecordingFailure: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
    }
}

/// How long the recording under way is, counting up.
struct RecordingTime: View {
    let recording: VoiceRecordingController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let seconds = recording.elapsed(at: context.date).rounded(.down)
            Text(
                Duration.seconds(seconds),
                format: .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
            )
            .monospacedDigit()
        }
    }
}
