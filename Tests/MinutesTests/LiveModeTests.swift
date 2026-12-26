import XCTest
@testable import Minutes

final class LiveModeTests: XCTestCase {
    func testSpeakerRolesAndContextAreSeparated() throws {
        let answer = "I cut latency by half"
        let speech = "[7s] Others: " + answer
        let context = "Role: backend"
        let input = LiveUpdate.input(previous: "", speech: speech, mode: .interview, reference: context)
        XCTAssertTrue(input.contains(context))
        XCTAssertFalse(LiveUpdate.input(previous: "", speech: speech, reference: context).contains(context))
        XCTAssertTrue(LiveUpdate.prompt(.thai, mode: .interview).contains("ผู้สัมภาษณ์"))
        XCTAssertTrue(LiveUpdate.prompt(.english, mode: .presentation).contains("audience"))
        let draft = try LiveUpdate(#"{"summary":"Latency improved","question":"a paraphrase","reply":"How did you measure latency? And how fast? ?"}"#,
                                   speech: speech, mode: .interview)
        XCTAssertEqual(draft.question, answer)
        XCTAssertEqual(draft.reply, "How did you measure latency?")
    }

    func testInterviewerDoesNotAnswerForCandidate() throws {
        let statement = "[3s] Others: ผมปรับระบบค้นหาให้ทำงานเร็วขึ้นสองเท่าครับ"
        XCTAssertTrue(LiveUpdate.needsDraft(mode: .interview, speech: statement, manual: ""))
        XCTAssertFalse(LiveUpdate.needsDraft(mode: .interview, speech: statement + "\n[8s] Mic: How?", manual: ""))
        let reply = try LiveUpdate(#"{"summary":"ค้นหาเร็วขึ้น","question":"ผมปรับระบบค้นหา","reply":"ผมวัดผลด้วยการจับเวลา"}"#,
                                   speech: statement, mode: .interview, language: .thai)
        XCTAssertTrue(LiveUpdate.isQuestion(reply.reply))
        XCTAssertFalse(reply.reply.contains("ผมวัดผล"))
        let candidate = try LiveUpdate(#"{"summary":"ทีม","question":"ทีมมีกี่คนครับ","reply":"ทีมมี 5 คนครับ"}"#,
                                       speech: "[9s] Others: ทีมมีกี่คนครับ", mode: .interview, language: .thai)
        XCTAssertEqual(candidate.reply, "ทีมมี 5 คนครับ")
    }

    func testPresentationLimitsAndTypedQuestion() throws {
        let input = LiveUpdate.input(previous: "", speech: "", manual: "How much?", mode: .presentation,
                                     reference: String(repeating: "A", count: 2000) + "OVERFLOW")
        XCTAssertFalse(input.contains("OVERFLOW"))
        XCTAssertTrue(input.hasSuffix("How much?"))
        let draft = try LiveUpdate(#"{"summary":"Pricing","question":"","reply":"Ten dollars."}"#,
                                   speech: "", manual: "How much?", mode: .presentation)
        XCTAssertEqual(draft.question, "How much?")
        XCTAssertEqual(draft.reply, "Ten dollars.")
        XCTAssertLessThan(LiveMode.presentation.interval, LiveMode.meeting.interval)
        XCTAssertLessThan(LiveMode.interview.interval, LiveMode.meeting.interval)
    }
}

extension LiveModeTests {
    func testCompactDraftUsesSpokenWordsAndManualOverride() throws {
        let speech = "[2s] Others: How many requests?\n[3s] Mic: Let me check."
        let json = #"{"summary":"Capacity","reply":"850 per second."}"#
        let draft = try LiveUpdate(json, speech: speech, mode: .presentation, compact: true)
        XCTAssertEqual(draft.question, "How many requests?")
        XCTAssertEqual(draft.reply, "850 per second.")
        XCTAssertEqual(try LiveUpdate(json, speech: speech, manual: "Rate?", mode: .presentation, compact: true).question, "Rate?")
        XCTAssertThrowsError(try LiveUpdate(json, speech: speech))
        XCTAssertEqual(try LiveUpdate(#"{"summary":"No questions","reply":""}"#, speech: speech, mode: .presentation, compact: true).question, "")
    }

    func testLiveDecoderAndPrivateHints() {
        let file = URL(fileURLWithPath: "/tmp/fixture")
        let reference = "นักพัฒนา private slide"
        let args = Transcriber.whisperArgs(audio: file, output: file, language: "th", vad: true, live: true, reference: reference)
        XCTAssertTrue(args.contains("-nf"))
        XCTAssertTrue(args.contains("--vad"))
        XCTAssertTrue(args.contains(where: { $0.contains("เซิร์ฟเวอร์") }))
        XCTAssertFalse(args.contains(where: { $0.contains("private slide") }))
        XCTAssertNil(PersonalDictionary.speechHint("", language: "en", reference: reference))
        XCTAssertNil(PersonalDictionary.speechHint("", language: "th", reference: "Finance"))
        XCTAssertEqual(PersonalDictionary.speechHint("MyProduct", language: "th", reference: reference), "Meeting vocabulary MyProduct")
        let final = Transcriber.whisperArgs(audio: file, output: file, language: "th", vad: true, vocabulary: "MyProduct")
        XCTAssertFalse(final.contains("-nf"))
        XCTAssertTrue(final.contains("--carry-initial-prompt"))
    }
}
