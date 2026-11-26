import Foundation
import Testing
@testable import MotingTranslation

private actor Probe {
    var calls: [String] = []
    func record(_ value: String) { calls.append(value) }
}

private struct FakeTranslator: TextTranslating {
    let probe: Probe
    var delay: Duration = .milliseconds(30)
    func translate(_ text: String, context: String,
                   onUpdate: @escaping @Sendable (String) async -> Void) async throws -> String {
        await probe.record(text)
        try await Task.sleep(for: delay)
        await onUpdate("译文：" + text)
        return "译文：" + text
    }
}

private actor FailsOnceTranslator: TextTranslating {
    var calls = 0
    func translate(_ text: String, context: String,
                   onUpdate: @escaping @Sendable (String) async -> Void) async throws -> String {
        calls += 1
        await onUpdate("部分译文")
        if calls == 1 { throw TranslationError.invalidResponse }
        return "完整译文"
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<200 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("等待字幕超时")
}

@Suite @MainActor struct LiveTranslationTests {
    @Test func translatesDuringContinuousSpeechAndCoalescesFinal() async throws {
        let probe = Probe(), id = UUID()
        let engine = LiveTranslation(interval: .milliseconds(10), makeTranslator: { _ in FakeTranslator(probe: probe) })
        engine.submit(id: id, text: "We should ship the", isFinal: false)
        engine.submit(id: id, text: "We should ship the update", isFinal: false)
        try await waitUntil { engine.captions[id]?.isTranslating == true }
        engine.submit(id: id, text: "We should ship the update on Friday", isFinal: false)
        engine.submit(id: id, text: "We should ship the update on Monday.", isFinal: true)
        try await waitUntil { engine.captions[id]?.isComplete == true }
        #expect(engine.captions[id]?.text == "译文：We should ship the update on Monday.")
        let calls = await probe.calls
        #expect(calls.first == "We should ship the")
        #expect(calls.last == "We should ship the update on Monday.")
        #expect(calls.count == 2, "中间草稿必须合并，不积压每个单词的请求")
    }

    @Test func resetAndRetractRejectLateResults() async throws {
        let probe = Probe(), id = UUID()
        let engine = LiveTranslation(makeTranslator: { _ in FakeTranslator(probe: probe) })
        engine.submit(id: id, text: "Keep the original recording", isFinal: true)
        try await waitUntil { engine.isWorking }
        engine.reset()
        try await Task.sleep(for: .milliseconds(60))
        #expect(engine.captions.isEmpty)
        engine.submit(id: id, text: "Removed caption", isFinal: true)
        try await waitUntil { engine.isWorking }
        engine.remove(id)
        try await Task.sleep(for: .milliseconds(60))
        #expect(engine.captions[id] == nil)
    }

    @Test func duplicateFinalDoesNotRunInferenceAgain() async throws {
        let probe = Probe(), id = UUID()
        let engine = LiveTranslation(makeTranslator: { _ in FakeTranslator(probe: probe) })
        engine.submit(id: id, text: "The budget is approved.", isFinal: true)
        try await waitUntil { engine.captions[id]?.isComplete == true }
        engine.submit(id: id, text: "The budget is approved.", isFinal: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await probe.calls.count == 1)
    }

    @Test func streamsTheStableTailBeforeASREndpoint() async throws {
        let probe = Probe(), id = UUID()
        let engine = LiveTranslation(interval: .milliseconds(350), makeTranslator: { _ in FakeTranslator(probe: probe) })
        engine.submit(id: id, text: "The launch moves to Monday", isFinal: false)
        try await waitUntil { engine.captions[id]?.text == "译文：The launch moves to Monday" }
        #expect(engine.captions[id]?.isComplete == false)
        engine.submit(id: id, text: "The launch moves to Monday", isFinal: true)
        #expect(engine.captions[id]?.isComplete == true)
        #expect(await probe.calls.count == 1)
    }

    @Test func disablingTranslationCancelsPendingWork() async throws {
        let probe = Probe(), id = UUID()
        let engine = LiveTranslation(makeTranslator: { _ in FakeTranslator(probe: probe) })
        engine.submit(id: id, text: "Hello from the meeting", isFinal: false)
        engine.settings.enabled = false
        try await Task.sleep(for: .milliseconds(60))
        #expect(await probe.calls.isEmpty)
        #expect(engine.captions.isEmpty)
    }

    @Test func retryDoesNotMistakeInterruptedOutputForSuccessfulTranslation() async throws {
        let client = FailsOnceTranslator(), id = UUID()
        let engine = LiveTranslation(makeTranslator: { _ in client })
        engine.submit(id: id, text: "Please keep the rollback switch ready.", isFinal: true)
        try await waitUntil { engine.error != nil }
        #expect(engine.captions[id]?.isComplete == false)
        engine.retry()
        try await waitUntil { engine.captions[id]?.isComplete == true }
        #expect(engine.captions[id]?.text == "完整译文")
        #expect(await client.calls == 2)
    }

    @Test func leavesChineseAndMicrophoneFilteringToCaller() {
        let engine = LiveTranslation()
        engine.submit(id: UUID(), text: "我们周一发布。", isFinal: true)
        #expect(!engine.isWorking)
        #expect(engine.captions.isEmpty)
        #expect(LiveTranslation.stablePrefix("We can ship Friday", "We can ship Monday") == "We can ship")
    }
}

@Test func translationEndpointMustRemainLocal() {
    var settings = TranslationSettings()
    #expect(settings.endpoint?.absoluteString == "http://127.0.0.1:11434/api/chat")
    for address in ["https://example.com", "http://localhost.evil.test", "file:///tmp", "http://user:pass@localhost:11434", "http://localhost:11434?redirect=evil"] {
        settings.baseURL = address
        #expect(settings.endpoint == nil)
    }
}
