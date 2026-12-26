//
//  MeetingRecordingPanel.swift
//  FlashWhisper
//

import AppKit
import Observation
import SwiftUI

/// The small window at the edge of the screen while a meeting is recorded and
/// the user is in another app, as during a call: that it is being recorded,
/// for how long, and the way to note something, pause or end it. It can be
/// dragged out of the way, and stays where it was put.
final class MeetingRecordingPanel {
    @Observable
    final class State {
        /// Whether a note is being written in place of the buttons.
        var isWriting = false
    }

    private let meetings: MeetingController
    private let onOpen: () -> Void
    private let state = State()
    private var panel: NSPanel?
    private var hasShown = false
    private var observers: [any NSObjectProtocol] = []

    /// - Parameter onOpen: Shows the meeting in the main window.
    init(meetings: MeetingController, onOpen: @escaping () -> Void) {
        self.meetings = meetings
        self.onOpen = onOpen
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
    }

    /// Whether it is wanted: the app's own window shows the same and more.
    static func isWanted(isUnderWay: Bool, isAppActive: Bool, defaults: UserDefaults = .standard) -> Bool {
        isUnderWay && !isAppActive
            && defaults.object(forKey: SettingsKey.meetingControls) as? Bool ?? SettingsDefault.meetingControls
    }

    /// Shows or hides the window to match the meeting. Call when its phase changes.
    func update() {
        guard Self.isWanted(isUnderWay: meetings.isUnderWay, isAppActive: NSApp.isActive) else {
            state.isWriting = false
            panel?.orderOut(nil)
            return
        }
        if !meetings.isRecording { state.isWriting = false }
        let panel = panel ?? makePanel()
        self.panel = panel
        // Moved by the user it stays there, unless that screen is gone.
        if !hasShown || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            position(panel)
        }
        hasShown = true
        panel.orderFrontRegardless()
    }

    private func write() {
        state.isWriting = true
        // Takes the keyboard, but the app in front stays in front.
        panel?.makeKey()
    }

    private func endWriting() {
        state.isWriting = false
        // Out and back in, which is what gives the app in front its keyboard back.
        panel?.orderOut(nil)
        update()
    }

    private func makePanel() -> NSPanel {
        let panel = KeyPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(rootView: MeetingRecordingPanelView(
            state: state, onOpen: onOpen,
            onWrite: { [weak self] in self?.write() }, onEndWriting: { [weak self] in self?.endWriting() }
        ).environment(meetings))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        return panel
    }

    /// Halfway up the right edge of the screen the pointer is on. Meeting
    /// prompts are above, and the buttons of a call mostly below.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width, y: frame.midY - panel.frame.height / 2))
    }

    /// Without a title bar a window does not take the keyboard by itself.
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

struct MeetingRecordingPanelView: View {
    let state: MeetingRecordingPanel.State
    var onOpen: () -> Void
    var onWrite: () -> Void
    var onEndWriting: () -> Void

    @Environment(MeetingController.self) private var meetings
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if meetings.phase == .saving {
                ProgressView()
                    .controlSize(.small)
                Text("Saving the recording…")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                Button(action: onOpen) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(meetings.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                            .frame(width: 8, height: 8)
                            .accessibilityLabel(meetings.isPaused ? "Paused" : "Recording")
                        MeetingClock()
                    }
                    .contentShape(Rectangle())
                }
                .help("Show the meeting being recorded")
                if state.isWriting { note } else { controls }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .medium))
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(width: 280, height: 44)
        .background(Color(white: 0.09).opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        // Room for the shadow, which the borderless panel does not draw itself.
        .padding(20)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var controls: some View {
        Spacer(minLength: 4)
        button("Write a note", symbolName: "square.and.pencil", action: onWrite)
        button(
            meetings.isPaused ? "Resume" : "Pause", symbolName: meetings.isPaused ? "play.fill" : "pause.fill"
        ) {
            meetings.setPaused(!meetings.isPaused)
        }
        Button {
            Task { await meetings.stop() }
        } label: {
            Text("End")
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(.red, in: Capsule())
                .contentShape(Capsule())
        }
        .help("End Meeting")
        .accessibilityLabel("End Meeting")
    }

    private var note: some View {
        @Bindable var meetings = meetings
        return HStack(spacing: 4) {
            TextField("Write a note", text: $meetings.noteDraft)
                .textFieldStyle(.plain)
                .fontWeight(.regular)
                .focused($isFocused)
                .onSubmit {
                    meetings.addNote()
                    onEndWriting()
                }
                .onExitCommand(perform: onEndWriting)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            Button(action: onEndWriting) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .help("Close (esc)")
            .accessibilityLabel("Close")
        }
        .padding(.leading, 4)
        .onAppear { isFocused = true }
    }

    private func button(_ title: LocalizedStringKey, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .frame(width: 28, height: 28)
                .background(.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .help(title)
        .accessibilityLabel(Text(title))
    }
}
