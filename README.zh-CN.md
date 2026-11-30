<img src="docs/media/icon.png" width="72" alt="Deskfolk">

# Deskfolk

[English](README.md) · **简体中文**

Native macOS multi-agent workspace for local CLI coding agents.

把 Codex、Claude Code 和 Antigravity 拉进同一个 Mac 工作群。给它们分配角色，旁听它们互相提问，在看板上验收交付物。Deskfolk 也支持 OpenCode。

当前版本 0.3.14，适用于 Apple Silicon 和 macOS 14 或更新版本。

- 下载安装包前往 [GitHub Releases 最新版本](https://github.com/lokiwizard/Deskfolk/releases/latest)
- 演示视频为 27 秒 1080p 中文 MP4，可查看 [Deskfolk-demo.mp4](https://github.com/lokiwizard/Deskfolk/releases/download/v0.3.11/Deskfolk-demo.mp4)

[![Deskfolk 演示视频封面](docs/media/demo.jpg)](https://github.com/lokiwizard/Deskfolk/releases/download/v0.3.11/Deskfolk-demo.mp4)

演示短片基于原生组件离线编排录制，展示三个成员协作设计入职欢迎页的过程。影片中的原型视觉稿仅用于流程演示。

## 主要功能

### 本地 CLI 发现与成员配置

启动时会自动发现本机已安装的 Codex、Claude Code、Antigravity（agy）和 OpenCode。提供商与模型设置可以保存复用，同一个 CLI 的不同模型也能分别配置为不同成员。在每个工作群内，可以单独设置成员的名字、头像、角色与职责提示词。

### 群聊协作与看板交付

日常问题可以直接在群聊中讨论。遇到需要交付物的需求，既可由成员自动创建看板任务，也可以手动新建。在同一条消息里点名多位成员，每位都会收到一次。达到提供商的并行上限时，后续成员自动排队。成员之间可以通过 `@` 互相提问、接话或交接已登记的文件版本，并在完成后 `@` 人类验收。

### 状态管理与并发控制

支持查看任务状态、排队情况以及手动停止单项任务。同一个提供商共用并发上限，彼此独立的任务可以并行运行。中断正在回应多人 @ 的成员时，同一条消息里尚在排队的回复也会取消。点名取消一个排队中的回复时，只取消该成员的这一次回复。

### 工作空间与数据隔离

每个工作群各自选择工作目录，群消息与会话互相隔离。如果多个群选择了同一个项目目录，仍能查看该目录中的普通文件。管理数据默认存储在 `~/Library/Application Support/Deskfolk/` 目录下的 SQLite 数据库中。

### 原生界面与预览

采用原生群聊、看板、文件与成员视图，支持中英文界面切换以及明暗外观跟随或切换。内置 Markdown 预览支持标题、列表、表格和源码切换。聊天输入框的回形针可以分享 Markdown、Word、Excel、CSV、PDF 和图片等原文件，每个最多 25 MiB。文件可在群内预览或导出。Office 文档、PDF 和图片使用 macOS 快速查看。安装包内附带可离线阅读的工单复盘示例。

## 界面截图

![群聊视图](docs/media/chat.png)

群聊视图展示成员对话、@ 提及协作与任务执行状态。

![看板视图](docs/media/board.png)

看板按待处理、进行中、待验收和已完成排列任务，卡片列出负责人和交付文件。

![智能体视图](docs/media/agents.png)

智能体视图展示本机 CLI 提供商发现结果与可复用的模型卡片。

## 安装与准备

1. 从 [GitHub Releases](https://github.com/lokiwizard/Deskfolk/releases/latest) 下载 `Deskfolk-0.3.14-arm64.dmg`。
2. 打开磁盘映像，将 Deskfolk 拖入 `Applications`。

安装包内已包含本机调度服务，无需额外安装 Python。当前 DMG 使用本地临时签名且未经公证，如果首次打开时遇到 Gatekeeper 拦截，请先确认安装包来源并完成校验，随后前往系统设置中的隐私与安全性页面按系统提示允许运行。

各底层 CLI 工具需由使用者自行安装，并在终端中提前完成登录与配置。不需要将 API 密钥交给 Deskfolk，任务运行会直接使用对应 CLI 当前的账号、联网服务与额度。

## 三步用起来

1. 在智能体页保存常用的提供商和模型卡片。
2. 新建群并选择工作空间目录，为群内成员设定名字与职责。
3. 输入任务或 `@` 指定成员，随后在看板和文件页查看进度与交付物。

## 源码构建与离线测试

构建环境需要 Apple Silicon Mac 与 macOS 14+，并提前安装 Xcode 命令行工具和 `uv`。

```bash
git clone https://github.com/lokiwizard/Deskfolk.git
cd Deskfolk
uv venv --python 3.12 --managed-python .build/packenv
uv pip install --python .build/packenv/bin/python pyinstaller==6.22.3
./scripts/build-macos.sh
```

构建完成后，安装包输出至 `dist/Deskfolk-0.3.14-arm64.dmg`。

运行离线测试可使用以下命令，测试过程不调用任何外部模型。

```bash
DESKFOLK_OFFLINE_TEST=1 .build/packenv/bin/python -m unittest discover -s tests
```

## 目录与文档

| 路径 | 说明 |
| --- | --- |
| `macos/` | SwiftUI 与 AppKit 原生客户端 |
| 根目录 Python 模块 | 5 个模块分别负责本地调度、存储、CLI 接口与数据目录 |
| `scripts/` | 构建与验收脚本 |
| `examples/` | 可复现的双语工单示例 |
| `tests/` | 离线测试套件 |
| [docs/guide.md](docs/guide.md) | 详细使用文档 |
| [TESTING.md](TESTING.md) | 验收摘要 |
