# Deskfolk 发布验证

## 0.3.13 · macOS 14 及以上 · Apple Silicon

- 在原生「智能体」页放置五个长短不同的模型名和一个 CLI 默认模型。在 1100 点和 680 点宽的窗口中，分别检查五列和三列布局。默认 13 点字号下，所有卡片的可见填充区域均高 124 点。改用 Georgia 18 点后均高 137 点。旧版在同一组样例中相差 15 点。[卡片布局回归](scripts/checks/ModelCardLayoutCheck.swift)
- 80 项离线测试通过。安装包已只读挂载，主程序与内置服务通过签名校验，并在临时工作区完成启动和退出检查。真实模型调用为零。

安装包 `Deskfolk-0.3.13-arm64.dmg` 的 SHA-256 为 `07d186882f4940af99d3058560801b8a4b891d58ddeaac8b68e7965b850d8c16`。

## 0.3.12 · macOS 14 及以上 · Apple Silicon

- 80 项离线测试通过，覆盖新成员和完成交互后的空闲状态、多人提及、同一提供商排队、文件版本和群间隔离。[测试代码](tests/)
- 在原生聊天框用方向键依次选中两位成员，然后按回车发送。聊天记录中有一条新消息，每位成员各收到一个执行回合。[输入框验收](scripts/checks/ChatComposerCheck.swift)
- 在原生应用中上传和导出 Markdown、Word、Excel、PDF、PNG、空文件和未识别格式的二进制文件，逐一核对内容。系统快速查看在本机渲染了 Word、Excel、PDF 和 PNG。另测了 25 MiB 边界、传输中断、历史附件兼容、跨群访问及删除后的访问。[原生附件验收](scripts/checks/AttachmentCheck.swift) · [接口验收](tests/test_attachment_http.py)
- 安装包只读挂载后，主程序和内置服务通过严格签名校验。安装包内置服务通过附件接口测试。本版采用本地临时签名，未经 Apple 公证。测试使用临时群与离线数据，真实模型调用为零。

安装包 `Deskfolk-0.3.12-arm64.dmg` 的 SHA-256 为 `a1761f0991c1d1f584d0a0b4398e9366cff698255bea1d65a214fcd8632b3684`。

## 0.3.11 · macOS 14 及以上 · Apple Silicon

在源码根目录运行离线回归。测试使用临时 SQLite 数据库、模拟智能体和已保存的样例回执。

```sh
DESKFOLK_OFFLINE_TEST=1 python3 -m unittest discover -s tests
```

- 74 项离线测试覆盖消息和文件的群间隔离、成员移除、排队与并发、任务中断、历史查询和数据迁移。[测试代码](tests/)
- 原生 macOS 界面验收覆盖回车发送、输入法候选、方向键选择成员、日历查找、看板尺寸、Markdown 报告和界面外观。0.3.11 还验证了八种风格共 216 张内置头像能在安装包内读取。[原生检查](scripts/checks/) · [历次验收记录](docs/testing-history.md)
- 安装包已只读挂载，主程序和内置服务通过严格签名校验，并在临时工作区完成启动和退出检查。本版 DMG 使用本地临时签名，未经过 Apple 公证。

下载后可在终端核对安装包的 SHA-256。

```sh
shasum -a 256 Deskfolk-0.3.11-arm64.dmg
```

预期为 `7a0f962a81234a6621d48cd34f2c46cfdba89822c219a46120d27ab7b3f32b7f`。
