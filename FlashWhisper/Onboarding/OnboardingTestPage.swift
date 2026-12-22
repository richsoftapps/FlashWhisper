//
//  OnboardingTestPage.swift
//  FlashWhisper
//

import SwiftUI

/// The layout of a step in which something is tried out: what to do, the
/// thing itself, and a button that waits until it has worked. It can always
/// be skipped, so that nobody is stuck here.
struct OnboardingTestPage<Content: View>: View {
    let title: Text
    /// On the button until `isDone`.
    let waiting: Text
    let skipTitle: LocalizedStringKey
    let isDone: Bool
    var onContinue: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            title
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .contentTransition(.opacity)
                .padding(.bottom, 20)

            content

            Spacer()

            VStack(spacing: 12) {
                Button(action: onContinue) {
                    ZStack {
                        if isDone {
                            Text("Continue").transition(.blurReplace)
                        } else {
                            waiting
                                .contentTransition(.opacity)
                                .transition(.blurReplace)
                        }
                    }
                    .frame(minWidth: 110)
                }
                .buttonStyle(OnboardingButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!isDone)

                // Keeps its place when hidden, so that the button stays put.
                Button(action: onContinue) {
                    Text(skipTitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isDone ? 0 : 1)
                .disabled(isDone)
                .accessibilityHidden(isDone)
            }
            .animation(.smooth(duration: 0.3), value: isDone)
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 28)
        .onChange(of: isDone) { _, isDone in
            if isDone {
                AccessibilityNotification.Announcement(String(localized: "It works. You can continue.")).post()
            }
        }
    }
}
