import MotingASR
import MotingCore
import MotingTranslation
import SwiftUI

struct TranslationPane: View {
    @ObservedObject var translation: LiveTranslation
    @ObservedObject var live: LiveTranscriptModel
    @State private var preview = ""
    @State private var previewError: String?
    @State private var isTesting = false
    @State private var trial: Task<Void, Never>?

    private var installCommand: String? { OllamaCommands.command("pull", settings: translation.settings, model: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PaneHeader(title: L("实时翻译"), subtitle: L("对方说英文，你看中文字幕。语音识别和翻译都在这台 Mac 上完成。"))
            PaneCard {
                VStack(alignment: .leading, spacing: 16) {
                    Toggle("将对方的英文翻译成中文", isOn: $translation.settings.enabled)
                        .font(.system(size: 14, weight: .medium))
                    Divider()
                    Toggle("同时显示英文原文", isOn: $translation.settings.showOriginal)
                    Text("说话时持续翻译，停顿后校正。译文仍在生成时会显示状态，遇到错误始终保留原文。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(18)
            }
            Text("本机翻译服务").font(.headline)
            PaneCard {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            Text("服务地址")
                            TextField("http://127.0.0.1:11434", text: $translation.settings.baseURL)
                                .textFieldStyle(.plain).paneInput().accessibilityLabel(L("服务地址"))
                        }
                        GridRow {
                            Text("模型")
                            TextField("Ollama 模型名称", text: $translation.settings.model)
                                .textFieldStyle(.plain).paneInput().accessibilityLabel(L("模型"))
                        }
                    }
                    Text("推荐 Hy-MT3-1.8B Q8_0。翻译服务只接受本机地址，与 AI 纪要配置相互独立。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    HStack {
                        Text("先启动 Ollama，再在终端下载模型：").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("管理 Ollama 与命令") {
                            UserDefaults.standard.set("ollama", forKey: SettingsRoot.paneKey)
                        }.buttonStyle(PaneButtonStyle())
                    }
                    if let installCommand {
                        HStack(alignment: .top) {
                            Text(installCommand).font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            CopyButton(help: L("复制下载命令")) { installCommand }
                        }
                    } else {
                        Text("此地址不支持生成命令。请在“实时翻译”中使用无路径前缀的本机 HTTP 地址。")
                            .font(.system(size: 12)).foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if let error = previewError ?? translation.error {
                            Text(error).foregroundStyle(Theme.warning).font(.system(size: 12))
                        } else {
                            Text("首次加载模型比后续翻译慢；会议前可先用一段英文试译。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button(isTesting ? L("翻译中") : L("试译"), action: tryTranslation)
                        .buttonStyle(PaneButtonStyle(kind: .primary))
                        .disabled(isTesting || translation.isWorking || translation.settings.endpoint == nil || !translation.settings.enabled)
                    }
                    if !preview.isEmpty {
                        Text(preview).font(.system(size: 14)).textSelection(.enabled)
                    }
                }.padding(18)
            }
            Text("会议识别").font(.headline)
            PaneCard {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("实时识别模型", selection: $live.selectedModelID) {
                        ForEach(ModelCatalog.all) { Text($0.displayName).tag($0.id) }
                    }
                    Text("英文会议推荐英文 Zipformer；中英混说可用 Paraformer。英文专用模型不会识别中文，翻译准确度也取决于识别原文。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !live.isInstalled(live.selectedModel) {
                        if let progress = live.downloads[live.selectedModelID] {
                            HStack {
                                ProgressView(value: progress).frame(maxWidth: 200)
                                Text("正在下载识别模型… \(Int(progress * 100))%")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        Button("下载识别模型") { live.installSelected() }
                            .buttonStyle(PaneButtonStyle())
                            .disabled(live.downloads[live.selectedModelID] != nil)
                        if case .failed(let message) = live.modelState {
                            Text(message).font(.system(size: 12)).foregroundStyle(Theme.warning)
                        }
                    }
                }.padding(18)
            }
            Text("术语约定").font(.headline)
            TextField("例如：rollout = 灰度发布；Acme 保留英文", text: $translation.settings.glossary, axis: .vertical)
                .lineLimit(3...6).textFieldStyle(.plain).paneInput()
        }
        .onDisappear { trial?.cancel(); isTesting = false }
        .onChange(of: translation.settings) { _, _ in
            trial?.cancel(); isTesting = false; preview = ""; previewError = nil
        }
    }

    private func tryTranslation() {
        trial?.cancel()
        preview = ""; previewError = nil; isTesting = true
        let client = OllamaTranslator(settings: translation.settings)
        trial = Task {
            do {
                let result = try await client.translate("Let's review the timeline and confirm the next steps.", context: "") { text in
                    await MainActor.run { preview = text }
                }
                guard !Task.isCancelled else { return }
                preview = result
                if translation.error != nil { translation.retry() }
            } catch {
                guard !Task.isCancelled else { return }
                previewError = (error as? URLError) != nil ? L("无法连接本机 Ollama，请启动服务后重试。") : error.localizedDescription
            }
            isTesting = false
        }
    }
}
