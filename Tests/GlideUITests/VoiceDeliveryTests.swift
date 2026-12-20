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
        settings.correction.aliases = "スラック → Slack\nフラッグ → Slack"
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
            speech.enqueueDelivery(apple: "スラック開いて") { "フラッグ開いて" }
            speech.enqueueDelivery(apple: "次へ") { "次へ" }
            await fulfillment(of: [done], timeout: 2)
            XCTAssertEqual(output, [active ? "Slack開いて" : "フラッグ開いて", "次へ"])
        }
    }

    func testNoDecisionDeliversTheOriginalOnce() async throws {
        let speech = try listener(true) { _ in nil }
        let done = expectation(description: "original")
        speech.onUtterance = { text in
            XCTAssertEqual(text, "フラッグ開いて")
            done.fulfill()
        }
        speech.enqueueDelivery(apple: "スラック開いて") { "フラッグ開いて" }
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
        speech.enqueueDelivery(apple: "フラッグ開いて") { "フラッグ開いて" }
        speech.enqueueDelivery(apple: "次へ") { "次へ" }
        await fulfillment(of: [started], timeout: 2)
        speech.cancelPendingDeliveries()
        wait?.resume()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertFalse(speech.hasPendingDelivery)
    }
}
