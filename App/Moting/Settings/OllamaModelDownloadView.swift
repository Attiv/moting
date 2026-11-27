import MotingCore
import MotingTranslation
import SwiftUI

struct OllamaModelDownloadView: View {
    @ObservedObject var service: OllamaService
    let baseURL: String
    @Binding var selectedModel: String
    let refreshModels: () -> Void
    @State private var modelName = "qwen3:4b-instruct"

    private var sameServer: Bool {
        guard let downloadedURL = service.modelDownload.flatMap({ OllamaCommands.serverURL(for: $0.baseURL) }) else { return false }
        return downloadedURL == OllamaCommands.serverURL(for: baseURL)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下载本机模型").font(.headline)
            PaneCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("推荐 Qwen3 4B Instruct（约 2.5 GB），用于生成中文纪要。也可以输入其他 Ollama 模型名称。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TextField("下载模型名称", text: $modelName)
                            .textFieldStyle(.plain).paneInput()
                            .accessibilityLabel("下载模型名称")
                            .disabled(service.isDownloading)
                        Button("下载模型") {
                            Task { await service.downloadModel(modelName, baseURL: baseURL) }
                        }
                        .buttonStyle(PaneButtonStyle(kind: .primary))
                        .disabled(service.isBusy || service.isDownloading || modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || OllamaCommands.serverURL(for: baseURL) == nil)
                    }
                    if let download = service.modelDownload { downloadState(download) }
                    if OllamaCommands.serverURL(for: baseURL) == nil {
                        Text("仅支持本机 Ollama 地址，可使用 /v1 路径。")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                    Text("点击下载会按需启动 Ollama，仅保存模型文件；不会加载模型或自动切换当前纪要模型。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
        }
        .padding(.top, 22)
        .onChange(of: service.modelDownload?.status) { _, state in
            if state == .installed, sameServer { refreshModels() }
        }
    }

    @ViewBuilder
    private func downloadState(_ download: OllamaService.ModelDownload) -> some View {
        switch download.status {
        case .downloading:
            VStack(alignment: .leading, spacing: 6) {
                Text(L("正在下载并校验：\(download.model)"))
                    .font(.caption).lineLimit(2).help(download.model)
                ProgressView(value: download.total > 0 ? Double(download.completed) / Double(download.total) : nil)
                    .accessibilityLabel("模型下载进度")
                HStack {
                    if download.total > 0 {
                        Text(L("\(bytesText(download.completed)) / \(bytesText(download.total))"))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text("正在准备下载…").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("取消下载", action: service.cancelModelDownload).buttonStyle(PaneButtonStyle())
                }
            }
        case .installed:
            HStack(spacing: 8) {
                Label(L("已下载：\(download.model)"), systemImage: "checkmark.circle.fill")
                    .font(.caption).lineLimit(2).help(download.model)
                Spacer(minLength: 0)
                Button(selectedModel == download.model ? L("当前纪要模型") : L("用于纪要")) {
                    selectedModel = download.model
                }
                .buttonStyle(PaneButtonStyle())
                .disabled(!sameServer || selectedModel == download.model)
            }
            if !sameServer {
                Text("服务地址已变化，请切回下载时的地址后使用该模型。")
                    .font(.caption).foregroundStyle(Theme.warning)
            }
        case .cancelled:
            Text("下载已取消，可点击「下载模型」重试。")
                .font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
