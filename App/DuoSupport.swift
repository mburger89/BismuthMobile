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

/// True while a fold divides the display. Never true on a flat display.
struct FoldState: ViewModifier {
    @Binding var isFolded: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onGeometryChange(for: Bool.self) { proxy in
                proxy.reservedRegions(kind: .division).contains { $0.isActive }
            } action: { isFolded = $0 }
        } else {
            content
        }
    }
}

extension View {
    func trackingFold(_ isFolded: Binding<Bool>) -> some View { modifier(FoldState(isFolded: isFolded)) }
}

/// The transcript and the composer. On iOS 27.1 and later an overlay arrangement keeps the composer over the
/// bottom of the transcript on a flat display, and puts the composer under the fold and the transcript above it
/// when the Duo is partly folded. Earlier systems use a bottom inset.
struct ComposerArrangement<Transcript: View, Composer: View>: View {
    @ViewBuilder let transcript: Transcript
    @ViewBuilder let composer: Composer
    @State private var isFolded = false
    @State private var composerHeight: CGFloat = 0

    var body: some View {
        if #available(iOS 27.1, *) {
            ArrangementView {
                composer
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                    // Flat display: the primary view covers the whole arrangement, so pin the composer to its bottom.
                    .frame(maxHeight: .infinity, alignment: .bottom)
            } secondary: {
                transcript
                    .contentMargins(.bottom, isFolded ? 0 : composerHeight, for: .scrollContent)
                    .contentMargins(.bottom, isFolded ? 0 : composerHeight, for: .scrollIndicators)
            }
            .arrangementViewStyle(.overlay)
            .trackingFold($isFolded)
        } else {
            transcript.safeAreaInset(edge: .bottom) { composer }
        }
    }
}
