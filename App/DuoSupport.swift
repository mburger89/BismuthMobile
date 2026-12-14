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

/// Reports where the fold is, from `reservedRegions`, when the system has them (iOS 27.1).
struct FoldTracking: ViewModifier {
    @Binding var placement: FoldPlacement

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onGeometryChange(for: FoldPlacement.self) { proxy in
                FoldLayout.place(container: CGRect(origin: .zero, size: proxy.size),
                                 divisions: proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame))
            } action: { placement = $0 }
        } else {
            content
        }
    }
}

/// The transcript with the composer as a bottom inset, as on any iPhone. When a horizontal fold crosses the view (laptop
/// pose, iOS 27.1) the transcript is held above the fold, so the composer, still at the bottom, is below it and nothing
/// sits on the fold. The view tree is the same either way, so the composer keeps its draft when the Duo folds or opens.
struct ComposerArrangement<Transcript: View, Composer: View>: View {
    @ViewBuilder let transcript: Transcript
    @ViewBuilder let composer: Composer
    @State private var placement = FoldPlacement.flat

    var body: some View {
        transcript
            .frame(maxHeight: transcriptHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .modifier(FoldTracking(placement: $placement))
    }

    private var transcriptHeight: CGFloat {
        if case .splitAtFold(let top, _) = placement { max(top, 0) } else { .infinity }
    }
}
