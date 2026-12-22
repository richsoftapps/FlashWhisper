//
//  OnboardingTestPage.swift
//  FlashWhisper
//

import SwiftUI

/// Keep the instructions, result and next action together while testing.
struct OnboardingTestPage<Content: View>: View {
    let title: Text
    let instruction: Text
    let waiting: Text
    let skipTitle: LocalizedStringKey
    let isDone: Bool
    var onContinue: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            title
                .font(.system(size: 26, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            instruction
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 360, minHeight: 40)
                .padding(.top, 8)
                .padding(.bottom, 22)

            content

            Group {
                if isDone {
                    Button(action: onContinue) {
                        Text("Continue").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
                    .keyboardShortcut(.defaultAction)
                } else {
                    waiting
                        .font(.system(size: 14, weight: .semibold))
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.08), in: Capsule())
                }
            }
            .padding(.top, 20)

            Button(action: onContinue) {
                Text(skipTitle)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isDone ? 0 : 1)
            .disabled(isDone)
            .accessibilityHidden(isDone)
        }
        .foregroundStyle(.white)
        .frame(width: 440)
        .onChange(of: isDone) { _, isDone in
            if isDone {
                AccessibilityNotification.Announcement(String(localized: "It works. You can continue.")).post()
            }
        }
    }
}
