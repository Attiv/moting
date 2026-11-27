import Foundation
import MotingCore

public struct TranslationSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var showOriginal = true
    public var baseURL = "http://127.0.0.1:11434"
    public var model = "hf.co/tencent/Hy-MT3-1.8B-GGUF:Q8_0"
    public var glossary = ""

    public init() {}

    public var serviceURL: URL? {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return url
    }

    public var endpoint: URL? {
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return serviceURL?.appendingPathComponent("api/chat")
    }
}

public enum TranslationError: LocalizedError {
    case invalidSettings
    case service(Int)
    case missingModel
    case invalidResponse
    case emptyResponse
    case modelDownload(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSettings: L("请填写本机 Ollama 地址和翻译模型名称。")
        case .service(let status): L("翻译服务返回错误（\(status)），请检查 Ollama 后重试。")
        case .missingModel: L("尚未安装翻译模型，请先在 Ollama 下载设置中的模型。")
        case .invalidResponse: L("翻译服务返回了无效数据，请检查服务地址。")
        case .emptyResponse: L("翻译模型没有返回文字，请重试。")
        case .modelDownload(let message): Self.downloadMessage(message)
        }
    }

    private static func downloadMessage(_ message: String) -> String {
        if message.contains("redirect target not allowed") {
            return L("Ollama 拒绝了模型下载地址，请检查网络代理或 DNS 设置后重试。")
        }
        let reason = message.replacingOccurrences(of: #"https?://[^\s"<>]+"#, with: "[URL]", options: .regularExpression)
        return L("模型下载失败：\(String(reason.prefix(300)))")
    }
}
