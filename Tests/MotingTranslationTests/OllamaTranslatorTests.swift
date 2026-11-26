import Foundation
import Testing
@testable import MotingTranslation

private final class TranslationProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var reply = ""
    nonisolated(unsafe) static var body: [String: Any] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
        }
        Self.body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil,
                                                          headerFields: ["Content-Type": "application/x-ndjson"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private actor Updates {
    var values: [String] = []
    func append(_ text: String) { values.append(text) }
}

@Suite(.serialized) struct OllamaTranslatorTests {
    private func translator() -> OllamaTranslator {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [TranslationProtocol.self]
        return OllamaTranslator(settings: .init(), configuration: cfg)
    }

    @Test func streamsChineseAndRequestsPlainTextWithResidentModel() async throws {
        TranslationProtocol.status = 200
        TranslationProtocol.reply = "{\"message\":{\"content\":\"周一\"},\"done\":false}\n{\"message\":{\"content\":\"发布。\"},\"done\":true}\n"
        let updates = Updates()
        let result = try await translator().translate("Ship on Monday.", context: "The launch was planned for Friday.") {
            await updates.append($0)
        }
        #expect(result == "周一发布。")
        #expect(await updates.values == ["周一", "周一发布。"])
        #expect(TranslationProtocol.body["stream"] as? Bool == true)
        #expect(TranslationProtocol.body["keep_alive"] as? String == "30m")
        #expect(TranslationProtocol.body["format"] == nil, "翻译不是 JSON 纪要")
        let messages = try #require(TranslationProtocol.body["messages"] as? [[String: String]])
        #expect(messages.first?["content"]?.hasSuffix("Ship on Monday.") == true)
    }

    @Test func rejectsTruncatedStreamAndExplainsMissingModel() async throws {
        TranslationProtocol.status = 200
        TranslationProtocol.reply = "{\"message\":{\"content\":\"不完整\"},\"done\":false}\n"
        await #expect(throws: TranslationError.self) { _ = try await translator().translate("Hello", context: "") { _ in } }
        TranslationProtocol.status = 404
        TranslationProtocol.reply = "{}"
        do {
            _ = try await translator().translate("Hello", context: "") { _ in }
            Issue.record("缺模型应当失败")
        } catch TranslationError.missingModel { } catch { Issue.record("错误类型不正确：\(error)") }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MOTING_TRANSLATION_IT"] == "1"))
func localModelTranslatesSyntheticMeeting() async throws {
    let client = OllamaTranslator(settings: .init())
    for source in ["Let's review the timeline.", "We should not launch on Friday. Move the rollout to Monday.", "The budget is fifteen thousand dollars, not fifty thousand."] {
        let start = ContinuousClock.now
        let translated = try await client.translate(source, context: "") { _ in }
        #expect(translated.range(of: "[\\p{Han}]", options: .regularExpression) != nil)
        print("TRANSLATION_BENCH \(start.duration(to: .now)) | \(source) | \(translated)")
    }
    let contextual = try await client.translate("Please keep the rollback switch ready and share the updated timeline.",
                                               context: "Let's move the launch to Monday so the team can monitor the rollout.") { _ in }
    #expect(contextual.contains("回滚"), "不能把前文误当成待翻译内容")
    print("TRANSLATION_CONTEXT_RESULT \(contextual)")
}
