//
//  MeetingCalendar.swift
//  FlashWhisper
//

import AppKit
import EventKit
import Observation

/// A meeting in the user's calendar.
nonisolated struct MeetingEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    /// How to join it. `nil` for one held in a room.
    let link: MeetingLink?

    /// Whether it is on, or about to be, so that joining it makes sense.
    func isCurrent(at date: Date) -> Bool {
        start.addingTimeInterval(-10 * 60) <= date && date < end
    }
}

/// The meetings coming up, from the Calendar app. It has those of Outlook,
/// Teams and Google too once their accounts are added to the Mac, so no
/// sign-in is needed here. Read only, and nothing leaves the Mac.
@Observable
final class MeetingCalendar {
    /// Meetings of today and tomorrow that are not over, soonest first.
    private(set) var events: [MeetingEvent] = []
    /// Whether the calendar has been read, so that no events means none.
    private(set) var isLoaded = false

    @ObservationIgnored private let reader = CalendarReader()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var changesTask: Task<Void, Never>?

    init() {
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        changesTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) {
                await self?.refresh()
            }
        }
    }

    static var status: PermissionStatus {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        // Being allowed to add events does not show those that are there.
        default: .denied
        }
    }

    static func requestAccess() async {
        do {
            _ = try await EKEventStore().requestFullAccessToEvents()
        } catch {
            ErrorLog.record(error, in: "Calendar")
        }
    }

    func refresh() async {
        guard Self.status == .granted else {
            if isLoaded {
                events = []
                isLoaded = false
            }
            return
        }
        let found = await reader.upcoming()
        if events != found { events = found }
        if !isLoaded { isLoaded = true }
    }

    /// The meeting that a recording started now is most likely of.
    /// - Parameter call: The call under way. An event that is joined in
    ///   another app is not it.
    func event(for call: MeetingCallDetector.Call?, at date: Date = .now) -> MeetingEvent? {
        events
            .filter { event in
                guard event.isCurrent(at: date) else { return false }
                guard let call else { return true }
                guard let service = event.link?.service else { return false }
                // Any of them can be joined in a browser.
                return call.isBrowser || call.appName == service.name
            }
            .min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    /// Opens the meeting in its app if that is installed, or in the browser.
    static func join(_ link: MeetingLink) {
        if let appURL = link.appURL, NSWorkspace.shared.urlForApplication(toOpen: appURL) != nil,
           NSWorkspace.shared.open(appURL) {
            return
        }
        NSWorkspace.shared.open(link.url)
    }
}

/// Reads the calendar off the main thread: a large one takes a moment.
private actor CalendarReader {
    /// Made once access is given: a store made before does not see the events.
    private var store: EKEventStore?

    func upcoming() -> [MeetingEvent] {
        let store = store ?? EKEventStore()
        self.store = store
        let now = Date.now
        let calendar = Calendar.current
        guard let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .compactMap(Self.meeting)
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// `nil` for what is not a meeting: a day off, a reminder to oneself, or
    /// something that was cancelled or declined.
    private static func meeting(from event: EKEvent) -> MeetingEvent? {
        guard !event.isAllDay, event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
        let attendees = event.attendees ?? []
        guard attendees.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
        let link = MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes])
        guard link != nil || attendees.count > 1 else { return nil }
        let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingEvent(
            // Each time of a repeating event has the same identifier.
            id: "\(event.calendarItemIdentifier)@\(start.timeIntervalSinceReferenceDate)",
            title: title.isEmpty ? String(localized: "Untitled Meeting") : title,
            start: start, end: end, link: link
        )
    }
}
