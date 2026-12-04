<p align="center">
  <img src="App/Moting/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="96" height="96" alt="Moting 应用图标">
</p>

<h1 align="center">Moting</h1>

<p align="center">面向 macOS 的本地会议录音、语音转写与 AI 纪要工具。</p>

<p align="center">
  <a href="#快速开始">快速开始</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#数据与隐私">数据与隐私</a> ·
  <a href="CONTRIBUTING.md">参与开发</a> ·
  <a href="docs/README.md">项目文档</a>
</p>

Moting 是一款 macOS 会议录音与转写应用：分别录制麦克风和系统音频，在本机完成语音识别、说话人区分，并通过可配置的 AI 服务生成会议纪要。

**项目状态：开发中。** 当前应用版本为 `0.1.0`，尚不承诺稳定的接口和数据格式。界面支持简体中文和英文。

## 功能

- 双路录音、暂停与继续、菜单栏控制，以及全局快捷键 `⌥⌘R`。
- 实时字幕、会后离线转写、说话人区分与个人声纹匹配。
- 实时英文 → 中文字幕：边听边翻译、句尾校正，支持中文 / 双语显示与术语约定。
- 会议回放、转写稿编辑、文本复制与 Markdown 导出。
- 可配置 OpenAI 兼容接口或本机 Ollama，生成会议纪要。
- 本机模型下载与管理、存储用量查看，以及日历标题匹配。

## 界面预览

以下为应用实际界面截图。会议名称、人物和转写内容均为虚构演示数据。

### 会议转写与 AI 纪要

在同一窗口中浏览会议、按说话人查看转写、回放音频，并整理摘要、决策与待办。

![会议总览：左侧会议列表，中间按说话人排列的转写稿，右侧 AI 纪要与待办，底部音频回放条](docs/screenshots/meeting-overview.png)

<table>
  <tr>
    <th width="40%">录音与实时字幕</th>
    <th width="60%">识别模型管理</th>
  </tr>
  <tr>
    <td valign="top"><img src="docs/screenshots/live-recording.png" alt="录音悬浮窗：双路音量、实时字幕、标记重点、暂停和结束控制" width="500"></td>
    <td valign="top"><img src="docs/screenshots/model-settings.png" alt="识别模型设置：分别管理会中实时字幕与会后精准转写模型" width="800"></td>
  </tr>
</table>

## 环境要求

- Apple Silicon Mac（当前 sherpa-onnx 下载脚本仅提供 arm64 静态库）。
- macOS 14.2 或更高版本。
- Xcode 16 或更高版本，包含 Swift 6 工具链。
- XcodeGen；如使用 Homebrew，可执行 `brew install xcodegen`。
- 首次准备依赖和下载识别模型需要联网。

## 快速开始

### 下载安装

从 [GitHub Releases](https://github.com/lidedongsn/moting/releases/latest) 下载 `Moting-0.1.0-macOS-arm64.zip`，解压后将 `Moting.app` 拖入“应用程序”。支持 Apple Silicon 和 macOS 14.2 及以上版本。

当前下载包采用临时签名，未经 Apple 公证。首次打开的限制、安装步骤与校验方法见 [发布说明](docs/releases/v0.1.0.md)。

### 准备依赖与工程

在仓库根目录执行：

```sh
# 下载固定版本的 sherpa-onnx，生成本机二进制依赖
./Scripts/fetch-sherpa-onnx.sh

# 创建本机签名配置；在其中填写自己的 DEVELOPMENT_TEAM
cp App/Local.xcconfig.example App/Local.xcconfig

# 生成 Xcode 工程
(cd App && xcodegen generate)
open App/Moting.xcodeproj
```

在 Xcode 中选择 `Moting` scheme，确认 Signing & Capabilities 中使用自己的开发团队，然后运行。`Local.xcconfig` 和生成的 `.xcodeproj` 已被忽略；工程配置以 [App/project.yml](App/project.yml) 为准。

### 编译验证

以下命令从仓库根目录执行，仅编译，不进行签名或安装：

```sh
xcodebuild -project App/Moting.xcodeproj -scheme Moting \
  -configuration Debug -derivedDataPath .build/xcode \
  CODE_SIGNING_ALLOWED=NO build
```

### 首次使用

1. 启动应用，按引导授予麦克风和系统音频录制权限。
2. 下载所需语音模型；日历和通知权限可按需授予。
3. 从主窗口、菜单栏或通过 `⌥⌘R` 开始和结束录音。
4. 在会议详情中查看转写、编辑说话人，并按需配置 AI 纪要服务。

模型下载完成后，录音与语音识别可以在本机进行。

### 本机实时翻译

本分支增加了会中英译中字幕。系统声音一路作为“对方”翻译，麦克风一路保留原文；识别原文仍按现有方式保存。译文目前用于会中显示，不写入会后转写稿。

1. 安装 [Ollama](https://ollama.com)，在“设置 → Ollama”点击“启动 Ollama”，再从页面复制下载命令到终端执行：

   ```sh
   ollama pull hf.co/tencent/Hy-MT3-1.8B-GGUF:Q8_0
   ```

2. 在“设置 → 实时翻译”确认本机地址和模型名称，点击“试译”预热模型。
3. 英文会议可选择内置的“英文 Zipformer（低延迟）”，中英混说可先用 Paraformer，并下载相应识别模型。
4. 开始录音，在字幕窗打开“英文 → 中文”；点击“中文 / 双语”切换原文显示。

翻译只连接本机回环地址，不使用 AI 纪要服务或 API Key。首次翻译前，部分识别结果约每 250ms 合并一次；稳定短语提前翻译并逐步显示，完成后保留该句预览，句尾完整译文生成后一次性校正，避免反复整句改写。模型服务异常时保留原文，并提供重试。

“设置 → Ollama”可查看服务状态、停止由 Moting 启动的服务，并复制常用模型命令。外部启动的 Ollama 不会被接管；退出 Moting 只停止自己的服务。翻译模型仍由 Ollama 下载，未内置在安装包中。

这不是零延迟同传：语音识别、上下文、句尾修正和模型冷启动都会影响延迟。实测与复现方式见 [实时翻译说明](docs/live-translation.md)。

### 下载本机纪要模型

在“设置 → AI 纪要”选择“本机 Ollama”，可在“下载本机模型”中下载推荐的 `qwen3:4b-instruct`（约 2.5 GB），也可手动填写其他 Ollama 模型名称。需要先安装 Ollama；点击下载后，Moting 会按需启动本机服务，并显示进度、取消和错误提示。

下载只保存模型文件，不会加载模型或更改当前纪要模型。完成后点击“用于纪要”切换，再回到会议生成纪要。下载由 Ollama 管理，取消后可以重试；关闭设置不会中断下载，退出 Moting 会取消下载并停止由它启动的 Ollama 服务。

若提示“Ollama 拒绝了模型下载地址”，请检查代理工具或 DNS 配置；使用 Fake-IP 的网络可能触发 Ollama 的下载地址校验。

本机 Ollama 纪要通过原生接口为每次请求设置 16K token 上下文，并为输出设置 4K token 上限；长转写稿会分段总结后合并，单条超长发言也会切开。无需重新下载模型或修改 Ollama 的全局上下文配置。

### 安装到本机

如需安装 Release 版，可在配置好签名后，从仓库根目录运行 `./Scripts/install-app.sh`。该脚本会替换 `/Applications/Moting.app` 并打开应用；检测到正在录音时会停止安装。

## 数据与隐私

- Release 版的数据保存在 `~/Library/Application Support/Moting/`，包括数据库、会议音频、识别模型和个人声纹。
- Debug 版默认使用 `~/Library/Application Support/Moting Debug/`，与正式版数据分开。
- 语音识别在本机执行。调用远程 AI 纪要服务时，转写文本及提示词会发送到所选服务；使用本机 Ollama 时，请求发送到配置的本机接口。
- AI 服务的 API Key 保存在 macOS 钥匙串中，不写入仓库配置。
- 请勿将真实会议、声纹、模型、密钥或签名材料提交到 Git。忽略规则不能移除已经进入 Git 历史的文件。

## 开发与测试

```sh
# 先完成上述二进制依赖准备，再运行默认测试
swift test

# 可选：启用仓库自带的提交前检查
git config core.hooksPath Scripts/git-hooks
```

默认测试不启用需要真实录音、联网下载或本机会议数据的集成测试。环境变量和更多开发说明见 [CONTRIBUTING.md](CONTRIBUTING.md)。

仓库包含 [GitHub Actions 工作流](.github/workflows/ci.yml)，在推送和 Pull Request 时执行 Swift 测试及应用编译检查。CI 不执行安装、签名或发布。

## 问题反馈

请通过 GitHub Issues 报告问题或提出功能建议。问题报告应包含 macOS 版本、芯片架构、应用版本、复现步骤，以及预期和实际结果。请使用合成数据复现，避免上传真实会议、声纹或 API Key。

## 目录

| 路径 | 内容 |
| --- | --- |
| `App/` | SwiftUI 应用、资源、翻译和 XcodeGen 配置 |
| `Sources/` | 录音、存储、识别、回放、音频处理与纪要模块 |
| `Tests/` | 单元测试及按需启用的集成测试 |
| `Scripts/` | 依赖准备、安装、翻译检查和 Git hook |
| `docs/` | 文档索引、设计记录、实施计划与待办 |
| `Vendor/` | 本机生成的二进制依赖，不提交到 Git |

## 许可证与第三方代码

本项目的原创代码采用 [MIT License](LICENSE)。第三方代码、依赖和识别模型遵循各自的许可；详细信息见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
