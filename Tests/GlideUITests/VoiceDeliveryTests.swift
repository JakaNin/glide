import XCTest
import GlideCore
@testable import Glide

@MainActor
final class VoiceDeliveryTests: XCTestCase {
    private func listener(_ enabled: Bool, review: @escaping @MainActor (VoiceCorrection) async -> String?) throws -> SpeechListener {
        let domain = "GlideVoiceTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.correction.enabled)
        settings.correction.enabled = enabled
        settings.correction.select("claude")
        settings.correction.aliases = "fig ma → Figma"
        XCTAssertEqual(AppSettings(defaults: defaults).correction.enabled, enabled)
        return SpeechListener(settings: settings, voiceModel: VoiceModelStore.shared, review: review)
    }

    func testOrderedCorrectionAndBypass() async throws {
        for active in [false, true] {
            let done = expectation(description: "delivered")
            done.expectedFulfillmentCount = 2
            var output: [String] = []
            let speech = try listener(active) { choice in
                XCTAssertTrue(active)
                await Task.yield()
                return choice.candidate
            }
            speech.onUtterance = { output.append($0); done.fulfill() }
            speech.enqueueDelivery(apple: "Open Figma") { "Open fig ma" }
            speech.enqueueDelivery(apple: "Next") { "Next" }
            await fulfillment(of: [done], timeout: 2)
            XCTAssertEqual(output, [active ? "Open Figma" : "Open fig ma", "Next"])
        }
    }

    func testNoDecisionDeliversTheOriginalOnce() async throws {
        let speech = try listener(true) { _ in nil }
        let done = expectation(description: "original")
        speech.onUtterance = { text in
            XCTAssertEqual(text, "Open fig ma")
            done.fulfill()
        }
        speech.enqueueDelivery(apple: "Open Figma") { "Open fig ma" }
        await fulfillment(of: [done], timeout: 2)
    }

    func testSpokenStopWithPunctuationBypassesAPendingReview() async throws {
        let speech = try listener(true) { _ in XCTFail("Cancelled command reached review"); return nil }
        let done = expectation(description: "stop")
        speech.onUtterance = { text in
            XCTAssertEqual(text, "Stop.")
            done.fulfill()
        }
        speech.enqueueDelivery(apple: "Open fig ma") { "Open fig ma" }
        speech.enqueueDelivery(apple: "Stop.") { "Stop." }
        await fulfillment(of: [done], timeout: 2)
    }

    func testCancelDropsInFlightAndQueuedUtterances() async throws {
        let started = expectation(description: "choosing")
        let finished = expectation(description: "late result")
        var wait: CheckedContinuation<Void, Never>?
        let speech = try listener(true) { choice in
            await withCheckedContinuation { wait = $0; started.fulfill() }
            finished.fulfill()
            return choice.candidate
        }
        speech.onUtterance = { _ in XCTFail("Stopped task was delivered") }
        speech.enqueueDelivery(apple: "Open fig ma") { "Open fig ma" }
        speech.enqueueDelivery(apple: "Next") { "Next" }
        await fulfillment(of: [started], timeout: 2)
        speech.cancelPendingDeliveries()
        wait?.resume()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertFalse(speech.hasPendingDelivery)
    }
}
