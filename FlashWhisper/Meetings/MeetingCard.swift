//
//  MeetingCard.swift
//  FlashWhisper
//

import SwiftUI

enum MeetingCardMetrics {
    static let inset: CGFloat = 13
    static let spacing: CGFloat = 8
    static let cornerRadius: CGFloat = 16
}

extension View {
    /// The panel each meeting of the Meetings page is on, and each group of settings.
    @ViewBuilder
    func meetingCard(isShown: Bool = true) -> some View {
        if isShown {
            let shape = RoundedRectangle(cornerRadius: MeetingCardMetrics.cornerRadius)
            background(.primary.opacity(0.06), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
        } else {
            self
        }
    }
}

/// Over a part of the Meetings page, like "Coming Up".
struct MeetingSectionTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

/// The day over its meetings.
struct MeetingDayTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
