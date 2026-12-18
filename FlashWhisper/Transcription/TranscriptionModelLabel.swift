//
//  TranscriptionModelLabel.swift
//  FlashWhisper
//

import SwiftUI

/// The model saved with a transcript, independent of the current selection.
struct TranscriptionModelLabel: View {
    let name: String?

    var body: some View {
        Label {
            if let name {
                Text("Transcribed with \(name)")
            } else {
                Text("Model not recorded")
            }
        } icon: {
            Image(systemName: "cpu").imageScale(.small)
        }
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
