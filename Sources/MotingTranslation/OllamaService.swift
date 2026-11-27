import Combine
import Foundation
import MotingCore

/// 只管理自己启动的子进程，不接管终端、桌面版或 Homebrew 的服务。
@MainActor
public final class OllamaService: ObservableObject {
    public enum Status: Equatable {
        case unknown, stopped, starting, runningManaged, runningExternal, stopping
        case failed(String)
    }

    public struct ModelDownload: Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            case downloading, installed, cancelled
            case failed(String)
        }

        public let model: String
        public let baseURL: String
        public var completed: Int64 = 0
        public var total: Int64 = 0
        public var status: Status = .downloading
    }

    @Published public private(set) var status: Status = .unknown
    @Published public private(set) var isBusy = false
    @Published public private(set) var managedURL: URL?
    @Published public private(set) var modelDownload: ModelDownload?
    public var canStop: Bool { process?.isRunning == true }
    public var isDownloading: Bool { modelDownload?.status == .downloading }

    private let executable: URL?
    private let session: URLSession
    private let downloadSession: URLSession
    private var downloadTask: Task<Void, Error>?
    private var process: Process?
    private var revision = 0

    public convenience init() {
        self.init(executable: Self.findExecutable(), configuration: .ephemeral)
    }

    init(executable: URL?, configuration: URLSessionConfiguration) {
        self.executable = executable
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let downloadConfiguration = configuration.copy() as! URLSessionConfiguration
        downloadConfiguration.timeoutIntervalForRequest = 60
        downloadConfiguration.timeoutIntervalForResource = 6 * 3600
        downloadSession = URLSession(configuration: downloadConfiguration, delegate: LocalRedirects(), delegateQueue: nil)
        configuration.timeoutIntervalForRequest = 1
        configuration.timeoutIntervalForResource = 2
        session = URLSession(configuration: configuration, delegate: LocalRedirects(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
        downloadSession.invalidateAndCancel()
    }

    public func refresh(settings: TranslationSettings) async {
        guard !isBusy else { return }
        if !canStop { process = nil; managedURL = nil }
        revision += 1
        let current = revision
        let reachable = await isReachable(managedURL ?? settings.serviceURL)
        guard current == revision, !Task.isCancelled else { return }
        if reachable {
            status = canStop ? .runningManaged : .runningExternal
        } else if canStop {
            status = .failed(L("服务进程仍在运行，但无法连接。请刷新状态或停止后重试。"))
        } else {
            process = nil
            managedURL = nil
            status = settings.serviceURL == nil ? .failed(TranslationError.invalidSettings.localizedDescription) : .stopped
        }
    }

    public func start(settings: TranslationSettings) async {
        guard !isBusy, !canStop else { return }
        process = nil
        managedURL = nil
        isBusy = true
        revision += 1
        let current = revision
        status = .starting
        defer { isBusy = false }
        let url = settings.serviceURL
        let reachable = await isReachable(url)
        guard current == revision else { return }
        if reachable {
            status = .runningExternal
            return
        }
        guard let url, let host = OllamaCommands.serverHost(for: url) else {
            status = .failed(L("仅支持在无路径前缀的本机 HTTP 地址启动 Ollama。"))
            return
        }
        guard let executable else {
            status = .failed(L("未找到 Ollama。请先安装 Ollama，重新打开 Moting 后重试。"))
            return
        }
        guard !Task.isCancelled else { status = .stopped; return }

        let child = Process()
        child.executableURL = executable
        child.arguments = ["serve"]
        child.environment = ProcessInfo.processInfo.environment.merging(["OLLAMA_HOST": host]) { _, new in new }
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do {
            try child.run()
            process = child
            managedURL = url
            let deadline = ContinuousClock.now + .seconds(15)
            while .now < deadline {
                guard current == revision else { return }
                guard child.isRunning else {
                    process = nil
                    managedURL = nil
                    status = .failed(L("Ollama 已退出。请在终端运行启动命令，检查安装或端口冲突。"))
                    return
                }
                let reachable = await isReachable(url)
                guard current == revision else { return }
                if reachable, child.isRunning {
                    status = .runningManaged
                    return
                }
                try await Task.sleep(for: .milliseconds(300))
            }
            status = .failed(L("服务启动超时。可刷新状态，或停止后在终端检查启动错误。"))
        } catch {
            shutdown()
            status = .failed(L("启动 Ollama 失败：\(error.localizedDescription)"))
        }
    }

    public func stop() async {
        guard !isBusy, let process, process.isRunning else { return }
        cancelModelDownload()
        isBusy = true
        revision += 1
        status = .stopping
        defer { isBusy = false }
        process.terminate()
        for _ in 0..<50 {
            if !process.isRunning {
                self.process = nil
                managedURL = nil
                status = .stopped
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        status = .failed(L("Ollama 尚未停止。请稍后重试；不会强制结束进程。"))
    }

    /// App 退出时只收尾自己的服务，不动外部服务。
    public func shutdown() {
        revision += 1
        cancelModelDownload()
        if let process, process.isRunning { process.terminate() }
    }

    public func downloadModel(_ name: String, baseURL: String) async {
        guard downloadTask == nil else { return }
        let model = name.trimmingCharacters(in: .whitespacesAndNewlines)
        modelDownload = ModelDownload(model: model, baseURL: baseURL)
        let task = Task { try await self.pullModel(model, baseURL: baseURL) }
        downloadTask = task
        defer { downloadTask = nil }
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            try Task.checkCancellation()
            modelDownload?.status = .installed
        } catch {
            if task.isCancelled || Task.isCancelled {
                modelDownload?.status = .cancelled
            } else {
                modelDownload?.status = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelModelDownload() { downloadTask?.cancel() }

    private func pullModel(_ model: String, baseURL: String) async throws {
        guard !model.isEmpty, !model.contains(where: \.isWhitespace) else {
            throw TranslationError.modelDownload(L("请输入有效的模型名称。"))
        }
        guard let url = OllamaCommands.serverURL(for: baseURL) else {
            throw TranslationError.modelDownload(L("仅支持本机 Ollama 地址，可使用 /v1 路径。"))
        }
        if !(await isReachable(url)) {
            var settings = TranslationSettings()
            settings.baseURL = url.absoluteString
            await start(settings: settings)
            try Task.checkCancellation()
            if case .failed(let message) = status { throw TranslationError.modelDownload(message) }
            guard await isReachable(url) else {
                throw TranslationError.modelDownload(L("无法连接此地址的 Ollama，请检查服务地址。"))
            }
        }
        try Task.checkCancellation()
        var request = URLRequest(url: url.appendingPathComponent("api/pull"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        let (bytes, response) = try await downloadSession.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw TranslationError.modelDownload(L("Ollama 返回 HTTP \(code)，请检查服务地址后重试。"))
        }
        struct Event: Decodable {
            let status: String?
            let error: String?
            let digest: String?
            let total: Int64?
            let completed: Int64?
        }
        var layers: [String: (completed: Int64, total: Int64)] = [:]
        for try await line in bytes.lines where !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try Task.checkCancellation()
            let event = try JSONDecoder().decode(Event.self, from: Data(line.utf8))
            if let error = event.error { throw TranslationError.modelDownload(error) }
            if let digest = event.digest, let total = event.total, total > 0 {
                let completed = min(max(event.completed ?? layers[digest]?.completed ?? 0, 0), total)
                layers[digest] = (completed, total)
                modelDownload?.completed = layers.values.reduce(0) { $0 + $1.completed }
                modelDownload?.total = layers.values.reduce(0) { $0 + $1.total }
            }
            if event.status == "success" { return }
        }
        throw TranslationError.modelDownload(L("下载未完成，请重试。"))
    }

    private func isReachable(_ url: URL?) async -> Bool {
        guard let url else { return false }
        do {
            let (data, response) = try await session.data(from: url.appendingPathComponent("api/version"))
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { return false }
            struct Version: Decodable { var version: String }
            return !(try JSONDecoder().decode(Version.self, from: data)).version.isEmpty
        } catch { return false }
    }

    private static func findExecutable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let known = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama",
                     "/Applications/Ollama.app/Contents/Resources/ollama",
                     "\(home)/Applications/Ollama.app/Contents/Resources/ollama"]
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/ollama" }
        return (known + paths).first(where: FileManager.default.isExecutableFile(atPath:))
            .map { URL(fileURLWithPath: $0) }
    }
}
