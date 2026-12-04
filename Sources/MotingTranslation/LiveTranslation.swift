import Combine
import Foundation
import MotingCore

public struct TranslatedCaption: Equatable, Sendable {
    public var text = ""
    public var source = ""
    public var isComplete = false
    public var isTranslating = false
    public init() {}
}

/// 每句提前翻译一次，定稿后再校正；推理串行进行，避免草稿改写淹没本机模型。
@MainActor
public final class LiveTranslation: ObservableObject {
    @Published public var settings: TranslationSettings {
        didSet {
            onSettingsChange?(settings)
            if settings.enabled != oldValue.enabled || settings.baseURL != oldValue.baseURL ||
                settings.model != oldValue.model || settings.glossary != oldValue.glossary {
                let latest = order.suffix(2).compactMap { id in inputs[id].map { (id, $0) } }
                reset()
                for (id, input) in latest { submit(id: id, text: input.text, isFinal: input.isFinal) }
            }
        }
    }
    @Published public private(set) var captions: [UUID: TranslatedCaption] = [:]
    @Published public private(set) var error: String?
    @Published public private(set) var isWorking = false
    public var onSettingsChange: ((TranslationSettings) -> Void)?

    private struct Input {
        var text: String
        var stable: String
        var isFinal: Bool
        var updatedAt = ContinuousClock.now
    }
    private var inputs: [UUID: Input] = [:]
    private var completedSources: [UUID: String] = [:]
    private var order: [UUID] = []
    private var pending: [UUID] = []
    private var debounce: [UUID: Task<Void, Never>] = [:]
    private var worker: Task<Void, Never>?
    private var generation = UUID()
    private let makeTranslator: @Sendable (TranslationSettings) -> any TextTranslating
    private var translator: (any TextTranslating)?
    private let interval: Duration

    public init(settings: TranslationSettings = .init(), interval: Duration = .milliseconds(250),
                makeTranslator: @escaping @Sendable (TranslationSettings) -> any TextTranslating = { OllamaTranslator(settings: $0) }) {
        self.settings = settings
        self.interval = interval
        self.makeTranslator = makeTranslator
    }

    public func reset() {
        generation = UUID()
        worker?.cancel(); worker = nil
        translator = nil
        debounce.values.forEach { $0.cancel() }; debounce = [:]
        inputs = [:]; completedSources = [:]; order = []; pending = []; captions = [:]
        isWorking = false; error = nil
    }

    public func remove(_ id: UUID) {
        inputs[id] = nil; captions[id] = nil; completedSources[id] = nil
        order.removeAll { $0 == id }; pending.removeAll { $0 == id }
        debounce.removeValue(forKey: id)?.cancel()
    }

    public func submit(id: UUID, text: String, isFinal: Bool) {
        guard settings.enabled else { return }
        guard text.range(of: "[A-Za-z]", options: .regularExpression) != nil else { remove(id); return }
        let previous = inputs[id]
        if previous == nil { order.append(id) }
        let stable = previous.map { Self.stablePrefix($0.text, text) } ?? ""
        inputs[id] = Input(text: text, stable: isFinal ? text : stable, isFinal: isFinal)
        if captions[id]?.source != text { captions[id]?.isComplete = false }
        guard error == nil else { return }
        if isFinal {
            debounce.removeValue(forKey: id)?.cancel()
            enqueue(id)
        } else if debounce[id] == nil {
            let epoch = generation
            debounce[id] = Task { [weak self, interval] in
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, self.generation == epoch else { return }
                self.debounce[id] = nil
                guard var input = self.inputs[id] else { return }
                // 说话停下后不等 ASR 端点，把已经稳定的尾词也送去翻译。
                if input.updatedAt.duration(to: .now) >= .milliseconds(150) {
                    input.stable = input.text
                    self.inputs[id] = input
                }
                guard input.stable.split(separator: " ").count >= 3 else { return }
                self.enqueue(id)
            }
        }
    }

    public func retry() {
        error = nil
        for id in order.suffix(2) { enqueue(id) }
    }

    private func enqueue(_ id: UUID) {
        guard let input = inputs[id], !input.stable.isEmpty else { return }
        if completedSources[id] == input.stable {
            if input.isFinal { captions[id]?.isComplete = true }
            return
        }
        guard input.isFinal || completedSources[id] == nil else { return }
        if !pending.contains(id) { pending.append(id) }
        guard worker == nil else { return }
        let epoch = generation
        worker = Task { [weak self] in await self?.drain(epoch: epoch) }
    }

    private func drain(epoch: UUID) async {
        isWorking = true
        let translator = self.translator ?? makeTranslator(settings)
        self.translator = translator
        while !pending.isEmpty, generation == epoch, !Task.isCancelled {
            let id = pending.removeFirst()
            guard let input = inputs[id], !input.stable.isEmpty,
                  input.isFinal || completedSources[id] == nil else { continue }
            let source = input.isFinal ? input.text : input.stable
            if completedSources[id] == source {
                captions[id]?.isComplete = input.isFinal
                continue
            }
            let context = order.prefix(while: { $0 != id }).suffix(2).compactMap { inputs[$0]?.text }.joined(separator: "\n")
            var caption = captions[id] ?? TranslatedCaption()
            // 校正先在后台生成，保留用户正在阅读的译文。
            let streamsUpdates = caption.text.isEmpty
            caption.source = source; caption.isComplete = false; caption.isTranslating = true
            captions[id] = caption
            do {
                let result = try await translator.translate(source, context: context) { [weak self] text in
                    guard streamsUpdates else { return }
                    await self?.update(id, text: text, source: source, epoch: epoch)
                }
                guard generation == epoch, !Task.isCancelled else { return }
                guard let latest = inputs[id], !latest.isFinal || latest.text == source else { continue }
                captions[id]?.text = result
                completedSources[id] = source
                captions[id]?.isTranslating = false
                captions[id]?.isComplete = inputs[id]?.isFinal == true && inputs[id]?.text == source
            } catch {
                guard generation == epoch, !Task.isCancelled else { return }
                captions[id]?.isTranslating = false
                self.error = (error as? URLError) != nil ? L("无法连接本机 Ollama，请启动服务后重试。") : error.localizedDescription
                pending = []
            }
        }
        guard generation == epoch else { return }
        isWorking = false
        worker = nil
    }

    private func update(_ id: UUID, text: String, source: String, epoch: UUID) {
        guard generation == epoch, let input = inputs[id], captions[id]?.source == source,
              !input.isFinal || input.text == source else { return }
        captions[id]?.text = text
    }

    /// 只提交连续两次识别共有的完整单词；正在改写的尾词留给下一次。
    public static func stablePrefix(_ previous: String, _ current: String) -> String {
        let a = previous.split(whereSeparator: \.isWhitespace), b = current.split(whereSeparator: \.isWhitespace)
        var count = 0
        while count < min(a.count, b.count), a[count] == b[count] { count += 1 }
        if count == b.count { count = max(0, count - 1) }
        return b.prefix(count).joined(separator: " ")
    }
}
