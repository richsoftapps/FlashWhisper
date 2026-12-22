//
//  BarButtons.swift
//  FlashWhisper
//

import SwiftUI

/// Buttons of the bar that belong together, on one piece of glass, as in the
/// toolbars of macOS. Give the buttons and menus in it a `barTip`: most are
/// only an icon.
struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(BarButtonStyle())
        .frame(height: SearchField.height)
        .barSurface()
        .fixedSize()
    }
}

/// Between buttons of a `BarGroup` that do different kinds of things.
struct BarDivider: View {
    var body: some View {
        Rectangle()
            .fill(.primary.opacity(0.3))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
    }
}

/// A button on the glass of a `BarGroup`. Lights up under the pointer.
struct BarButtonStyle: ButtonStyle {
    /// Whether what it controls is in effect, like a filter.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        BarButton(configuration: configuration, isOn: isOn)
    }

    private struct BarButton: View {
        let configuration: Configuration
        let isOn: Bool

        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let isLit = isHovered && isEnabled
            configuration.label
                .labelStyle(.titleAndIcon)
                .font(.system(size: 13, weight: .medium))
                .imageScale(.large)
                .lineLimit(1)
                .foregroundStyle(.primary.opacity(!isEnabled ? 0.3 : isLit || isOn ? 1 : 0.8))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
                .padding(.horizontal, 11)
                .frame(minWidth: 42)
                .frame(height: SearchField.height)
                .background {
                    Capsule()
                        .fill(.primary.opacity(
                            configuration.isPressed ? 0.3 : (isOn ? 0.18 : 0) + (isLit ? 0.12 : 0)
                        ))
                        .padding(3)
                }
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.15), value: isHovered)
                .animation(.snappy(duration: 0.2), value: configuration.isPressed)
        }
    }
}

extension View {
    /// The glass the controls of a bar are on, with a rim that catches the
    /// light: over a plain page the glass alone hardly shows. Before macOS 26
    /// a faint fill stands in for it.
    func barSurface() -> some View {
        barGlass().overlay {
            Capsule().strokeBorder(LinearGradient(
                colors: [.primary.opacity(0.2), .primary.opacity(0.06)], startPoint: .top, endPoint: .bottom
            ))
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func barGlass() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.primary.opacity(0.08), in: Capsule())
        }
    }
}

// MARK: - Tips

/// What a button does, shown below it while the pointer rests on it.
struct BarTip {
    let title: Text
    var detail: Text?
    /// Its keyboard shortcut, like "⌘O".
    var keys: String?

    /// Where the button is, with the tip it is showing.
    struct Shown {
        let tip: BarTip
        let anchor: Anchor<CGRect>
    }

    struct Key: PreferenceKey {
        static let defaultValue: Shown? = nil
        static func reduce(value: inout Shown?, nextValue: () -> Shown?) {
            value = nextValue() ?? value
        }
    }
}

extension View {
    /// Says what a button is for. Appears sooner than the system's help tags,
    /// and at once when moving over from another button. Also names the button
    /// for VoiceOver.
    func barTip(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, keys: String? = nil) -> some View {
        modifier(BarTipModifier(tip: BarTip(title: Text(title), detail: detail.map { Text($0) }, keys: keys)))
    }

    /// Draws the tips of the buttons inside, over everything else in the window.
    func showsBarTips() -> some View {
        modifier(BarTipHost())
    }
}

private struct BarTipModifier: ViewModifier {
    let tip: BarTip

    @State private var isShown = false
    @State private var hover = BarTipHover()

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(tip.title)
            .accessibilityHint(tip.detail ?? Text(verbatim: ""))
            .onHover { isInside in
                if isInside {
                    hover.begin { isShown = $0 }
                } else {
                    hover.end()
                }
            }
            .onDisappear { hover.end() }
            .anchorPreference(key: BarTip.Key.self, value: .bounds) {
                isShown ? BarTip.Shown(tip: tip, anchor: $0) : nil
            }
    }
}

/// Decides when the tip of the button under the pointer shows.
private final class BarTipHover {
    private static let delay = Duration.milliseconds(400)
    /// When a tip was last seen. Soon after, the next one does not wait.
    private static var lastSeen: ContinuousClock.Instant?

    private var update: ((Bool) -> Void)?
    private var waiting: Task<Void, Never>?
    private var clicks: Any?
    private var isShown = false

    func begin(_ update: @escaping (Bool) -> Void) {
        end()
        self.update = update
        let isMovingOver = Self.lastSeen.map { ContinuousClock.now - $0 < .milliseconds(300) } ?? false
        waiting = Task { [weak self] in
            if !isMovingOver { try? await Task.sleep(for: Self.delay) }
            guard !Task.isCancelled, let self else { return }
            isShown = true
            update(true)
        }
        // Clicking it means it is known: out of the way of what opens.
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.hide()
            return event
        }
    }

    func end() {
        if isShown { Self.lastSeen = .now }
        hide()
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        update = nil
    }

    private func hide() {
        waiting?.cancel()
        waiting = nil
        if isShown { update?(false) }
        isShown = false
    }
}

private struct BarTipHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(BarTip.Key.self) { shown in
            GeometryReader { geometry in
                ZStack {
                    if let shown {
                        BelowButton(button: geometry[shown.anchor]) {
                            BarTipView(tip: shown.tip)
                        }
                        .transition(
                            reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4))
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeOut(duration: 0.15), value: shown == nil)
            }
            .allowsHitTesting(false)
            // VoiceOver has it from the button.
            .accessibilityHidden(true)
        }
    }
}

/// Puts a view right below a button, in line with its middle as far as the
/// edges of the window allow.
private struct BelowButton: Layout {
    let button: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let margin: CGFloat = 10
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let x = max(margin, min(button.midX - size.width / 2, bounds.width - size.width - margin))
            subview.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + button.maxY + 6), proposal: ProposedViewSize(size)
            )
        }
    }
}

private struct BarTipView: View {
    let tip: BarTip

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                tip.title.font(.system(size: 12, weight: .medium))
                if let keys = tip.keys {
                    Text(verbatim: keys)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            if let detail = tip.detail {
                detail
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color(light: NSColor(white: 1, alpha: 1), dark: NSColor(white: 0.22, alpha: 1)),
            in: RoundedRectangle(cornerRadius: 9)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.1))
        }
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
    }
}
