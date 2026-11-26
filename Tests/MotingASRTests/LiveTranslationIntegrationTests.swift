import Foundation
import Testing
import MotingCore
import MotingTranslation
@testable import MotingASR

/// 合成英文按真实速度送进流式识别，再用本机模型翻译；不读取真实会议或使用录音设备。
@Test(.enabled(if: ProcessInfo.processInfo.environment["MOTING_LIVE_TRANSLATION_IT"] == "1"))
@MainActor
func syntheticEnglishMeetingTranslatesWhileSpeaking() async throws {
    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MotingDevelopment/asr", isDirectory: true)
    let store = ModelStore(root: cache)
    let model = ModelCatalog.englishZipformer
    try await store.install(model) { _ in }
    let recognizer = try SherpaRecognizer(model: model, directory: store.directory(for: model), lowLatency: true)
    let translation = LiveTranslation()
    let transcriber = LiveTranscriber(recognizer: recognizer, versionID: UUID()) { event in
        Task { @MainActor in
            switch event {
            case .partial(let line), .final(let line, _):
                if line.channel == .system { translation.submit(id: line.id, text: line.text, isFinal: line.isFinal) }
            case .retract(let id): translation.remove(id)
            }
        }
    }
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent("moting-english-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: wav) }
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", "Samantha", "-r", "110", "-o", wav.path, "--data-format=LEI16@16000",
                     "Let's move the launch to Monday so the team can monitor the rollout and keep the rollback switch ready."]
    try say.run(); say.waitUntilExit()
    #expect(say.terminationStatus == 0)
    var samples = try readWav16k(wav)
    let speechDuration = Double(samples.count) / 16_000
    samples += [Float](repeating: 0, count: 48_000)
    let start = ContinuousClock.now
    var firstTranslation: Double?, lastChange = 0.0, lastText = "", actualSpeechEnd = speechDuration
    let clock = ContinuousClock()
    func noteTranslation() {
        let text = translation.captions.values.map(\.text).sorted().joined()
        guard text != lastText, !text.isEmpty else { return }
        let t = start.duration(to: .now).components
        lastChange = Double(t.seconds) + Double(t.attoseconds) / 1e18
        if firstTranslation == nil { firstTranslation = lastChange }
        lastText = text
    }
    for offset in stride(from: 0, to: samples.count, by: 1_600) {
        transcriber.feed(.system, Array(samples[offset..<min(offset + 1_600, samples.count)]), startSample: offset)
        let next = Double(min(offset + 1_600, samples.count)) / 16_000
        try await clock.sleep(until: start.advanced(by: .nanoseconds(Int64(next * 1e9))))
        if Double(offset) / 16_000 < speechDuration, next >= speechDuration {
            let t = start.duration(to: .now).components
            actualSpeechEnd = Double(t.seconds) + Double(t.attoseconds) / 1e18
        }
        noteTranslation()
    }
    transcriber.finishAndWait()
    for _ in 0..<300 {
        noteTranslation()
        if !translation.isWorking, !translation.captions.isEmpty { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    noteTranslation()
    #expect(translation.error == nil)
    #expect(firstTranslation != nil && firstTranslation! < speechDuration, "讲话尚未结束时必须已经出现译文")
    #expect(translation.captions.values.contains { $0.isComplete && $0.text.range(of: "[\\p{Han}]", options: .regularExpression) != nil })
    #expect(lastChange - actualSpeechEnd < 1.5, "热模型下合成英文的句尾译文应在 1.5 秒内完成")
    print(String(format: "LIVE_TRANSLATION_BENCH audio=%.2fs firstChinese=%.2fs lastChangeAfterAudio=%.2fs",
                 speechDuration, firstTranslation ?? -1, lastChange - actualSpeechEnd))
    for caption in translation.captions.values { print("LIVE_TRANSLATION_RESULT \(caption.source) | \(caption.text)") }
}
