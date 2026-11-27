import Foundation
import Testing
@testable import MotingTranslation

private final class ServiceProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var calls = 0
    nonisolated(unsafe) static var readyAfter = 0
    nonisolated(unsafe) static var paths: [String] = []
    nonisolated(unsafe) static var pullReply = ""
    nonisolated(unsafe) static var pullStatus = 200
    nonisolated(unsafe) static var stallPull = false
    nonisolated(unsafe) static var lastPull: URLRequest?
    nonisolated(unsafe) static var pullBody: [String: Any] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.calls += 1
        Self.paths.append(request.url!.path)
        if request.url?.path == "/api/pull" {
            Self.lastPull = request
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    body.append(buffer, count: n)
                }
            }
            Self.pullBody = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.pullStatus,
                                                                 httpVersion: nil, headerFields: ["Content-Type": "application/x-ndjson"])!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.pullReply.utf8))
            if !Self.stallPull { client?.urlProtocolDidFinishLoading(self) }
            return
        }
        if Self.calls > Self.readyAfter {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
                                                                 httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"version":"test"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        }
    }
    override func stopLoading() {}
}

@Suite(.serialized) @MainActor struct OllamaServiceTests {
    private func service(executable: URL? = nil, readyAfter: Int = 0) -> OllamaService {
        ServiceProtocol.calls = 0
        ServiceProtocol.paths = []
        ServiceProtocol.readyAfter = readyAfter
        ServiceProtocol.pullReply = "{\"status\":\"success\"}\n"
        ServiceProtocol.pullStatus = 200
        ServiceProtocol.stallPull = false
        ServiceProtocol.lastPull = nil
        ServiceProtocol.pullBody = [:]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ServiceProtocol.self]
        return OllamaService(executable: executable, configuration: config)
    }

    @Test func serverHostFollowsLocalTranslationAddress() {
        var settings = TranslationSettings()
        #expect(OllamaCommands.serverHost(for: settings.serviceURL!) == "127.0.0.1:11434")
        settings.baseURL = "http://localhost:11500"
        #expect(OllamaCommands.serverHost(for: settings.serviceURL!) == "localhost:11500")
        settings.baseURL = "http://[::1]:11600"
        #expect(OllamaCommands.serverHost(for: settings.serviceURL!) == "[::1]:11600")
        settings.baseURL = "https://localhost:11434"
        #expect(OllamaCommands.serverHost(for: settings.serviceURL!) == nil)
        settings.baseURL = "http://localhost:11434/proxy"
        #expect(OllamaCommands.serverHost(for: settings.serviceURL!) == nil)
        for invalid in ["https://example.com", "http://localhost:0", "http://user:pass@localhost", "http://localhost?x=1"] {
            settings.baseURL = invalid
            #expect(settings.serviceURL == nil)
        }
    }

    @Test func modelDownloadsNormalizeLocalChatAddresses() {
        #expect(OllamaCommands.serverURL(for: "http://localhost:11434/v1/")?.absoluteString == "http://localhost:11434")
        #expect(OllamaCommands.serverURL(for: "http://127.0.0.1:11500")?.absoluteString == "http://127.0.0.1:11500")
        #expect(OllamaCommands.serverURL(for: "http://[::1]:11600/v1")?.absoluteString == "http://[::1]:11600")
        for invalid in ["", "https://example.com/v1", "http://localhost:0/v1", "http://user:pass@localhost/v1",
                        "http://localhost/v1?x=1", "http://localhost/v1#x", "http://localhost/proxy/v1"] {
            #expect(OllamaCommands.serverURL(for: invalid) == nil)
        }
    }

    @Test func modelDownloadStreamsProgressWithoutLoadingTheModel() async throws {
        let service = service()
        ServiceProtocol.pullReply = """
        {"status":"pulling manifest"}
        {"digest":"a","total":100,"completed":50}
        {"digest":"b","total":20,"completed":20}
        {"digest":"a","total":100,"completed":100}
        {"status":"success"}

        """
        await service.downloadModel("qwen3:4b-instruct", baseURL: "http://localhost:11500/v1")
        let download = try #require(service.modelDownload)
        #expect(download.status == .installed)
        #expect(download.completed == 120 && download.total == 120)
        #expect(!service.isDownloading)
        #expect(ServiceProtocol.lastPull?.url?.absoluteString == "http://localhost:11500/api/pull")
        #expect(ServiceProtocol.lastPull?.httpMethod == "POST")
        #expect(ServiceProtocol.pullBody["model"] as? String == "qwen3:4b-instruct")
        #expect(ServiceProtocol.pullBody["stream"] as? Bool == true)
        #expect(ServiceProtocol.paths == ["/api/version", "/api/pull"], "下载不能加载模型或生成纪要")
        #expect(!service.canStop, "不接管已经运行的外部服务")
    }

    @Test func incompleteMalformedAndFailedDownloadsCanBeRetried() async throws {
        for reply in ["{\"digest\":\"a\",\"total\":100,\"completed\":50}\n", "invalid\n", "{\"error\":\"model not found\"}\n"] {
            let service = service()
            ServiceProtocol.pullReply = reply
            await service.downloadModel("qwen3:4b-instruct", baseURL: "http://localhost:11434/v1")
            guard case .failed = service.modelDownload?.status else { Issue.record("不完整的下载不能显示为成功"); continue }
            #expect(!service.isDownloading)
            ServiceProtocol.pullReply = "{\"status\":\"success\"}\n"
            await service.downloadModel("qwen3:4b-instruct", baseURL: "http://localhost:11434/v1")
            #expect(service.modelDownload?.status == .installed)
        }
        let service = service()
        ServiceProtocol.pullStatus = 404
        await service.downloadModel("missing-model", baseURL: "http://localhost:11434/v1")
        guard case .failed(let message) = service.modelDownload?.status else { Issue.record("HTTP 错误应显示下载失败"); return }
        #expect(message.contains("404"))
    }

    @Test func invalidDownloadsDoNotContactAnyServer() async {
        for (model, address) in [(" ", "http://localhost:11434/v1"), ("bad\nmodel", "http://localhost:11434/v1"),
                                 ("qwen3", "https://example.com/v1")] {
            let service = service()
            await service.downloadModel(model, baseURL: address)
            guard case .failed = service.modelDownload?.status else { Issue.record("无效参数应显示错误"); continue }
            #expect(ServiceProtocol.paths.isEmpty)
        }
    }

    @Test func downloadErrorsHideSignedLinksAndExplainRedirectFailures() {
        let raw = #"Get "https://storage.example/model?X-Amz-Signature=secret": request failed"#
        let message = TranslationError.modelDownload(raw).localizedDescription
        #expect(message.contains("request failed"))
        #expect(!message.contains("secret") && !message.contains("https://"))
        let redirect = TranslationError.modelDownload(raw + ": redirect target not allowed").localizedDescription
        #expect(redirect.contains("DNS") && redirect.contains("代理"))
        #expect(!redirect.contains("secret"))
    }

    @Test func cancellationAndShutdownReleaseTheDownloadAndRejectDuplicates() async throws {
        for shutdown in [false, true] {
            let service = service()
            ServiceProtocol.stallPull = true
            ServiceProtocol.pullReply = "{\"status\":\"pulling manifest\"}\n"
            let task = Task { await service.downloadModel("qwen3:4b-instruct", baseURL: "http://localhost:11434/v1") }
            for _ in 0..<100 {
                if ServiceProtocol.lastPull != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(ServiceProtocol.lastPull != nil)
            await service.downloadModel("another-model", baseURL: "http://localhost:11434/v1")
            #expect(service.modelDownload?.model == "qwen3:4b-instruct")
            #expect(ServiceProtocol.paths.filter { $0 == "/api/pull" }.count == 1)
            if shutdown { service.shutdown() } else { service.cancelModelDownload() }
            await task.value
            #expect(service.modelDownload?.status == .cancelled)
            #expect(!service.isDownloading)
        }
    }

    @Test func modelDownloadStartsManagedServiceAtTheRequestedAddress() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("fake-ollama")
        try "#!/bin/sh\nexec /bin/sleep 60\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let service = service(executable: executable, readyAfter: 2)
        defer { service.shutdown() }
        await service.downloadModel("qwen3:4b-instruct", baseURL: "http://localhost:11500/v1")
        #expect(service.modelDownload?.status == .installed)
        #expect(service.canStop)
        #expect(service.managedURL?.absoluteString == "http://localhost:11500")
        #expect(ServiceProtocol.lastPull?.url?.absoluteString == "http://localhost:11500/api/pull")
        await service.stop()
        #expect(!service.canStop)
    }

    @Test func shellArgumentsCannotBreakOutOfTheirCommand() {
        #expect(OllamaCommands.shellArgument("model:latest") == "'model:latest'")
        #expect(OllamaCommands.shellArgument("x'; echo unsafe") == "'x'\\''; echo unsafe'")
        var settings = TranslationSettings()
        settings.baseURL = "http://localhost:11500"
        settings.model = "model'; touch /tmp/unsafe"
        #expect(OllamaCommands.command("pull", settings: settings, model: true)
            == "OLLAMA_HOST='localhost:11500' ollama pull 'model'\\''; touch /tmp/unsafe'")
    }

    @Test func unsupportedCommandAddressesNeverFallBackToAnotherServer() {
        var settings = TranslationSettings()
        for address in ["", "https://example.com", "http://localhost:0", "https://localhost:11500", "http://localhost:11500/proxy"] {
            settings.baseURL = address
            for verb in ["serve", "list", "ps", "pull", "run", "stop"] {
                #expect(OllamaCommands.command(verb, settings: settings, model: true) == nil)
            }
        }
    }

    @Test func externalServiceIsDetectedWithoutSpawningOrStoppingAnything() async {
        let service = service()
        var settings = TranslationSettings()
        settings.model = ""
        await service.refresh(settings: settings)
        #expect(service.status == .runningExternal)
        #expect(ServiceProtocol.paths == ["/api/version"])
        await service.start(settings: settings)
        #expect(service.status == .runningExternal)
        await service.stop()
        service.shutdown()
        #expect(service.status == .runningExternal)
        #expect(!service.canStop)
    }

    @Test func missingExecutableAndInvalidAddressFailWithoutLaunching() async {
        let service = service(readyAfter: .max)
        await service.start(settings: .init())
        guard case .failed = service.status else { Issue.record("Expected missing Ollama error"); return }
        #expect(!service.canStop)
        var settings = TranslationSettings()
        settings.baseURL = "https://example.com"
        let before = ServiceProtocol.calls
        await service.start(settings: settings)
        #expect(ServiceProtocol.calls == before)
        #expect(!service.isBusy)
    }

    @Test func childExitIsReportedAndControlsRecover() async {
        let service = service(executable: URL(fileURLWithPath: "/usr/bin/false"), readyAfter: .max)
        await service.start(settings: .init())
        guard case .failed = service.status else { Issue.record("Expected process exit error"); return }
        #expect(!service.canStop)
        #expect(!service.isBusy)
        #expect(service.managedURL == nil)
    }

    @Test func managedProcessSurvivesAddressChangesAndStopsOnlyItsOwnChild() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("fake-ollama")
        try "#!/bin/sh\nexec /bin/sleep 60\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let service = service(executable: executable, readyAfter: 1)
        defer { service.shutdown() }
        await service.start(settings: .init())
        #expect(service.status == .runningManaged)
        #expect(service.canStop)
        let calls = ServiceProtocol.calls
        await service.start(settings: .init())
        #expect(ServiceProtocol.calls == calls, "重复启动不应创建第二个服务")
        var changed = TranslationSettings()
        changed.baseURL = "http://localhost:11500"
        await service.refresh(settings: changed)
        #expect(service.managedURL?.absoluteString == TranslationSettings().baseURL)
        #expect(service.status == .runningManaged)
        await service.stop()
        #expect(service.status == .stopped)
        #expect(!service.canStop)
        #expect(service.managedURL == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MOTING_OLLAMA_IT"] == "1"))
    func realLocalServerStartsAndStopsWithoutLoadingModels() async throws {
        let service = OllamaService()
        defer { service.shutdown() }
        var settings = TranslationSettings()
        settings.baseURL = "http://127.0.0.1:11789"
        await service.refresh(settings: settings)
        #expect(service.status == .stopped, "测试端口必须空闲，不能停止已有服务")
        guard service.status == .stopped else { return }
        await service.start(settings: settings)
        #expect(service.status == .runningManaged)
        #expect(service.canStop)
        await service.stop()
        #expect(service.status == .stopped)
        #expect(!service.canStop)
        await service.refresh(settings: settings)
        #expect(service.status == .stopped, "服务端口应已释放")
    }
}
