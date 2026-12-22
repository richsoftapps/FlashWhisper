//
//  KeyboardView.swift
//  FlashWhisper
//

import SwiftUI

/// The part of the keyboard a shortcut is on, with its keys standing out and
/// lit while they are down. Comes in from the whole keyboard, and moves over
/// to the new keys when the shortcut changes.
struct KeyboardView: View {
    /// `nil` shows the whole keyboard.
    let shortcut: Shortcut?
    let isPressed: Bool
    /// Whether the keys should ask to be pressed.
    let isInviting: Bool

    @State private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Points per unit of `KeyboardLayout`.
    private static let unit: CGFloat = 76
    private static let margin: CGFloat = 10

    var body: some View {
        let targets = shortcut.flatMap { KeyboardLayout.keys(for: $0) }
        ZStack {
            if let shortcut, targets == nil {
                // Not on a MacBook's keyboard, like F13: just the keys.
                HStack(spacing: 10) {
                    ForEach(shortcut.keycaps, id: \.self) { label in
                        KeyboardKeyView(
                            face: .character(label, shifted: nil), isTarget: true,
                            isPressed: isPressed, isInviting: isInviting
                        )
                        .frame(width: max(84, CGFloat(label.count) * 14 + 28), height: 84)
                    }
                }
                .transition(.opacity)
            } else {
                GeometryReader { geometry in
                    keyboard(targets: targets ?? [], in: geometry.size)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 236)
        .background(.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.1))
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.7), value: shortcut)
        .task {
            // Once the step has slid in.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.9)) { hasArrived = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Dictation shortcut")
        .accessibilityValue(Text(verbatim: shortcut?.label ?? ""))
    }

    private func keyboard(targets: [KeyboardKey], in size: CGSize) -> some View {
        let camera = camera(on: hasArrived || reduceMotion ? targets : [], in: size)
        let targetIDs = Set(targets.map(\.id))
        return ZStack(alignment: .topLeading) {
            ForEach(KeyboardLayout.keys) { key in
                let isTarget = targetIDs.contains(key.id)
                KeyboardKeyView(
                    face: key.face, isTarget: isTarget,
                    isPressed: isTarget && isPressed, isInviting: isTarget && isInviting
                )
                .frame(width: key.frame.width * Self.unit - 6, height: key.frame.height * Self.unit - 6)
                .offset(x: key.frame.minX * Self.unit + 3, y: key.frame.minY * Self.unit + 3)
                // Its glow goes over the keys next to it.
                .zIndex(isTarget ? 1 : 0)
            }
        }
        .frame(
            width: KeyboardLayout.size.width * Self.unit, height: KeyboardLayout.size.height * Self.unit,
            alignment: .topLeading
        )
        .scaleEffect(camera.scale, anchor: .topLeading)
        .offset(x: camera.offset.width, y: camera.offset.height)
    }

    /// Where to put the keyboard so that `targets` are in the middle, without
    /// going past its edges. The whole keyboard if there are none.
    private func camera(on targets: [KeyboardKey], in size: CGSize) -> (scale: CGFloat, offset: CGSize) {
        let whole = CGRect(origin: .zero, size: CGSize(
            width: KeyboardLayout.size.width * Self.unit, height: KeyboardLayout.size.height * Self.unit
        ))
        guard let first = targets.first else {
            let scale = min(
                (size.width - 2 * Self.margin) / whole.width, (size.height - 2 * Self.margin) / whole.height
            )
            return (scale, CGSize(
                width: (size.width - whole.width * scale) / 2, height: (size.height - whole.height * scale) / 2
            ))
        }
        let box = targets.dropFirst().reduce(first.frame) { $0.union($1.frame) }
            .applying(CGAffineTransform(scaleX: Self.unit, y: Self.unit))
        // Keys far apart, like ⌘ and F5, are seen from further away.
        let scale = min(1, (size.width - 40) / box.width, (size.height - 40) / box.height)
        func place(_ middle: CGFloat, whole: CGFloat, view: CGFloat) -> CGFloat {
            let length = whole * scale
            guard length + 2 * Self.margin > view else { return (view - length) / 2 }
            return min(Self.margin, max(view - length - Self.margin, view / 2 - middle * scale))
        }
        return (scale, CGSize(
            width: place(box.midX, whole: whole.width, view: size.width),
            height: place(box.midY, whole: whole.height, view: size.height)
        ))
    }
}

private struct KeyboardKeyView: View {
    let face: KeyboardKey.Face
    let isTarget: Bool
    let isPressed: Bool
    let isInviting: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        ZStack {
            shape.fill(isTarget ? Color(white: 0.07) : Color(white: 0.17))
            if isTarget {
                shape
                    .fill(RadialGradient(
                        colors: [Color(red: 0.80, green: 0.66, blue: 0.93), OnboardingStyle.accent, Color(red: 0.36, green: 0.29, blue: 0.62)],
                        center: .bottomLeading, startRadius: 0, endRadius: 110
                    ))
                    .opacity(isPressed ? 1 : 0)
            }
            label.foregroundStyle(.white.opacity(isTarget ? 0.95 : 0.35))
            shape.strokeBorder(.white.opacity(isPressed ? 0.35 : isTarget ? 0.16 : 0.05))
            if isInviting, !isPressed {
                invitation(shape)
            }
        }
        .scaleEffect(isPressed ? 0.95 : 1)
        .shadow(color: isPressed ? OnboardingStyle.accent.opacity(0.7) : .clear, radius: 18)
        // Down at once, like the key itself, and up more softly.
        .animation(isPressed ? .snappy(duration: 0.1) : .spring(duration: 0.35, bounce: 0.35), value: isPressed)
    }

    /// A ring that breathes until the key is pressed.
    @ViewBuilder
    private func invitation(_ shape: RoundedRectangle) -> some View {
        let ring = shape.strokeBorder(OnboardingStyle.accent, lineWidth: 2)
        if reduceMotion {
            ring.opacity(0.7)
        } else {
            ring.phaseAnimator([0.15, 0.9]) { ring, opacity in
                ring.opacity(opacity)
            } animation: { _ in
                .easeInOut(duration: 0.9)
            }
        }
    }

    @ViewBuilder
    private var label: some View {
        switch face {
        case .character(let base, let shifted):
            VStack(spacing: 8) {
                if let shifted { Text(verbatim: shifted) }
                Text(verbatim: base)
            }
            .font(.system(size: 17))
        case .named(let symbol, let name):
            VStack(alignment: .trailing) {
                if let symbol {
                    // The emoji would be blue.
                    if symbol == "🌐" { Image(systemName: "globe") } else { Text(verbatim: symbol) }
                }
                Spacer(minLength: 0)
                Text(verbatim: name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
            .font(.system(size: 15))
            .padding(9)
        case .blank:
            EmptyView()
        }
    }
}
