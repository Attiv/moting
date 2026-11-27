import Foundation
import Testing
import MotingCore
@testable import MotingSummary

/// 拦截请求、按设定回复的 URLProtocol
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    /// URLProtocol 里拿到的请求体在 httpBodyStream 里
    static func bodyData(_ request: URLRequest) -> Data? {
        guard let stream = request.httpBodyStream else { return request.httpBody }
        stream.open(); var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
        stream.close()
        return data
    }

    override func startLoading() {
        Self.lastRequest = request
        let body = Self.bodyData(request)
        Self.lastBody = body
        var req = request
        req.httpBody = body
        let (code, reply) = Self.handler?(req) ?? (500, "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func client() -> OpenAICompatibleClient {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [StubProtocol.self]
    return OpenAICompatibleClient(service: .deepSeek, apiKey: "sk-secret-123", sessionConfiguration: cfg)
}

@Suite(.serialized) struct ClientTests {
    @Test func sendsChatCompletionInJSONMode() async throws {
        StubProtocol.handler = { _ in (200, #"{"choices":[{"message":{"content":"{\"overview\":\"好\"}"}}]}"#) }
        let reply = try await client().complete(system: "系统 json", user: "用户")
        #expect(reply == #"{"overview":"好"}"#)
        let req = try #require(StubProtocol.lastRequest)
        #expect(req.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-secret-123")
        let body = try JSONSerialization.jsonObject(with: try #require(StubProtocol.lastBody)) as! [String: Any]
        #expect(body["model"] as? String == "deepseek-flash")
        #expect(body["max_tokens"] as? Int == 8_192)
        #expect(body["options"] == nil && body["format"] == nil, "云端继续使用 OpenAI 兼容参数")
        #expect((body["response_format"] as? [String: String])?["type"] == "json_object")
        #expect((body["messages"] as? [[String: String]])?.map { $0["role"]! } == ["system", "user"])
    }

    @Test func httpErrorsBecomePlainMessagesWithoutTheKey() async throws {
        for (code, expected) in [(401, "API Key 无效"), (402, "余额不足"), (429, "太频繁")] {
            StubProtocol.handler = { _ in (code, #"{"error":{"message":"bad sk-secret-123"}}"#) }
            do {
                _ = try await client().complete(system: "s", user: "u")
                Issue.record("应当失败")
            } catch {
                #expect(error.localizedDescription.contains(expected))
                #expect(!error.localizedDescription.contains("sk-secret-123"), "错误信息里不能出现 Key")
            }
        }
    }

    @Test func connectionCheckListsModels() async throws {
        StubProtocol.handler = { req in
            req.url?.path == "/models" ? (200, #"{"data":[{"id":"deepseek-flash"},{"id":"deepseek-v4-pro"}]}"#) : (404, "")
        }
        #expect(try await client().availableModels() == ["deepseek-flash", "deepseek-v4-pro"])
    }
}

@Test func onlyHTTPSIsAllowedExceptLocalhost() {
    #expect(SummaryService.deepSeek.validationError == nil)
    #expect(SummaryService(name: "x", baseURL: "http://example.com/v1", model: "m").validationError != nil)
    #expect(SummaryService(name: "x", baseURL: "http://localhost:11434/v1", model: "m").validationError == nil, "本地 Ollama 可以用 http")
    #expect(SummaryService(name: "x", baseURL: "不是网址", model: "m").validationError != nil)
}

@Test func apiKeyRoundTripsThroughKeychain() throws {
    let store = APIKeyStore(service: "com.lidedongsn.moting.test.\(UUID().uuidString)")
    defer { try? store.delete(account: "DeepSeek") }
    #expect(try store.read(account: "DeepSeek") == nil)
    try store.save("sk-abc", account: "DeepSeek")
    #expect(try store.read(account: "DeepSeek") == "sk-abc")
    try store.save("sk-new", account: "DeepSeek")
    #expect(try store.read(account: "DeepSeek") == "sk-new", "再次保存是覆盖")
    try store.delete(account: "DeepSeek")
    #expect(try store.read(account: "DeepSeek") == nil)
}

@Test func presetsAreHTTPSExceptLocalOllama() {
    #expect(SummaryService.presets.map(\.id) == ["deepseek", "qwen", "kimi", "zhipu", "doubao", "openai", "ollama", "custom"])
    for p in SummaryService.presets where p.id != "custom" {
        #expect(p.validationError == nil, "\(p.name) 的地址应可用")
        #expect(!p.model.isEmpty)
        #expect(p.requiresKey == (p.id != "ollama"))
    }
    #expect(SummaryService.preset("ollama")?.isLocal == true)
    #expect(SummaryService.preset("deepseek")?.isLocal == false)
    #expect(SummaryService.preset("ollama")!.contextChars < 20_000, "本机模型上下文小，要分段")
}

extension ClientTests {
    @Test func translationOnlyModelIsRejectedBeforeSendingTranscript() async throws {
        StubProtocol.lastRequest = nil
        StubProtocol.handler = { _ in (200, #"{"choices":[{"message":{"content":"{\"translations\":[]}"}}]}"#) }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        var service = SummaryService.preset("ollama")!
        service.model = "hf.co/tencent/HY-MT1.5-1.8B-GGUF:Q8_0"
        let chat = OpenAICompatibleClient(service: service, apiKey: "", sessionConfiguration: cfg)
        let meeting = Meeting(id: UUID(), title: "合成测试会议", startedAt: Date(), endedAt: nil, status: .done)
        let segment = TranscriptSegment(versionID: UUID(), channel: .mic, start: 0, end: 2, text: "周五前完成接口文档。")

        do {
            _ = try await Summarizer(chat: chat, contextChars: 6_000)
                .summarize(meeting: meeting, segments: [segment], marks: [], names: [:])
            Issue.record("翻译专用模型不应生成纪要")
        } catch {
            #expect(error.localizedDescription.contains("翻译专用"))
        }
        #expect(StubProtocol.lastRequest == nil, "应在发送转写内容前说明模型不兼容")
    }

    @Test func localServiceWithoutKeySendsNoAuthorization() async throws {
        StubProtocol.handler = { req in
            let body = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            let options = body?["options"] as? [String: Any]
            guard let context = options?["num_ctx"] as? Int, context > 4_219 else {
                return (400, #"{"error":{"message":"request (4219 tokens) exceeds the available context size (4096 tokens), try increasing it"}}"#)
            }
            return (200, #"{"message":{"content":"{\"overview\":\"已完成\"}"},"done":true}"#)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let reply = try await OpenAICompatibleClient(service: SummaryService.preset("ollama")!, apiKey: "", sessionConfiguration: cfg)
            .complete(system: "s json", user: "u")
        #expect(try SummaryParser.parse(reply).overview == "已完成")
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(StubProtocol.lastRequest?.url?.absoluteString == "http://localhost:11434/api/chat")
        let data = try #require(StubProtocol.lastBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let options = try #require(body["options"] as? [String: Any])
        #expect(options["num_ctx"] as? Int == 16_384)
        #expect(options["num_predict"] as? Int == 4_096)
        #expect(body["format"] as? String == "json")
        #expect(body["truncate"] as? Bool == false, "不能静默丢弃超出窗口的会议内容")
        #expect(body["max_tokens"] == nil)
    }

    @Test func ollamaErrorsKeepTheirReasonWithoutRetryingTheSameRequest() async throws {
        nonisolated(unsafe) var calls = 0
        StubProtocol.handler = { _ in
            calls += 1
            return (400, #"{"error":"request exceeds the available context size"}"#)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let chat = OpenAICompatibleClient(service: SummaryService.preset("ollama")!, apiKey: "", sessionConfiguration: cfg)
        await #expect(throws: SummaryError.http(status: 400, message: "request exceeds the available context size")) {
            _ = try await chat.complete(system: "s json", user: "u")
        }
        #expect(calls == 1)
    }

    @Test func retriesWithoutJSONModeWhenServiceRejectsIt() async throws {
        nonisolated(unsafe) var calls: [Bool] = []
        StubProtocol.handler = { req in
            let body = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            let json = body?["response_format"] != nil
            calls.append(json)
            return json ? (400, #"{"error":{"message":"response_format is not supported"}}"#)
                        : (200, #"{"choices":[{"message":{"content":"ok"}}]}"#)
        }
        #expect(try await client().complete(system: "s json", user: "u") == "ok")
        #expect(calls == [true, false])
    }
}

@Test func deleteAllRemovesEveryServiceKey() throws {
    // "删除 Moting 全部数据"要连钥匙串里各家的 Key 一起删
    let store = APIKeyStore(service: "com.lidedongsn.moting.test.\(UUID().uuidString)")
    try store.save("a", account: "DeepSeek")
    try store.save("b", account: "Kimi")
    try store.deleteAll()
    #expect(try store.read(account: "DeepSeek") == nil)
    #expect(try store.read(account: "Kimi") == nil)
}

@Test func checkingForAKeyDoesNotNeedItsValue() throws {
    let store = APIKeyStore(service: "com.lidedongsn.moting.test.\(UUID().uuidString)")
    defer { try? store.delete(account: "DeepSeek") }
    #expect(!store.contains(account: "DeepSeek"))
    try store.save("sk-secret-123", account: "DeepSeek")
    #expect(store.contains(account: "DeepSeek"))
    #expect(!store.contains(account: "别的服务"))
    try store.delete(account: "DeepSeek")
    #expect(!store.contains(account: "DeepSeek"))
}
