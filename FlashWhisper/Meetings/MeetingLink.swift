//
//  MeetingLink.swift
//  FlashWhisper
//

import Foundation

/// The link that joins an online meeting, as found in a calendar event.
nonisolated struct MeetingLink: Equatable, Sendable {
    enum Service: CaseIterable, Sendable {
        case teams
        case zoom
        case meet
        case webex
        case faceTime
        case slack

        var name: String {
            switch self {
            case .teams: "Microsoft Teams"
            case .zoom: "Zoom"
            case .meet: "Google Meet"
            case .webex: "Webex"
            case .faceTime: "FaceTime"
            case .slack: "Slack"
            }
        }

        /// Whether `url` joins a meeting of this service. Its other pages,
        /// like the dial-in numbers and options in an invitation, do not.
        fileprivate func joins(_ url: URL) -> Bool {
            guard let host = url.host()?.lowercased() else { return false }
            let path = url.path().lowercased()
            func isHost(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
            switch self {
            case .teams:
                return (isHost("teams.microsoft.com") || isHost("teams.live.com") || isHost("teams.microsoft.us")
                    || isHost("teams.cloud.microsoft"))
                    && (path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/"))
            case .zoom:
                return (isHost("zoom.us") || isHost("zoomgov.com") || isHost("zoom.com"))
                    && ["/j/", "/my/", "/w/", "/s/"].contains { path.hasPrefix($0) }
            case .meet:
                // Like "abc-defg-hij", or a name under "lookup".
                return host == "meet.google.com"
                    && (path.hasPrefix("/lookup/") || path.wholeMatch(of: /\/[a-z]{3,4}-[a-z]{3,4}-[a-z]{3,4}\/?/) != nil)
            case .webex:
                return isHost("webex.com")
                    && (path.contains("/j.php") || path.hasPrefix("/meet/") || path.hasPrefix("/join/")
                        || path.contains("/meet/"))
            case .faceTime:
                return host == "facetime.apple.com" && path.hasPrefix("/join")
            case .slack:
                return host == "app.slack.com" && path.hasPrefix("/huddle/")
            }
        }
    }

    let service: Service
    let url: URL

    /// The first link in any of `texts` that joins a meeting.
    static func find(in texts: [String?]) -> MeetingLink? {
        for case let text? in texts where !text.isEmpty {
            // Invitations are often HTML, where an address has its "&" escaped.
            let text = text.replacingOccurrences(of: "&amp;", with: "&")
            for match in text.matches(of: /https?:\/\/[^\s<>"\\]+/.ignoresCase()) {
                let address = String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!)]}'"))
                guard let found = URL(string: address) else { continue }
                let url = unwrapped(found)
                if let service = Service.allCases.first(where: { $0.joins(url) }) {
                    return MeetingLink(service: service, url: url)
                }
            }
        }
        return nil
    }

    /// The address inside one that a mail server has wrapped to check it, as
    /// Outlook does with every link in a company's invitations.
    private static func unwrapped(_ url: URL) -> URL {
        guard let host = url.host()?.lowercased() else { return url }
        let name: String
        if host.hasSuffix(".safelinks.protection.outlook.com") {
            name = "url"
        } else if host == "www.google.com", url.path() == "/url" {
            name = "q"
        } else {
            return url
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        guard let inner = items?.first(where: { $0.name == name })?.value.flatMap(URL.init(string:)),
              inner.scheme == "https" || inner.scheme == "http" else { return url }
        return inner
    }

    /// The address that opens the meeting in the service's own app, without
    /// the browser page in between. `nil` where only the web address is known
    /// to work.
    var appURL: URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch service {
        case .teams:
            guard parts.host?.lowercased() == "teams.microsoft.com", url.path().hasPrefix("/l/meetup-join/") else { return nil }
            parts.scheme = "msteams"
            return parts.url
        case .zoom:
            let path = url.pathComponents
            guard path.count == 3, path[1] == "j", path[2].allSatisfy(\.isNumber) else { return nil }
            parts.scheme = "zoommtg"
            parts.path = "/join"
            parts.queryItems = [URLQueryItem(name: "confno", value: path[2])]
                + (parts.queryItems ?? []).filter { $0.name == "pwd" || $0.name == "tk" }
            return parts.url
        case .meet, .webex, .faceTime, .slack:
            return nil
        }
    }
}
