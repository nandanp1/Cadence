import XCTest
@testable import Cadence

final class MotionTests: XCTestCase {
    func testSeekReconstructionAndContinuousPhase() {
        let words = [LyricWord(text: "under",start: 0,end: 0.6), LyricWord(text: "light",start: 0.6,end: 1.1)]
        let before = ReelPose(0,words: words,at: 0.599999,motion: 1,tempo: 1)
        let after = ReelPose(1,words: words,at: 0.6,motion: 1,tempo: 1)
        XCTAssertEqual(before.phase,after.phase,accuracy: 0.00001)
        XCTAssertEqual(ReelPose(1,words: words,at: 0.71,motion: 1,tempo: 1),
                       ReelPose(1,words: words,at: 0.71,motion: 1,tempo: 1))
        XCTAssertEqual(ReelPose(1,words: words,at: 1.08,motion: 1,tempo: 1).phase,1)
    }
    func testShortBreathCarriesGeometryWithoutAnActiveWord() {
        let words = [LyricWord(text:"Static",start:0,end:1), LyricWord(text:"Light",start:1.13,end:2)]
        let doc=LyricDocument(lines:[LyricLine(text:"Static Light",start:0,end:2,words:words)],quality:.word)
        let plan=ScorePlan(doc)
        XCTAssertNil(doc.sample(at:1.08).wordIndex)
        XCTAssertEqual(plan.restPose(at:1.08)?.visibility,1)
        XCTAssertNil(plan.restPose(at:3))
    }

    func testSemanticsUseTokensAndPhrases() {
        XCTAssertEqual(LyricMotif.classify("Call me home."),.phone)
        XCTAssertEqual(LyricMotif.classify("My photograph"),.photograph)
        XCTAssertEqual(LyricMotif.classify("recall"),.none)
        XCTAssertEqual(LyricMotif.classify("Følg meg"),.none)
    }
    func testConversationQuestionAndResponse() {
        let doc=LyricDocument(lines: [
            LyricLine(text:"Where are you?",start:0,end:2,words:[]),
            LyricLine(text:"On the way.",start:2,end:3,words:[]),
            LyricLine(text:"I can see the light.",start:3,end:5,words:[])
        ],quality:.line)
        let plan=ScorePlan(doc)
        XCTAssertEqual(plan.messages.map(\.outgoing),[false,true,true])
        XCTAssertNil(plan.messageIndex(at:-1))
        XCTAssertEqual(plan.messageIndex(at:2),1)
        XCTAssertEqual(plan.messages[1].motif,.route)
    }
}
