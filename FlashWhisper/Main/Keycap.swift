//
//  Keycap.swift
//  FlashWhisper
//

import SwiftUI

/// A key or shortcut drawn as a keyboard key, such as "fn" or "⌘O".
struct Keycap: View {
    let label: String

    var body: some View {
        Text(verbatim: label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 22)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12))
            }
    }
}
