import Foundation

public enum OllamaCommands {
    public nonisolated static func serverHost(for url: URL) -> String? {
        guard url.scheme == "http", url.path.isEmpty || url.path == "/",
              let host = url.host, ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        let authority = host == "::1" ? "[::1]" : host
        return "\(authority):\(url.port ?? 80)"
    }

    public nonisolated static func shellArgument(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    public nonisolated static func command(_ verb: String, settings: TranslationSettings, model: Bool = false) -> String? {
        guard let url = settings.serviceURL, let host = serverHost(for: url) else { return nil }
        return "OLLAMA_HOST=\(shellArgument(host)) ollama \(verb)\(model ? " " + shellArgument(settings.model) : "")"
    }
}
