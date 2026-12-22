//
//  PageBar.swift
//  FlashWhisper
//

import SwiftUI

/// The top row of a page, in one line with the window controls, as in Mail.
/// What needs the user's attention shows right under it, on every page.
struct PageBar<Content: View>: View {
    @ViewBuilder var content: Content

    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                content
            }
            .controlSize(.large)
            .padding(.leading, navigation.isSidebarVisible ? 28 : WindowBar.toggleLeading + SidebarToggle.size + 16)
            .padding(.trailing, 16)
            .frame(height: WindowBar.height)
            .frame(maxWidth: .infinity)
            .background(WindowDragArea())

            PermissionBar()
            WindowNotices()
        }
        // In a window with a toolbar, a list draws up to the top of the window
        // as it scrolls. It must not show through.
        .background(Color.contentBackground)
        .zIndex(1)
    }
}

/// The bar of a page of the sidebar: its name with a line about it below, and
/// at the end what can be done there.
struct PageHeader<Subtitle: View, Actions: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var subtitle: Subtitle
    @ViewBuilder var actions: Actions

    var body: some View {
        PageBar {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            actions
        }
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: LocalizedStringKey, @ViewBuilder subtitle: () -> Subtitle) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Measures of the row at the top of the window.
enum WindowBar {
    /// That of a window with a toolbar, which `WindowBarSetup` makes it.
    static let height: CGFloat = 52
    /// Where the sidebar button starts while the sidebar is hidden: clear of
    /// the window controls.
    static let toggleLeading: CGFloat = 91
}

/// Moves the window. Goes behind the controls of a bar.
struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
    }
}

/// Gives the window an empty toolbar, which is what makes macOS center the
/// window controls in a taller bar. The app draws the bar's content itself.
struct WindowBarSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> SetupView { SetupView() }
    func updateNSView(_ view: SetupView, context: Context) {}

    final class SetupView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            window.toolbar = NSToolbar(identifier: "main")
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            // In full screen the empty toolbar would cover the page's own bar.
            window.toolbar?.isVisible = !window.styleMask.contains(.fullScreen)
            NotificationCenter.default.addObserver(
                self, selector: #selector(hideToolbar), name: NSWindow.willEnterFullScreenNotification, object: window
            )
            NotificationCenter.default.addObserver(
                self, selector: #selector(showToolbar), name: NSWindow.didExitFullScreenNotification, object: window
            )
        }

        @objc private func hideToolbar() { window?.toolbar?.isVisible = false }
        @objc private func showToolbar() { window?.toolbar?.isVisible = true }
    }
}
