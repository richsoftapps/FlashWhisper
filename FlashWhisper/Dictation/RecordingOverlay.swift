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

        guard controller.phase != .idle, style != .none else {
            panel?.orderOut(nil)
            return
        }

        let panel = panel ?? makePanel()
        self.panel = panel
        let view = NSHostingView(rootView: RecordingOverlayView(controller: controller, style: style))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        position(panel)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        // Non-activating, so the app being dictated into keeps keyboard focus.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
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

private struct RecordingOverlayView: View {
    let controller: DictationController
    let style: RecordingWindowStyle

    var body: some View {
        Group {
            if style == .mini {
                mini
            } else {
                classic
            }
        }
        // Room for the shadow, which the borderless panel does not draw itself.
        .padding(24)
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
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 11))
                Text(controller.phase == .recording ? "Dictate" : "Transcribing…")
                Spacer(minLength: 12)
                if controller.phase == .recording {
                    if let stop = ShortcutStore.shared.primary?.shortcut {
                        shortcut("Stop", key: stop.label)
                    }
                    if let cancel = ShortcutStore.shared.shortcut(for: .cancelRecording) {
                        shortcut("Cancel", key: cancel.label)
                            .padding(.leading, 6)
                    }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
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

    private func shortcut(_ title: LocalizedStringKey, key: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text(verbatim: key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 18)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
        }
    }

    private var mini: some View {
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
        .frame(width: 64, height: 26)
        .background(.black.opacity(0.88), in: Capsule())
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.14))
        }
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
            // Keep the newest levels visible even in the narrow sidebar tile.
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
