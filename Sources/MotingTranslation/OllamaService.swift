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

    @Published public private(set) var status: Status = .unknown
    @Published public private(set) var isBusy = false
    @Published public private(set) var managedURL: URL?
    public var canStop: Bool { process?.isRunning == true }

    private let executable: URL?
    private let session: URLSession
    private var process: Process?
    private var revision = 0

    public convenience init() {
        self.init(executable: Self.findExecutable(), configuration: .ephemeral)
    }

    init(executable: URL?, configuration: URLSessionConfiguration) {
        self.executable = executable
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 1
        configuration.timeoutIntervalForResource = 2
        session = URLSession(configuration: configuration, delegate: LocalRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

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
        if let process, process.isRunning { process.terminate() }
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
