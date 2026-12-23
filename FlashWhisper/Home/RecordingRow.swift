//
//  RecordingRow.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

enum RecordingRowMetrics {
    /// Around a row, inside its highlight.
    static let inset: CGFloat = 10
    static let timeWidth: CGFloat = 60
    static let spacing: CGFloat = 12
    /// What the checkmark takes at the start of a row while recordings are being picked.
    static let checkmarkWidth: CGFloat = 28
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
    let id: PersistentIdentifier
    let date: Date
    var onOpen: () -> Void
    @ViewBuilder var content: Content
    /// Given whether the pointer is on the row.
    @ViewBuilder var actions: (Bool) -> Actions
    @ViewBuilder var menuItems: MenuItems

    /// `nil` in a list whose rows cannot be picked.
    @Environment(RecordingSelection.self) private var selection: RecordingSelection?
    @Environment(\.listsOnlyMeetings) private var isCard
    @State private var isHovered = false

    var body: some View {
        let isSelecting = selection?.isActive == true
        let isSelected = isSelecting && selection?.contains(id) == true
        Button {
            if selection?.click(id, modifiers: NSEvent.modifierFlags) != true { onOpen() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: RecordingRowMetrics.spacing) {
                // A card has the time in its last line.
                if !isCard {
                    Text(date, format: .dateTime.hour().minute())
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: RecordingRowMetrics.timeWidth, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 5) {
                    content
                        .lineSpacing(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, isSelecting ? RecordingRowMetrics.checkmarkWidth : 0)
            .overlay(alignment: .leading) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Over the button, not inside it, so that they keep their own clicks.
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 6) {
                actions(isHovered && !isSelecting)
            }
            .allowsHitTesting(!isSelecting)
            // They are taller than the line they are on.
            .offset(y: 4)
        }
        .padding(.horizontal, isCard ? MeetingCardMetrics.inset : RecordingRowMetrics.inset)
        .padding(.vertical, 12)
        .background(
            isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.14))
                : AnyShapeStyle(.primary.opacity(isHovered ? (isCard ? 0.04 : 0.05) : 0)),
            in: RoundedRectangle(cornerRadius: isCard ? MeetingCardMetrics.cornerRadius : 10)
        )
        .meetingCard(isShown: isCard)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            if let selection, isSelected {
                // For everything that is picked, as in Finder.
                Button(selection.count == 1 ? "Copy" : "Copy \(selection.count) Recordings") { selection.copy() }
                Divider()
                Button(
                    selection.count == 1 ? "Delete…" : "Delete \(selection.count) Recordings…", role: .destructive
                ) { selection.confirmsDeletion = true }
            } else {
                menuItems
                if let selection {
                    Divider()
                    Button("Select") { selection.begin(with: id) }
                }
            }
        }
    }
}
