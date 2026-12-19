//
//  AppPopover.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

private let needsPopoverWorkaround: Bool = {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return version.majorVersion == 27 && version.minorVersion == 0
}()

extension View {
    /// On macOS 27.0 an animated popover dismissal can start a second
    /// AppKit window transaction while Core Animation is committing.
    @ViewBuilder
    func appPopover<Content: View>(
        isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        if needsPopoverWorkaround {
            popover(isPresented: isPresented, arrowEdge: .bottom) {
                content()
                    .onReceive(NotificationCenter.default.publisher(for: NSPopover.didShowNotification)) { note in
                        // AppKit handles dismissals from outside the popover.
                        guard let popover = note.object as? NSPopover else { return }
                        popover.animates = false
                        popover.contentViewController?.view.window?.animationBehavior = .none
                    }
            }
            .transaction(value: isPresented.wrappedValue) { transaction in
                // SwiftUI handles dismissals through the binding.
                transaction.disablesAnimations = true
            }
        } else {
            popover(isPresented: isPresented, arrowEdge: .bottom, content: content)
        }
    }
}
