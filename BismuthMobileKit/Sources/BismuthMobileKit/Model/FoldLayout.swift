import CoreGraphics

/// Where the chat's transcript and composer go, given the fold of a folding display.
public enum FoldPlacement: Equatable, Sendable {
    /// No fold across the view: the composer sits at the bottom, as on any iPhone.
    case flat
    /// A horizontal fold crosses the view (laptop pose): the transcript ends at `transcriptMaxY`, the composer starts at
    /// `composerMinY`, and nothing is placed between. Both are in the container's coordinate space.
    case splitAtFold(transcriptMaxY: CGFloat, composerMinY: CGFloat)
}

public enum FoldLayout {
    /// `divisions` are the frames of the active division regions, in the same coordinate space as `container`.
    /// Only a band that runs across the container's width and sits strictly inside its height splits the chat; a vertical
    /// band (book pose) leaves columns to the split view, so it and any division outside the container give `.flat`.
    public static func place(container: CGRect, divisions: [CGRect]) -> FoldPlacement {
        guard container.width > 0, container.height > 0 else { return .flat }
        for division in divisions {
            let band = division.intersection(container)
            guard !band.isNull, band.height > 0,
                  band.width >= container.width * 0.9,
                  band.height < container.height,
                  band.minY > container.minY, band.maxY < container.maxY else { continue }
            return .splitAtFold(transcriptMaxY: band.minY, composerMinY: band.maxY)
        }
        return .flat
    }
}
