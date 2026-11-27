import Foundation

public enum OllamaCommands {
    public nonisolated static func serverURL(for baseURL: String) -> URL? {
        var settings = TranslationSettings()
        settings.baseURL = baseURL
        guard let url = settings.serviceURL, ["", "/", "/v1", "/v1/"].contains(url.path),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = ""
        return components.url
    }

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
