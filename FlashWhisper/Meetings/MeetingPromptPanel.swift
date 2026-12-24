//
//  MeetingPromptPanel.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

/// The small window in the corner of the screen that offers to record a call
/// that has started, or to end the recording of one that is over.
final class MeetingPromptPanel {
    struct Prompt {
        var title: String
        var detail: String
        var primaryTitle: String
        var secondaryTitle: String
        /// Red is only for the button that starts a recording.
        var isPrimaryRecording = true
        var onPrimary: () -> Void
        var onSecondary: () -> Void
    }

    private var panel: NSPanel?

    func show(_ prompt: Prompt) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let view = NSHostingView(rootView: MeetingPromptView(prompt: prompt))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        // Top right, where notifications are looked for.
        if let frame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 4, y: frame.maxY - panel.frame.height - 4))
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        // Non-activating, so the call keeps keyboard focus.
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
}

struct MeetingPromptView: View {
    let prompt: MeetingPromptPanel.Prompt

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: prompt.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(verbatim: prompt.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            Button(action: prompt.onSecondary) {
                Text(verbatim: prompt.secondaryTitle)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(.white.opacity(0.12), in: Capsule())
            }
            Button(action: prompt.onPrimary) {
                Text(verbatim: prompt.primaryTitle)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .foregroundStyle(prompt.isPrimaryRecording ? .white : .black)
                    .background(prompt.isPrimaryRecording ? .red : .white.opacity(0.92), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        // Grows to fit the text, up to where a long meeting name is cut off.
        .frame(minWidth: 480, maxWidth: 580)
        .background(Color(white: 0.09).opacity(0.97), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        // Room for the shadow, which the borderless panel does not draw itself.
        .padding(20)
        .onAppear {
            AccessibilityNotification.Announcement("\(prompt.title). \(prompt.detail)").post()
        }
    }
}
