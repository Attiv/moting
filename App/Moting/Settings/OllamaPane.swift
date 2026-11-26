import MotingCore
import MotingTranslation
import SwiftUI

struct OllamaPane: View {
    @ObservedObject var service: OllamaService
    @ObservedObject var translation: LiveTranslation
    @State private var confirmingStop = false

    private var commandSettings: TranslationSettings {
        var settings = translation.settings
        if let url = service.managedURL { settings.baseURL = url.absoluteString }
        return settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PaneHeader(title: "Ollama", subtitle: L("管理本机翻译服务，或复制命令到终端使用。"))
            PaneCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label(statusText, systemImage: statusSymbol).font(.headline)
                        Spacer()
                        if service.isBusy { ProgressView().controlSize(.small).accessibilityLabel(statusText) }
                    }
                    Text(service.managedURL?.absoluteString ?? translation.settings.baseURL)
                        .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(statusHint).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("启动 Ollama") { Task { await service.start(settings: translation.settings) } }
                            .buttonStyle(PaneButtonStyle(kind: .primary))
                            .disabled(service.isBusy || service.canStop || service.status == .runningExternal)
                        Button("停止服务") { confirmingStop = true }
                            .buttonStyle(PaneButtonStyle(kind: .danger))
                            .disabled(service.isBusy || !service.canStop)
                        Button("刷新状态") { Task { await service.refresh(settings: translation.settings) } }
                            .buttonStyle(PaneButtonStyle()).disabled(service.isBusy)
                    }
                    if case .failed(let message) = service.status {
                        Text(message).font(.system(size: 12)).foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("不会自动启动或安装 Ollama。关闭设置不会停止服务；退出 Moting 时仅停止由 Moting 启动的服务。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Link("下载 Ollama", destination: URL(string: "https://ollama.com/download/mac")!)
                        .font(.system(size: 12))
                }.padding(18)
            }
            Text("Ollama 命令指南").font(.headline)
            Text("下列命令只会被复制，不会在 App 内执行。命令使用当前服务地址及“实时翻译”中的模型名称；服务运行不代表模型已加载。")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            PaneCard {
                VStack(alignment: .leading, spacing: 0) {
                    commandRow(L("启动服务"), verb: "serve",
                               hint: L("在终端前台运行。回到同一终端按 Control+C，停止整个服务。"))
                    commandRow(L("下载翻译模型"), verb: "pull", model: true,
                               hint: L("首次使用前下载模型文件。需要联网，不会自动开始翻译。"))
                    commandRow(L("查看已下载模型"), verb: "list",
                               hint: L("查看磁盘上的模型，不代表模型正在占用内存。"))
                    commandRow(L("查看已加载模型"), verb: "ps",
                               hint: L("查看当前加载到内存中的模型和占用情况。"))
                    commandRow(L("手动运行翻译模型"), verb: "run", model: true,
                               hint: L("进入终端交互。输入 /bye 结束聊天，不等于停止 Ollama 服务。"))
                    commandRow(L("卸载模型内存"), verb: "stop", model: true,
                               hint: L("释放模型内存，不删除模型文件，也不关闭服务。下一次请求会重新加载。"), last: true)
                }.padding(18)
            }
            Text("外部服务怎么停止？").font(.headline)
            Text("终端启动：回到运行 ollama serve 的窗口按 Control+C。桌面版：从 Ollama 菜单栏选择退出。Homebrew 后台服务：仅在用 brew services 启动时，运行下面的命令。")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            commandLine("brew services stop ollama")
            Link("Ollama 官方命令说明", destination: URL(string: "https://docs.ollama.com/cli")!)
                .font(.system(size: 12))
        }
        .confirmationDialog("停止 Ollama 服务？", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("停止服务", role: .destructive) { Task { await service.stop() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这会中断使用该服务的翻译和其他请求。录音及语音识别继续，模型文件不会删除。")
        }
        .task(id: translation.settings.baseURL) {
            await service.refresh(settings: translation.settings)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                if case .failed = service.status { continue }
                await service.refresh(settings: translation.settings)
            }
        }
    }

    private var statusText: String {
        switch service.status {
        case .unknown: L("尚未检查")
        case .stopped: L("Ollama 未运行")
        case .starting: L("正在启动 Ollama…")
        case .runningManaged: L("运行中 · Moting 管理")
        case .runningExternal: L("运行中 · 外部服务")
        case .stopping: L("正在停止 Ollama…")
        case .failed: L("服务需要检查")
        }
    }

    private var statusSymbol: String {
        switch service.status {
        case .runningManaged, .runningExternal: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        default: "power"
        }
    }

    private var statusHint: String {
        if service.status == .runningExternal {
            return L("检测到已运行的外部服务。Moting 不会接管或停止它；退出方法见下方命令指南。")
        }
        return L("服务地址和翻译模型可在“实时翻译”中调整。启动服务后，可在该页点击“试译”加载模型。")
    }

    private func commandRow(_ title: String, verb: String, model: Bool = false, hint: String, last: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            if let command = OllamaCommands.command(verb, settings: commandSettings, model: model) {
                commandLine(command)
            } else {
                Text("此地址不支持生成命令。请在“实时翻译”中使用无路径前缀的本机 HTTP 地址。")
                    .font(.system(size: 12)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(hint).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !last { Divider().padding(.vertical, 12) }
        }
    }

    private func commandLine(_ command: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(command).font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(help: L("复制命令")) { command }
        }
    }
}
