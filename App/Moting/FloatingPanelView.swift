import MotingASR
import MotingCore
import SwiftUI

/// 悬浮窗内容：顶部状态栏、中间字幕区、底部操作区；收起时只剩一条胶囊
struct FloatingPanelView: View {
    @ObservedObject var recorder: RecordingController
    @ObservedObject var live: LiveTranscriptModel
    @ObservedObject var processing: ProcessingModel
    @ObservedObject var ui: FloatingPanelState

    /// 录音已结束、正在显示会后处理状态
    private var showingProcessing: Bool {
        !(recorder.state == .recording || recorder.state == .paused || recorder.state == .stopping)
            && processing.lastRecordedMeetingID != nil
    }

    static let micColor = Theme.me
    static let systemColor = Theme.them
    /// 字幕区顶部淡出带高度
    static let fadeHeight: CGFloat = 14
    private static let bottomID = "bottom"
    /// 字幕区是否停在最新一行（往上翻看时为 false）
    @State private var following = true

    var body: some View {
        VStack(spacing: 0) {
            if showingProcessing {
                processingView
            } else {
                recordingView
            }
        }
        .hudPanel(radius: ui.collapsed ? Theme.Radius.panelCollapsed : Theme.Radius.panel)
        .contextMenu {
            opacityMenu
            Divider()
            Button("退出 Moting") { NSApp.terminate(nil) }
        }
        // 面板带隐藏的标题栏，不忽略安全区内容会被往下挤、底部被裁掉
        .ignoresSafeArea()
    }

    /// 录音结束后：会后精准转写的进度（设计稿：标题 + 百分比、细进度条、说明）
    private var processingView: some View {
        let p = processing.lastRecordedMeetingID.flatMap { processing.progress[$0] } ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                switch processing.lastStatus {
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("精准转写完成").fontWeight(.semibold)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("精准转写失败").fontWeight(.semibold)
                case .waitingForPower:
                    Image(systemName: "powerplug").foregroundStyle(.secondary)
                    Text("等待接通电源").fontWeight(.semibold)
                case .paused:
                    Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
                    Text("精准转写已暂停").fontWeight(.semibold)
                default:
                    ProgressRing(progress: p).scaleEffect(0.8).frame(width: 16, height: 16)
                    Text("正在精准转写").fontWeight(.semibold)
                }
                Spacer()
                if processing.lastStatus == .running || processing.lastStatus == .queued || processing.lastStatus == .paused {
                    Text("\(Int(p * 100))%").monospacedDigit().foregroundStyle(.white.opacity(0.75))
                }
                IconButton(symbol: "xmark", help: L("关闭（转写在后台继续）")) { processing.dismissLastRecorded() }
                quitButton
            }
            .font(.system(size: 13))
            .padding(.leading, 14).padding(.trailing, ui.collapsed ? 9 : 10).padding(.top, ui.collapsed ? 0 : 10)
            // 收起时整行居中，点一下展开
            .frame(maxHeight: ui.collapsed ? .infinity : nil)
            .contentShape(Rectangle())
            .onTapGesture { ui.collapsed ? (ui.collapsed = false) : openMeeting() }
            if !ui.collapsed {
                if processing.lastStatus == .running || processing.lastStatus == .queued || processing.lastStatus == .paused {
                    ProgressView(value: min(1, max(0.02, p)))
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                        .padding(.horizontal, 14).padding(.top, 8)
                }
                Text(processingHint)
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 14).padding(.top, 8)
                HStack(spacing: 6) {
                    if let id = processing.lastRecordedMeetingID {
                        switch processing.lastStatus {
                        case .waitingForPower: Button("现在处理") { processing.processNow(id) }.buttonStyle(AppButtonStyle())
                        case .queued, .running: actionButton(L("暂停"), "pause.fill") { processing.pause(id) }
                        case .paused: actionButton(L("继续"), "play.fill") { processing.resume(id) }
                        default: EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 10)
            }
            if !ui.collapsed { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 点卡片任意空白处：到主窗口看这场会议
        .contentShape(Rectangle())
        .onTapGesture { if !ui.collapsed { openMeeting() } }
        .help(ui.collapsed ? L("展开") : L("在主窗口查看这场会议"))
    }

    private func openMeeting() {
        guard let id = processing.lastRecordedMeetingID else { return }
        processing.openMeeting(id)
    }

    private var processingHint: String {
        switch processing.lastStatus {
        case .done: L("已替换实时草稿，点这里查看。")
        case .failed: L("点这里到主窗口重试。")
        case .waitingForPower: L("正在使用电池，接通电源后自动开始。")
        case .paused: L("已完成的部分会保留，继续时接着处理。")
        default: L("可以关掉这个窗口，完成后会通知你。")
        }
    }

    @ViewBuilder
    private var recordingView: some View {
        if ui.collapsed {
            capsule
        } else {
            VStack(spacing: 0) {
                header
                TranslationControls(translation: live.translation)
                subtitles
                actions
            }
        }
    }

    private var recDot: some View {
        Circle().fill(recorder.state == .paused ? Color(nsColor: .systemOrange) : Theme.record).frame(width: 8, height: 8)
    }

    private var quitButton: some View {
        IconButton(symbol: "power", help: L("退出 Moting")) { NSApp.terminate(nil) }
    }

    /// 展开态头部：红点、计时、两路电平、收起、退出
    private var header: some View {
        HStack(spacing: 9) {
            recDot
            Text("Moting").font(.system(size: 14, weight: .semibold))
            Text(recorder.elapsed.clockText).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.65))
            if recorder.state == .paused {
                Text("已暂停").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            }
            LevelPair(meter: recorder.meter, micColor: Self.micColor, systemColor: Self.systemColor)
            Spacer(minLength: 4)
            IconButton(symbol: "minus", help: L("收起")) { ui.collapsed = true }
            quitButton
        }
        .padding(.leading, 18).padding(.trailing, 12)
        .padding(.top, 14).padding(.bottom, 12)
    }

    /// 收起后的胶囊：红点、计时、最新一句、停止；点文字展开
    private var capsule: some View {
        HStack(spacing: 10) {
            recDot
            Text(recorder.elapsed.clockText).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            // 收起时看不到警告文字，留个图标，悬停看详情
            if !recorder.warnings.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color(nsColor: .systemOrange))
                    .help(recorder.warnings.joined(separator: "\n"))
            }
            HStack(spacing: 6) {
                if let line = live.lines.last {
                    Text(line.channel == .mic ? L("我") : L("对方"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(line.channel == .mic ? Self.micColor : Self.systemColor)
                        .fixedSize()
                    // 只截断正文开头，保留最新的字
                    CollapsedCaption(line: line, translation: live.translation)
                } else {
                    Text(recorder.state == .paused ? L("已暂停") : L("录音中")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { ui.collapsed = false }
            .help("展开")
            Button { recorder.stop() } label: { Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(AppButtonStyle(kind: .record, iconOnly: true))
            .disabled(recorder.isStopping)
            .help("结束录音")
            quitButton
        }
        .padding(.leading, 14).padding(.trailing, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var subtitles: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(recorder.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch live.modelState {
            case .ready:
                transcriptLines
            case .missing:
                modelPrompt(L("实时字幕需要先下载识别模型（约 \(ByteCountFormatter.string(fromByteCount: live.selectedModel.totalSize, countStyle: .file))）"),
                            action: (L("下载"), { live.installSelected() }))
            case .downloading(let p):
                VStack(alignment: .leading, spacing: 4) {
                    Text("正在下载识别模型… \(Int(p * 100))%").font(.system(size: 12)).foregroundStyle(.secondary)
                    ProgressView(value: p).progressViewStyle(.linear).tint(.accentColor)
                    Text("下载完成后，本场录音会自动开始显示字幕").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .frame(maxHeight: .infinity)
            case .loading:
                modelPrompt(L("正在加载识别模型…"), action: nil)
            case .failed(let msg):
                modelPrompt(msg, action: (L("重试"), { live.installSelected() }))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var transcriptLines: some View {
        if live.lines.isEmpty {
            Text(live.waitingToAttach ? L("识别模型正在准备，字幕马上开始…") : L("等待说话…"))
                .font(.system(size: 12)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { viewport in
              ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(live.lines.enumerated()), id: \.element.id) { i, line in
                                TranslatedCaptionLine(line: line, showsSpeaker: i == 0 || live.lines[i - 1].channel != line.channel,
                                                      isFirst: i == 0, translation: live.translation)
                                    .id(line.id)
                            }
                            Color.clear.frame(height: 6).id(Self.bottomID)
                                .background(GeometryReader { geometry in
                                    Color.clear.preference(key: CaptionBottom.self,
                                                           value: geometry.frame(in: .named("captionViewport")).maxY)
                                })
                        }
                        // 顶部留出淡出带的高度：翻到最上面时第一行不被遮
                        .padding(.top, Self.fadeHeight)
                    }
                    .coordinateSpace(name: "captionViewport")
                    .onPreferenceChange(CaptionBottom.self) { bottom in
                        let atBottom = bottom <= viewport.size.height + 24
                        if following != atBottom { following = atBottom }
                    }
                    // 上下都淡出，字幕不会被标题栏和按钮生硬切断
                    .mask(VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fadeHeight)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 6)
                    })
                    // 打开窗口时（比如录音中途展开）也停在最新一行
                    .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    .onChange(of: live.lines) { _, _ in
                        if following { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                    .onReceive(live.translation.objectWillChange) { _ in
                        guard following else { return }
                        // 字幕高度要等这轮布局完成；在布局回调里同步切换跟随状态会来回触发重排。
                        DispatchQueue.main.async { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                    if !following {
                        Button {
                            following = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                        } label: {
                            Label("回到最新", systemImage: "arrow.down")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 4)
                        .transition(.opacity)
                    }
                }
              }
            }
        }
    }

    private func modelPrompt(_ text: String, action: (String, () -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.0, action: action.1).buttonStyle(AppButtonStyle())
            }
            Spacer(minLength: 0)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            actionButton(L("标记重点"), "star.fill") { recorder.mark() }
            if recorder.state == .paused {
                actionButton(L("继续"), "play.fill") { recorder.resume() }
            } else {
                actionButton(L("暂停"), "pause.fill") { recorder.pause() }
            }
            Spacer()
            Button(action: recorder.stop) {
                if recorder.isStopping { Text("正在结束…") } else { Label("结束", systemImage: "stop.fill") }
            }
            .buttonStyle(AppButtonStyle(kind: .record))
            .disabled(recorder.isStopping)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12).padding(.bottom, 16)
        .background(.white.opacity(0.025))
    }

    @ViewBuilder
    private var opacityMenu: some View {
        Text("透明度")
        ForEach([1.0, 0.85, 0.7, 0.55], id: \.self) { v in
            Button("\(Int(v * 100))%\(abs(ui.opacity - v) < 0.01 ? " ✓" : "")") { ui.opacity = v }
        }
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.buttonStyle(AppButtonStyle())
    }
}

private struct CaptionBottom: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 两路电平；单独观察 LevelMeter，每秒十几次的刷新只重绘这里
private struct LevelPair: View {
    @ObservedObject var meter: LevelMeter
    let micColor: Color
    let systemColor: Color

    var body: some View {
        HStack(spacing: 10) {
            MiniLevel(level: meter.levels[.mic] ?? 0, color: micColor, symbol: "mic.fill", help: L("我方声音（麦克风）"))
            MiniLevel(level: meter.levels[.system] ?? 0, color: systemColor, symbol: "speaker.wave.2.fill", help: L("对方声音（系统音频）"))
        }
    }
}

/// 一路声音的电平：图标说明是哪一路，后面几根居中的声波条随音量起伏，没声音时收成小圆点
private struct MiniLevel: View {
    let level: Float
    let color: Color
    let symbol: String
    let help: String

    /// 各条的大致轮廓，中间高两边低
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.75, 0.45]

    var body: some View {
        let v = Self.loudness(level)
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(v > 0 ? color : Color.white.opacity(0.45))
                .frame(width: 11)
            HStack(spacing: 2) {
                ForEach(Self.shape.indices, id: \.self) { i in
                    Capsule()
                        .fill(v > 0 ? color : Color.white.opacity(0.3))
                        .frame(width: 2.5, height: 2.5 + 10.5 * Self.shape[i] * v * Self.jitter(level, i))
                }
            }
            .frame(height: 13)
            .animation(.easeOut(duration: 0.08), value: level)
        }
        .frame(height: 20)
        .help(help)
    }

    /// RMS 换算成 0…1：-50dB 以下算没声音，-18dB 到顶；开方让小声也明显
    private static func loudness(_ rms: Float) -> CGFloat {
        guard rms > 0 else { return 0 }
        let x = min(1, max(0, (20 * log10(rms) + 50) / 32))
        return CGFloat(x.squareRoot())
    }

    /// 每根条随每次电平变化的伪随机系数（0.45…1），让条各自起伏而不是整体缩放
    private static func jitter(_ level: Float, _ i: Int) -> CGFloat {
        var h = level.bitPattern &* 2_654_435_761 &+ UInt32(i) &* 40_503
        h ^= h >> 15
        h = h &* 2_246_822_519
        h ^= h >> 13
        return 0.45 + 0.55 * CGFloat(h % 1_000) / 1_000
    }
}
