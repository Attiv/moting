import MotingASR
import MotingCore
import MotingTranslation
import SwiftUI

struct CollapsedCaption: View {
    let line: SubtitleLine
    @ObservedObject var translation: LiveTranslation

    var body: some View {
        let translated = translation.settings.enabled && translation.error == nil ? translation.captions[line.id]?.text : nil
        HStack(spacing: 6) {
            if translation.settings.enabled, translation.error != nil {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.warning)
            }
            Text(translated?.isEmpty == false ? translated! : line.text)
                .font(.system(size: 13)).lineLimit(1).truncationMode(.head)
        }
        .help(translation.error ?? "")
    }
}

struct TranslationControls: View {
    @ObservedObject var translation: LiveTranslation
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Toggle(isOn: $translation.settings.enabled) {
                    Label("英文 → 中文", systemImage: "translate")
                        .font(.system(size: 12, weight: .medium))
                }
                .toggleStyle(.switch).controlSize(.mini)
                Spacer(minLength: 0)
                if translation.settings.enabled {
                    Button { translation.settings.showOriginal.toggle() } label: {
                        Text(translation.settings.showOriginal ? "双语" : "中文")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    }
                    .buttonStyle(.plain)
                    .help("切换中文与双语字幕")
                }
                IconButton(symbol: "slider.horizontal.3", help: L("翻译设置")) {
                    UserDefaults.standard.set("translation", forKey: SettingsRoot.paneKey)
                    openSettings()
                }
            }
            if translation.settings.enabled {
                if let error = translation.error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                        Text(error).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("重试") { translation.retry() }.buttonStyle(.plain).foregroundStyle(Theme.captionAccent)
                    }
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: translation.isWorking ? "ellipsis" : "desktopcomputer")
                        Text(translation.isWorking ? "正在本机翻译" : "等待英文发言")
                    }
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.white.opacity(0.035))
    }
}

struct TranslatedCaptionLine: View {
    let line: SubtitleLine
    let showsSpeaker: Bool
    let isFirst: Bool
    @ObservedObject var translation: LiveTranslation

    private var caption: TranslatedCaption? { translation.settings.enabled ? translation.captions[line.id] : nil }
    private var hasTranslation: Bool { caption?.text.isEmpty == false }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if showsSpeaker {
                HStack(spacing: 6) {
                    Image(systemName: line.channel == .mic ? "mic" : "speaker.wave.2")
                    Text(line.channel == .mic ? L("我") : L("对方"))
                    Spacer()
                    if caption?.isTranslating == true {
                        Text("翻译中").font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(line.channel == .mic ? FloatingPanelView.micColor : Theme.captionAccent)
            }
            if hasTranslation, let caption {
                Text(caption.text)
                    .font(.system(size: 18, weight: .medium)).lineSpacing(5)
                    .foregroundStyle(.white.opacity(caption.isComplete ? 0.98 : 0.88))
                    .textSelection(.enabled)
            }
            if !hasTranslation || translation.settings.showOriginal || translation.error != nil {
                Text(line.text)
                    .font(.system(size: hasTranslation ? 12 : 16)).lineSpacing(hasTranslation ? 3 : 5)
                    .foregroundStyle(.white.opacity(hasTranslation ? 0.65 : line.isFinal ? 0.95 : 0.75))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isFirst ? 0 : showsSpeaker ? 20 : 12)
        .padding(.bottom, 4)
    }
}
