import Testing
@testable import BismuthMobileKit

@Suite struct ApprovalGateTests {
    let start = ContinuousClock.now

    @Test func nothingCanBeAllowedBeforeTheButtonsAreThere() {
        let gate = ApprovalGate()
        #expect(!gate.canAllow(at: start))
        #expect(gate.canDeny)
    }

    @Test func allowingWaitsUntilTheButtonsHaveStoodStill() {
        var gate = ApprovalGate()
        gate.moved(at: start)
        #expect(!gate.canAllow(at: start + .milliseconds(499)))
        #expect(gate.wait(at: start + .milliseconds(200)) == .milliseconds(300))
        #expect(gate.canAllow(at: start + .milliseconds(500)))
        #expect(gate.wait(at: start + .seconds(2)) == .zero)
    }

    @Test func aMoveStartsTheWaitAgain() {
        var gate = ApprovalGate()
        gate.moved(at: start)
        gate.moved(at: start + .seconds(3))
        #expect(!gate.canAllow(at: start + .milliseconds(3_400)))
        #expect(gate.canAllow(at: start + .milliseconds(3_500)))
    }

    @Test func oneAnswerAtATimeUntilTheMacReplies() {
        var gate = ApprovalGate()
        gate.moved(at: start)
        let later = start + .seconds(1)
        let first = gate.send(allows: true, at: later)
        #expect(first)
        #expect(!gate.canAllow(at: later))
        #expect(!gate.canDeny)
        let second = gate.send(allows: false, at: later)
        #expect(!second)
        gate.answered()
        #expect(gate.canAllow(at: later))
        #expect(gate.canDeny)
    }

    /// What VoiceOver or a keyboard presses goes the same way.
    @Test func anAllowThatComesTooSoonIsDroppedAndADenyIsNot() {
        var gate = ApprovalGate()
        gate.moved(at: start)
        let allowed = gate.send(allows: true, at: start)
        #expect(!allowed)
        let denied = gate.send(allows: false, at: start)
        #expect(denied)
    }

    /// Settled and moved again before the view looked: the count tells it to wait once more, and the gate opens.
    @Test func theGateOpensAgainAfterAMoveNobodySawItClosedFor() {
        var gate = ApprovalGate()
        gate.moved(at: start)
        let seen = gate.moves
        let first = gate.settle(at: start + .milliseconds(500))
        #expect(first == nil && gate.isSettled)
        gate.moved(at: start + .seconds(1))
        #expect(!gate.isSettled)
        #expect(gate.moves > seen)
        let early = gate.settle(at: start + .milliseconds(1_200))
        #expect(early == .milliseconds(300) && !gate.isSettled)
        let late = gate.settle(at: start + .milliseconds(1_500))
        #expect(late == nil && gate.isSettled)
    }
}
