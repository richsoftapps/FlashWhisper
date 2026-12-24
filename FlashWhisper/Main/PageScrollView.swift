//
//  PageScrollView.swift
//  FlashWhisper
//

import SwiftUI

/// Where a page's list was left: the day at the top and how far into it. Not
/// an offset from the top of the list, which is only estimated while the days
/// above have not been laid out. Not observed: it changes as the list scrolls,
/// and only matters when it comes back.
final class PageScroll {
    fileprivate struct Place {
        var day: Date
        /// The top of the day's recordings, down from the top of the list's window.
        var minY: CGFloat
    }

    fileprivate var days: [Date: CGRect] = [:]
    fileprivate var y: CGFloat = 0
    /// Where to go back to, until the list is there.
    fileprivate var pending: Place?

    fileprivate var place: Place? {
        // The list has not moved, or only what is above the days shows.
        guard y > 1, let top = days.filter({ $0.value.maxY > 0 }).min(by: { $0.value.minY < $1.value.minY })
        else { return nil }
        return Place(day: top.key, minY: top.value.minY)
    }

    func reset() {
        pending = nil
        days = [:]
        y = 0
    }
}

/// A page's list, which comes back where it was left after a detail screen or
/// another page took its place. Its days are marked with `scrollDay`, and are
/// the ids of a `ForEach`.
struct PageScrollView<Content: View>: View {
    let scroll: PageScroll
    /// Goes back to the top each time it changes.
    var topRequests = 0
    @ViewBuilder var content: Content

    @State private var position = ScrollPosition()

    var body: some View {
        ScrollViewReader { reader in
            ScrollView { content }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
                    scroll.y = y
                }
                .onChange(of: topRequests) {
                    scroll.pending = nil
                    position.scrollTo(edge: .top)
                }
                .task { await restore(with: reader) }
        }
        .environment(\.pageScroll, scroll)
        .onDisappear {
            // Unless it went away before it was back in place.
            if scroll.pending == nil { scroll.pending = scroll.place }
            scroll.days = [:]
        }
    }

    /// Goes to the day first, which lays it out, then to the place in it.
    private func restore(with reader: ScrollViewProxy) async {
        guard let place = scroll.pending else { return }
        reader.scrollTo(place.day, anchor: .top)
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, scroll.pending != nil else { return }
            guard let frame = scroll.days[place.day] else { continue }
            let distance = frame.minY - place.minY
            if abs(distance) < 1 { break }
            position.scrollTo(y: scroll.y + distance)
        }
        scroll.pending = nil
    }
}

extension EnvironmentValues {
    @Entry fileprivate var pageScroll: PageScroll?
}

extension View {
    /// Marks the recordings of a day in a `PageScrollView`.
    func scrollDay(_ day: Date) -> some View { modifier(ScrollDay(day: day)) }
}

private struct ScrollDay: ViewModifier {
    let day: Date
    @Environment(\.pageScroll) private var scroll

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { [scroll] in
                scroll?.days[day] = $0
            }
            .onDisappear { [scroll] in scroll?.days[day] = nil }
    }
}
