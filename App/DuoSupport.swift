import BismuthMobileKit
import SwiftUI

// iPhone Duo adoption helpers. The Duo APIs arrive in iOS 27.0/27.1 and the app still deploys to iOS 26,
// so each helper falls back to the plain behaviour when the API is missing.

extension ToolbarItemPlacement {
    /// The prominent Done / Save / Send item: pinned at the top of the vertical bar when the system has one.
    static var prominentAction: ToolbarItemPlacement {
        if #available(iOS 27.0, *) { .topBarPinnedTrailing } else { .confirmationAction }
    }

    /// A prominent navigation item that must stay visible (Task card, Stop).
    static var pinnedAction: ToolbarItemPlacement {
        if #available(iOS 27.0, *) { .topBarPinnedTrailing } else { .topBarTrailing }
    }
}

/// How early the system moves a toolbar item into the overflow menu when a bar runs out of room.
enum BarPriority {
    /// Stays longest, then `medium`, then `normal`; `low` goes to the overflow menu first.
    case high, medium, normal, low
}

extension ToolbarContent {
    /// Keeps higher-priority items visible longest and sends `.low` items to the overflow menu first.
    @ToolbarContentBuilder
    func overflow(_ priority: BarPriority) -> some ToolbarContent {
        if #available(iOS 27.0, *) {
            switch priority {
            case .high: self.visibilityPriority(.high)
            case .medium: self.visibilityPriority(ToolbarItemVisibilityPriority(lowerThan: .high))
            case .normal: self.visibilityPriority(ToolbarItemVisibilityPriority(lowerThan: ToolbarItemVisibilityPriority(lowerThan: .high)))
            case .low: self.visibilityPriority(.low)
            }
        } else {
            self
        }
    }
}

/// The transcript and the composer. Before iOS 27.1 the composer is a bottom inset. From 27.1 the chat reads the fold from
/// `reservedRegions`; with a horizontal fold across it (laptop pose) the transcript fills the part above the fold and the
/// composer the part below, and nothing sits on the fold. The layout is one stack in both cases, so the composer keeps its
/// draft when the Duo folds or opens.
struct ComposerArrangement<Transcript: View, Composer: View>: View {
    @ViewBuilder let transcript: Transcript
    @ViewBuilder let composer: Composer

    var body: some View {
        if #available(iOS 27.1, *) {
            GeometryReader { proxy in
                let placement = FoldLayout.place(container: CGRect(origin: .zero, size: proxy.size),
                                                 divisions: proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame))
                VStack(spacing: 0) {
                    transcript.frame(maxHeight: transcriptHeight(placement))
                    Color.clear.frame(height: gap(placement)).allowsHitTesting(false).accessibilityHidden(true)
                    composer
                }
            }
        } else {
            transcript.safeAreaInset(edge: .bottom) { composer }
        }
    }

    private func transcriptHeight(_ placement: FoldPlacement) -> CGFloat {
        if case .splitAtFold(let top, _) = placement { top } else { .infinity }
    }

    private func gap(_ placement: FoldPlacement) -> CGFloat {
        if case .splitAtFold(let top, let bottom) = placement { bottom - top } else { 0 }
    }
}
