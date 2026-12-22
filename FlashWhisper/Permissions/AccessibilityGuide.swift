//
//  AccessibilityGuide.swift
//  FlashWhisper
//

import AppKit
import ApplicationServices
import SwiftUI

/// Points up at the list in System Settings without taking focus from it.
final class AccessibilityGuide {
    private var panel: NSPanel?
    private var tracking: Task<Void, Never>?

    func show() {
        dismiss()
        tracking = Task { [weak self] in
            let start = ContinuousClock.now
            while !Task.isCancelled, let self {
                let elapsed = start.duration(to: .now)
                if AXIsProcessTrusted() || elapsed >= .seconds(90) {
                    dismiss()
                    return
                }
                if let frame = Self.settingsFrame() {
                    position(in: frame)
                } else if panel != nil || elapsed >= .seconds(10) {
                    // Give Settings time to launch. Once shown, leave with it.
                    dismiss()
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func dismiss() {
        tracking?.cancel()
        tracking = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// Before access is granted we can locate the window, but not read its
    /// controls. Use only the frontmost app's window bounds, never its image.
    private static func settingsFrame() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.systempreferences",
              let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }

        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 450, rect.height >= 300 else { continue }
            // Quartz measures down from the top of the primary display.
            return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        return nil
    }

    private func position(in window: CGRect) {
        func overlap(_ screen: NSScreen) -> CGFloat {
            let rect = screen.frame.intersection(window)
            return rect.width * rect.height
        }
        guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        let origin = Self.origin(in: window, size: panel.frame.size, visibleFrame: screen.visibleFrame)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    static func origin(in window: CGRect, size: CGSize, visibleFrame: CGRect) -> CGPoint {
        // Stay inside Settings, above the add/remove controls. Leave the
        // right edge of the list clear so its switches remain clickable.
        let area = visibleFrame.insetBy(dx: 8, dy: 8)
        let visible = window.intersection(visibleFrame)
        let centre = window.midX + min(window.width * 0.15, 110)
        let right = min(window.maxX - 84, area.maxX)
        let x = max(area.minX, min(centre - size.width / 2, right - size.width))
        let bottom = visible.minY + max(56, visible.height * 0.15)
        let y = min(max(bottom, area.minY), area.maxY - size.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(rootView: AccessibilityGuideView { [weak self] in self?.dismiss() })
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        return panel
    }
}

struct AccessibilityGuideView: View {
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 1) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(red: 0.77, green: 0.71, blue: 1))
                    .symbolEffect(.bounce.up, options: .repeat(.periodic(3, delay: 0.8)), isActive: !reduceMotion)
                    .accessibilityHidden(true)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                    .accessibilityLabel("FlashWhisper app")
                    .help("Drag FlashWhisper into the Accessibility list")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Turn on FlashWhisper")
                    .font(.system(size: 14, weight: .semibold))
                Text("If it’s missing, drag this icon into the Accessibility list above.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 220, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .help("Dismiss")
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(Color(white: 0.11).opacity(0.98), in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.14))
        }
    }
}
