import CoreGraphics
import Testing
@testable import BismuthMobileKit

@Suite struct FoldLayoutTests {
    let container = CGRect(x: 0, y: 0, width: 400, height: 800)

    @Test func noRegionsIsFlat() {
        #expect(FoldLayout.place(container: container, divisions: []) == .flat)
    }

    @Test func horizontalBandSplitsAtItsEdges() {
        let band = CGRect(x: 0, y: 380, width: 400, height: 40)
        #expect(FoldLayout.place(container: container, divisions: [band]) == .splitAtFold(transcriptMaxY: 380, composerMinY: 420))
    }

    @Test func verticalBandIsFlat() {
        let band = CGRect(x: 180, y: 0, width: 40, height: 800)
        #expect(FoldLayout.place(container: container, divisions: [band]) == .flat)
    }

    @Test func divisionOutsideTheContainerIsFlat() {
        #expect(FoldLayout.place(container: container, divisions: [CGRect(x: 0, y: 900, width: 400, height: 40)]) == .flat)
        #expect(FoldLayout.place(container: container, divisions: [CGRect(x: 500, y: 380, width: 400, height: 40)]) == .flat)
    }

    @Test func bandOnTheContainerEdgeIsFlat() {
        #expect(FoldLayout.place(container: container, divisions: [CGRect(x: 0, y: 0, width: 400, height: 40)]) == .flat)
    }

    @Test func emptyContainerIsFlat() {
        #expect(FoldLayout.place(container: .zero, divisions: [CGRect(x: 0, y: 0, width: 10, height: 10)]) == .flat)
    }

    @Test func offsetContainerUsesItsOwnSpace() {
        let offset = CGRect(x: 0, y: 100, width: 400, height: 600)
        let band = CGRect(x: 0, y: 380, width: 400, height: 40)
        #expect(FoldLayout.place(container: offset, divisions: [band]) == .splitAtFold(transcriptMaxY: 380, composerMinY: 420))
    }

    @Test func firstQualifyingRegionWins() {
        let vertical = CGRect(x: 180, y: 0, width: 40, height: 800)
        let first = CGRect(x: 0, y: 300, width: 400, height: 20)
        let second = CGRect(x: 0, y: 500, width: 400, height: 20)
        #expect(FoldLayout.place(container: container, divisions: [vertical, first, second]) == .splitAtFold(transcriptMaxY: 300, composerMinY: 320))
    }

    @Test func widthThresholdIsNinetyPercent() {
        #expect(FoldLayout.place(container: container, divisions: [CGRect(x: 0, y: 380, width: 360, height: 40)])
                == .splitAtFold(transcriptMaxY: 380, composerMinY: 420))
        #expect(FoldLayout.place(container: container, divisions: [CGRect(x: 0, y: 380, width: 359, height: 40)]) == .flat)
    }
}
