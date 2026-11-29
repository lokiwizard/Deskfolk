# Deskfolk 发布验证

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
