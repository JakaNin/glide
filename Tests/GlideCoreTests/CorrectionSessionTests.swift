import XCTest
@testable import GlideCore

final class CorrectionSessionTests: XCTestCase {
    @MainActor func testHTTPIsOneShotWithSeparateInstructions() async throws {
        let server = StubServer()
        defer { server.unregister() }
        server.enqueueChat(.sse(SSE.reply(["B"])), .sse(SSE.reply(["A"])), .sse(SSE.reply(["B\nopen Mail"])))
        let urlSession = server.makeURLSession()
        var config = ModelPreset.minimax.makeConfig(apiKey: "test", systemPrompt: "AGENT_ONLY")
        config.exampleUser = "AGENT_ONLY"
        config.exampleReply = "AGENT_ONLY"
        let request = try XCTUnwrap(VoiceCorrection(text: "スラック開いて", apple: "Open SLACK!", aliases: "スラック → Slack",
                                                    instructions: "MY_SPELLING", includeApple: false))
        for expected in [request.candidate, request.original, nil] {
            let value = await request.reviewAPI(config, urlSession: urlSession)
            XCTAssertEqual(value, expected)
        }
        XCTAssertEqual(server.chatRequests.count, 3)
        for body in server.chatRequests {
            XCTAssertEqual(body.messages.count, 1)
            XCTAssertTrue(body.bodyText.contains("MY_SPELLING"))
            XCTAssertFalse(body.bodyText.contains("AGENT_ONLY"))
            XCTAssertFalse(body.bodyText.contains("Open SLACK!"))
        }
    }

    @MainActor func testTimeoutCleansUpAndDiscardsLateReply() async throws {
        let request = try XCTUnwrap(VoiceCorrection(text: "スラック開いて", apple: "スラック開いて", aliases: "スラック → Slack"))
        let session = MockSession()
        let result = await request.reviewOnce(session, timeout: .milliseconds(15))
        XCTAssertNil(result)
        XCTAssertFalse(session.isRunning)
        XCTAssertNil(session.eventHandler)
        XCTAssertNil(session.sent.first?.image)
        XCTAssertEqual(session.sentTexts, [request.input])
    }
}
