import Testing
@testable import BismuthMobileKit

@Suite struct TranscriptFollowTests {
    @Test func followsWhatArrivesWhenNothingWaits() {
        #expect(TranscriptFollow.toBottom(grew: true, waiting: [], before: []))
        #expect(!TranscriptFollow.toBottom(grew: false, waiting: [], before: ["t1"]))
    }

    @Test func aWaitingCallIsGoneToOnceWhenItAppears() {
        #expect(TranscriptFollow.toBottom(grew: true, waiting: ["t1"], before: []))
        #expect(TranscriptFollow.toBottom(grew: false, waiting: ["t2"], before: ["t1"]))
    }

    @Test func whatArrivesDuringAWaitLeavesTheReaderInPlace() {
        #expect(!TranscriptFollow.toBottom(grew: true, waiting: ["t1"], before: ["t1"]))
    }
}
