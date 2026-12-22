//
//  RecordingRow.swift
//  FlashWhisper
//

import SwiftUI

enum RecordingRowMetrics {
    /// Around a row, inside its highlight.
    static let inset: CGFloat = 10
    static let timeWidth: CGFloat = 60
    static let spacing: CGFloat = 12
    /// Where the text of a row begins.
    static let textInset = inset + timeWidth + spacing
}

/// The day over its recordings. The strongest text of a list, so that the days
/// can be told apart while scrolling.
struct RecordingDayTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.title3.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A recording in a list: the time it was made, then what it says. While the
/// pointer is on the row, buttons show at the end of its last line, which is
/// short, so that the text above can use the whole width. Clicking anywhere
/// else opens the recording.
struct RecordingRow<Content: View, Actions: View, MenuItems: View>: View {
    let date: Date
    var onOpen: () -> Void
    @ViewBuilder var content: Content
    /// Given whether the pointer is on the row.
    @ViewBuilder var actions: (Bool) -> Actions
    @ViewBuilder var menuItems: MenuItems

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: RecordingRowMetrics.spacing) {
                Text(date, format: .dateTime.hour().minute())
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: RecordingRowMetrics.timeWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) {
                    content
                        .lineSpacing(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Over the button, not inside it, so that they keep their own clicks.
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 6) {
                actions(isHovered)
            }
            // They are taller than the line they are on.
            .offset(y: 4)
        }
        .padding(.horizontal, RecordingRowMetrics.inset)
        .padding(.vertical, 12)
        .background(.primary.opacity(isHovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu { menuItems }
    }
}
