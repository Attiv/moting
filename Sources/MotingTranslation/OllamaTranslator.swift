import Foundation

public protocol TextTranslating: Sendable {
    func translate(_ text: String, context: String,
                   onUpdate: @escaping @Sendable (String) async -> Void) async throws -> String
}

/// 只连接回环地址；会议信息不发送给远程纪要服务。
public final class OllamaTranslator: TextTranslating, @unchecked Sendable {
    private let settings: TranslationSettings
    private let session: URLSession

    public init(settings: TranslationSettings, configuration: URLSessionConfiguration = .ephemeral) {
        self.settings = settings
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: configuration, delegate: LocalRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func translate(_ text: String, context: String,
                          onUpdate: @escaping @Sendable (String) async -> Void) async throws -> String {
        guard let endpoint = settings.endpoint else { throw TranslationError.invalidSettings }
        // 使用模型发布方的模板；长篇自定义指令会让小模型把参考上文误当成待译内容。
        var prompt = settings.glossary.isEmpty ? "" : "参考下面的翻译：\n\(settings.glossary)\n\n"
        if context.isEmpty {
            prompt += "将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)"
        } else {
            prompt += "\(context)\n参考上面的信息，把下面的文本翻译成中文，注意不需要翻译上文，也不要额外解释：\n\(text)"
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": settings.model, "messages": [["role": "user", "content": prompt]],
            "stream": true, "keep_alive": "30m",
            "options": ["temperature": 0.1, "num_predict": 384, "num_ctx": 4096],
        ])
        let (bytes, response) = try await session.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw TranslationError.invalidResponse }
        if status == 404 { throw TranslationError.missingModel }
        guard (200..<300).contains(status) else { throw TranslationError.service(status) }
        struct Chunk: Decodable {
            struct Message: Decodable { var content: String }
            var message: Message?
            var done: Bool?
            var error: String?
        }
        var output = "", completed = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !line.isEmpty else { continue }
            guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(line.utf8)), chunk.error == nil else {
                throw TranslationError.invalidResponse
            }
            if let content = chunk.message?.content, !content.isEmpty {
                output += content
                await onUpdate(output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if chunk.done == true { completed = true; break }
        }
        guard completed else { throw TranslationError.invalidResponse }
        let result = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw TranslationError.emptyResponse }
        return result
    }
}

final class LocalRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Ollama 不需要重定向；拒绝跳转，避免本机代理把会议文字带到外网。
        completionHandler(nil)
    }
}
