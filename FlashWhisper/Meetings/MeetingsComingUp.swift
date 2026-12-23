//
//  MeetingsComingUp.swift
//  FlashWhisper
//

import SwiftUI

/// The next meetings in the user's calendar, each with the button that joins
/// and records it. Before the calendar is connected, the offer to.
struct MeetingsComingUp: View {
    @Environment(MeetingCalendar.self) private var calendar
    @Environment(PermissionsModel.self) private var permissions
    @AppStorage(SettingsKey.hidesCalendarOffer) private var hidesOffer = false
    @State private var showsAll = false

    private static let shortCount = 3

    var body: some View {
        switch permissions.status(of: .calendar) {
        case .notDetermined:
            if !hidesOffer {
                CalendarOffer { hidesOffer = true }
            }
        case .granted:
            if calendar.isLoaded {
                TimelineView(.everyMinute) { context in
                    list(at: max(context.date, .now))
                }
            }
        case .denied, .restricted:
            // The user has said no. The way back is in Settings.
            EmptyView()
        }
    }

    private func list(at date: Date) -> some View {
        let events = calendar.events.filter { $0.end > date }
        let shown = showsAll ? events : Array(events.prefix(Self.shortCount))
        return VStack(alignment: .leading, spacing: 8) {
            MeetingSectionTitle(title: "Coming Up")
            if events.isEmpty {
                HStack(spacing: 6) {
                    Text("No meetings today or tomorrow")
                    InfoButton(text: "Meetings come from the Calendar app. To see those of Teams, Outlook or Google, add the account in System Settings › Internet Accounts.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                VStack(spacing: MeetingCardMetrics.spacing) {
                    ForEach(shown) { MeetingEventRow(event: $0, date: date) }
                }
                if events.count > Self.shortCount {
                    Button(showsAll ? "Show Fewer" : "Show \(events.count - Self.shortCount) More") {
                        showsAll.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .padding(.leading, 4)
                }
            }
        }
    }
}

private struct CalendarOffer: View {
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Show meetings from your calendar")
                Text("Join and record them from here. Your calendar stays on this Mac.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Not Now", action: onDismiss)
                .help("You can allow it later in Settings.")
            PermissionActionButton(permission: .calendar)
        }
        .padding(.horizontal, MeetingCardMetrics.inset)
        .padding(.vertical, 12)
        .meetingCard()
    }
}

/// A card like those of the recorded meetings.
private struct MeetingEventRow: View {
    let event: MeetingEvent
    let date: Date

    @Environment(MeetingController.self) private var meetings
    @Environment(MeetingCalendar.self) private var calendar

    /// Whether the user is already in the call of this meeting.
    private var isJoined: Bool {
        guard let call = meetings.activeCall else { return false }
        return calendar.event(for: call, at: date)?.id == event.id
    }

    var body: some View {
        HStack(spacing: RecordingRowMetrics.spacing) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: event.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .help(Text(verbatim: event.title))
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if event.isCurrent(at: date) {
                button
                    .fixedSize()
                    .disabled(meetings.phase != .idle)
            }
        }
        .padding(.horizontal, MeetingCardMetrics.inset)
        .padding(.vertical, 12)
        .meetingCard()
        .contentShape(Rectangle())
        .contextMenu {
            if let link = event.link {
                Button("Join Without Recording") { MeetingCalendar.join(link) }
                Button("Copy Meeting Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                }
            }
        }
    }

    @ViewBuilder
    private var button: some View {
        if let link = event.link, !isJoined {
            Menu("Join & Record") {
                Button("Join Without Recording") { MeetingCalendar.join(link) }
                Button("Record Without Joining") { Task { await meetings.start(for: event) } }
            } primaryAction: {
                Task { await meetings.joinAndRecord(event) }
            }
        } else {
            Button("Record") { Task { await meetings.start(for: event) } }
        }
    }

    /// When and where it is, like "3:00 PM · In 8 min · Zoom".
    private var detail: String {
        let minutes = Int((event.start.timeIntervalSince(date) / 60).rounded(.up))
        let when: String? = if minutes <= 0 {
            String(localized: "Now")
        } else if minutes <= 60 {
            String(localized: "In \(minutes) min")
        } else if Calendar.current.isDateInTomorrow(event.start) {
            String(localized: "Tomorrow")
        } else {
            nil
        }
        let time = event.start.formatted(date: .omitted, time: .shortened)
        return [time, when, event.link?.service.name].compactMap { $0 }.joined(separator: " · ")
    }
}
