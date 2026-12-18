//
//  ModelLoadProgressBar.swift
//  FlashWhisper
//

import SwiftUI

/// A progress bar for the selected model while it loads.
///
/// Core ML does not say how far a load has got, so the bar is an estimate
/// from how long this model took the last time. It never reaches the end by
/// itself: it is gone when the load is done.
struct ModelLoadProgressBar: View {
    @Environment(SpeechModelManager.self) private var models

    var body: some View {
        if models.loadState == .loading, let estimate = models.loadEstimate {
            TimelineView(.periodic(from: estimate.startedAt, by: 0.1)) { timeline in
                ProgressView(value: estimate.fraction(at: timeline.date))
                    .progressViewStyle(.linear)
                    .controlSize(.small)
            }
            .accessibilityLabel("Loading model")
        }
    }
}

/// Says what the selected model is doing while it loads: being set up for
/// this Mac, which happens once and takes a while, or simply loading.
struct ModelLoadStatusText: View {
    /// Whether to add that the long wait is a one-off, where there is room.
    var showsDetail = false

    @Environment(SpeechModelManager.self) private var models

    var body: some View {
        if let estimate = models.loadEstimate {
            TimelineView(.periodic(from: estimate.startedAt, by: 0.5)) { timeline in
                if estimate.isCompiling(at: timeline.date) {
                    if showsDetail {
                        Text("Optimizing for this Mac… First time only.")
                    } else {
                        Text("Optimizing for this Mac…")
                    }
                } else {
                    Text("Loading…")
                }
            }
        } else {
            Text("Loading…")
        }
    }
}

extension SpeechModelManager.LoadEstimate {
    /// Whether the system is compiling the model: on its first load, and on
    /// a later one that has gone on too long to be coming from the cache.
    nonisolated func isCompiling(at date: Date) -> Bool {
        isFirstLoad || date.timeIntervalSince(startedAt) > SpeechModelManager.compilingAfterSeconds
    }

    /// How full the bar is at `date`, from 0 to 1.
    ///
    /// Rises evenly to 90% over the expected time. A load that takes longer
    /// keeps creeping towards 99%, ever more slowly, so the bar never looks
    /// stuck and never claims to be done.
    nonisolated func fraction(at date: Date) -> Double {
        let elapsed = max(date.timeIntervalSince(startedAt), 0)
        let expected = isCompiling(at: date) ? firstLoadSeconds : cachedLoadSeconds
        let share = elapsed / max(expected, 0.1)
        if share < 1 { return 0.02 + 0.88 * share }
        return 0.9 + 0.09 * (1 - exp(-(share - 1)))
    }
}
