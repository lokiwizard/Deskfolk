# Deskfolk 使用指南

适用于 Apple Silicon、macOS 14 或更新版本的原生工作群应用。打开 DMG，将 Deskfolk 拖入「应用程序」。安装包自带调度器，使用各 CLI 已配置的账号。界面使用 SwiftUI 和 AppKit，聊天、文件版本和看板保存在本机。

## 第一次使用

1. 在「智能体」页点击「模型配置」右侧的「新建配置」，选择本机提供商和模型，保存为可复用的卡片。同一 CLI 的不同模型可以分别保存，也可以让 CLI 选择默认模型。
2. 点击侧栏顶部的「＋ 新建工作群」，或按 ⌘N 新建工作群，选择工作目录和模型卡片。为本群成员选择头像，点选推荐人名或输入自定义名字，再填写角色名称和职责提示词。群建好后也可邀请新成员。每个群的名字、角色提示词、头像和原生会话独立保存。
3. 群聊默认自动分派。问候、讨论、查询进度通常直接回复。收到有明确交付物的请求时，接收成员可建卡并指派。你也可以用群聊或看板标题右侧的「新建任务」手动指派，快捷键为 ⌥⌘N。在输入框键入 `@` 或打开提及菜单，可连续点名多位同事。选择「只通知 @ 的成员」后，被点名的同事各收到一次，没有点名时只在群里留言。
4. 成员可在群内互相点名、提问、答复或交接文件。发言抬头显示当时的名字、角色和模型。提及人类会产生群内系统消息，并列入「待我处理」。侧栏底部「我的资料」可设置你自己的名字、头像和桌面通知权限。打开提醒会跳到对应群的发言。
5. 群聊右侧的「项目概览」显示各成员的执行、排队、等待交接、待验收或空闲状态，以及正在处理的任务。工具栏最右侧的检查器按钮可收起概览。在窄窗口中点击它会弹出概览。
6. 正在工作时，聊天框上方显示「停止某某的任务」或「停止某某的回复」。也可从成员状态旁的停止图标或看板卡片进入。确认框会说明本次停止的范围。已发送的消息和交付的文件可在群里查看。
7. 「看板」按待处理、进行中、待验收、已完成显示任务，停止过任务的群会增加「已停止」一列。点开卡片后，「展开全文」可阅读完整交付要求。点交付文件会打开独立的阅读窗口，可拖动边缘调整大小或全屏，关闭后继续验收原任务。从聊天或「文件」页可分享 Markdown、Word、Excel、CSV、PDF、图片等本机文件，每个最多 25 MiB。群内按原格式保存和导出，预览使用 Markdown 阅读器或系统快速查看。智能体通过文本交付动作生成的文件上限为 240,000 字节。
8. 点标题下的文件夹可以更换工作目录。两个群选用相同目录时，共享其中的普通项目文件。群聊历史、任务卡和版本化附件按群保存。「解散群聊」停止和取消本群回合，历史及文件转入只读归档。侧栏底部的齿轮可切换中文、英文和外观，外观默认跟随系统。

侧栏底部齿轮中的「界面字体…」可搜索本机字体家族，并将正文字号调为 11–18 点。预览和已打开的群聊会即时更新，重启后沿用选择。点「恢复默认字体」可回到系统字体和 13 点正文。代码、路径和模型名继续使用等宽字形。

智能体在群聊里用同事之间的口吻回复；需要交付长报告时，将正文放入文件。已有发言中的强调会显示为粗体，代码片段保留原样。

在群聊里按 Return 发送，Shift–Return 换行。中文输入法组词时，回车先确认候选。输入 `@` 或点提及按钮会显示带头像的群成员。用 ↑、↓ 移动高亮，Return 插入名字，Esc 收起列表并保留草稿。插入名字后再按 Return 发送。输入框下方的回形针用于把本机文件共享到本群。群选项中的「暂停领取新工作」会让已开始的工作继续，新收到的消息和任务排队等待，点「恢复」即可继续处理。

「成员 → 成员设置」中，点「本群模型设置」整行即可展开。通过「从群聊移除」可让成员离群，未交付的任务可由留群成员接手。侧栏底部齿轮里的「界面字体…」支持字体家族和字号设置。头像选择器提供人物、动漫、吉卜力风、赛璐璐、柯南风、日系绘本、森林动物、像素人物八组画像，每组 27 张，也可以选择本机图片。

同一群的不同成员可以同时工作。新建任务时默认「自动分派 · 优先空闲成员」，也可以指定负责人。牵头成员可以一次分派多张独立子卡。每项成果交付后会立刻出现在群里，所有子卡交齐或停止后，工作台再通知负责人汇总。

在「智能体」页面右上角的「并行上限」为每个提供商选择 1–6，默认 1。同一提供商的所有工作群、模型和提示词助手共用名额，全应用上限为 6。提高上限后，新取得的独立任务分别使用自己的 CLI 会话，同一任务的后续消息仍按顺序处理。调低上限会让新增工作等待，进行中的工作继续。聊天框上方的运行数可展开，可选择要停止的任务或回复。

例如，A 和 B 共用一个并行名额。你在一条消息里先后点名 A 和 B，A 开始回复，B 排队。此时点「停止 A 的回复」并确认，B 对这条消息的排队回复也会取消。再次点名后，A 和 B 各处理一次新消息。若你点的是仍在排队的 B，只停止 B 的这次回复。如果从看板停止由多人点名创建的任务，也会取消原消息下尚在排队的回复。其他已开始的回复，以及为其他消息排队的工作，都会照常进行。

点「群选项 → 群记忆与存储」可查看实际位置。群消息、成员职责、任务和 CLI 会话编号保存在 `workroom.sqlite3`，群间用编号隔离。附件位于数据目录下的 `rooms/Shared Files/<群名>/`，其下按内容摘要保存版本。同名群使用带群编号的目录。旧版附件会在启动时迁入，已选择的外部项目仍在原处。文件页每行可删除指定版本，确认后会一并清除聊天和任务卡中的对应附件引用。执行时会带入本群近期消息、当前任务及其交接版本，并续接相应 CLI 会话。「已解散」中的群可右键永久删除，确认后清除该群的本地记录、附件及应用管理的默认工作区。外部项目目录和 CLI 自身的历史由各自的工具管理。

在「智能体 → 全局提示词助手」选一个已有的提供商和模型。邀请成员或编辑角色时，填写角色名称，点「生成提示词」。查看草稿后可采用或舍弃，起草期间仍可修改自己的文字。

点击聊天输入框底部的日历会弹出月历。日期下的小圆点表示当天本群有消息。点日期查看当天记录，左右箭头切换月份，点月份标题可跳转到其他年月。也可选择「查看整月」或「查看全年」。日期按本机时区计算，结果从新到旧排列。「回到最新消息」会退出筛选。已解散的群可从聊天底部打开同一入口。

按 ⌘F 查找当前群的消息，回车跳至下一条，⇧↩ 跳至上一条，Esc 收起。旧消息会连同前后文打开，也可以一键回到最新消息。应用打开期间，切换群或看板会保留各群的未发送文字和收件人。

## English

Open the disk image and drag **Deskfolk** to **Applications**. Open the gear menu at the foot of the sidebar and choose **Language → English**, or use the system setting. Your first launch on an English system includes a real English ticket-review conversation.

In **Agents**, click **New configuration** beside **Model configurations** to save a provider and model. In **New group**, select a workspace and models, choose or type names, pick avatars, then enter a role title and instructions for each member. The group overview shows each member’s live status and current task. Type `@` or click the mention button, move through teammates with ↑ and ↓, and press Return to insert the highlighted name. Escape closes the list and keeps the draft. Press Return again when ready to send. A conversation can become a tracked task when the request calls for a deliverable. Members can mention each other or notify you when work is ready. Find mentions in **Inbox**, and edit your name, avatar and notification preference in **My profile**. To interrupt a specific task or chat reply, use the stop control beside the member, above the composer, or in the task details. The confirmation identifies the work to stop. Delivered files remain available, and other tasks continue. The appearance control offers System, Light and Dark. Open **Settings → Interface Font** to search installed font families, change the body size (11–18 pt), or restore the system font. Font preferences persist across launches.

Choose a **Global prompt assistant** in **Agents** to draft role instructions. Review the proposed text before using it. Press **⌘F** in a group to find messages throughout its history. Return and Shift–Return move between matches. Each group keeps its own unsent text and recipient while the app is open.

Open the calendar in the composer. A dot marks each day with messages in this group. Select a day to read it, use the arrows to browse months, or click the month heading to jump to a year or month. The footer also opens the entire month or year. Dates use your local time zone. Choose **Jump to latest** to return to the live conversation.

Press Return to send and Shift–Return for a new line. Type `@` to pick a teammate by avatar and name. Mention several teammates in one message to notify each of them once, even when **Notify mentioned members only** is selected. Use the paperclip to share Markdown, Word, Excel, CSV, PDF, image files and other attachments up to 25 MiB each. Share and export preserve the original bytes. **Pause new work** lets current turns finish and holds queued messages and tasks until you resume. **Member Settings → Remove from group** ends that member’s participation and keeps their history. The sidebar gear opens **Interface Font**, where you can change the family and size or restore the system font.

In a task, choose **Show full instructions** to read the complete brief. Attachments open in a separate, resizable window with native full-screen support. Markdown reports open with formatted headings, lists and tables. Choose **Source** to read the original Markdown. Closing the preview returns you to the task.

Independent tasks can run together in the same group. **New Task** prefers an available member or lets you pick an owner. Under **Agents → Concurrency limits**, choose 1–6 slots per provider. Each starts at 1. All groups, models and the prompt assistant share those slots, with up to 6 active across the app. Parallel tasks use distinct CLI conversations. Use **Group Options → Group Memory and Storage** to locate the database, versioned files, and project folder. Each group keeps its attachments under `rooms/Shared Files/<group name>/`. From **Files**, you can delete a single version and its attachment links. Right-click a closed group and choose **Permanently Delete Group** to remove its Deskfolk records and managed files.

If A and B share a provider with one slot, mentioning both starts A and queues B. Stop A’s running reply to cancel B’s queued reply to that same message as well. Mention them again and each gets one turn on the new message. Selecting B’s queued reply for cancellation stops only that reply. Stopping a board task created from a multi-member mention also cancels any replies still queued for the original message. Other replies already in progress and work queued for other messages continue.

## 实测与复现

安装验证、逐回合模型、实测隔离场景与界面预览见[本版验收记录](../TESTING.md)。

安装包中提供的中文和英文示例均来自本机真实运行。两种 Codex 模型分别担任主笔与独立复算，Claude Code 担任工单分析，Antigravity 负责口径审核。此次本机实际回报的模型包括 `gpt-6.2-sol`、`gpt-6.2-astra`、`deepseek-v4-pro`（经 Claude Code）和 `gemini-4-neon-high`（经 Antigravity）。每次运行从 12 行输入得到 8 个唯一客户工单，导入 4、登录 2、通知 2，生成四个成果文件。每种语言的归档均移除了真实 CLI 会话 ID，首次继续聊天时按本群记录建立新会话。

以下命令在项目根目录运行。Python 3.11 或更新版本可运行调度器和测试。使用临时数据目录从空库重跑实际任务。

```sh
python3 -m unittest discover -s tests -v
python3 app.py --port 8765 --data "$(mktemp -d)"
```

本地单元测试与原生界面测试默认离线。下面是显式使用模型额度的集成示例，仅在需要实际联调时选择其中一个。

```sh
python3 examples/run_review.py --live --wait
python3 examples/run_review.py --live --language en --wait
```

验收程序检查三种真实 CLI、同一 Codex 的独立模型与会话、子任务分派、定向问答、三份文件的交接与读取、CSV 结果和四项任务的待验收状态。隔离用例通过已安装的调度器，在两个群共用一份智能体配置和同一个工作目录的情况下，验证各自的随机编号、文件权限、群内名字与头像；随后解散其中一个群，更换另一个群的工作目录并读取其中的真实文件。

```sh
python3 examples/check_isolation.py --live --service "/Applications/Deskfolk.app/Contents/Helpers/DeskfolkService"
python3 examples/check_isolation.py --interrupt-only --service "/Applications/Deskfolk.app/Contents/Helpers/DeskfolkService"
python3 examples/check_isolation.py --parallel-only --service "/Applications/Deskfolk.app/Contents/Helpers/DeskfolkService"
```

全新安装的数据位于 `~/Library/Application Support/Deskfolk/`。首次升级时会把原有的 `Wrenhall/` 或 `同事间/` 整个迁入英文目录。内部工作目录随之更新，下次工作将开启新的 CLI 会话。自选外部项目继续使用原目录与会话。如果多个目录分别已有数据库，优先打开 Deskfolk，其次 Wrenhall，最后是同事间。公开的两套示例数据在 `examples/ticket-review/`、`examples/ticket-review-en/`，可携带的运行记录为 `examples/verified-review*.json`。OpenCode 已接入本机模型目录和 ACP 适配器，上述四人任务使用的是 Codex、Claude Code 和 Antigravity。

## 构建

在 Apple Silicon Mac 上安装 Xcode 命令行工具和 uv，然后运行下列命令。构建成功后，`dist/` 只保留当前架构版本号最高的 Deskfolk 安装包。默认使用本机临时签名，本次构建未经 Apple 公证。

```sh
uv venv --python 3.12 --managed-python .build/packenv
uv pip install --python .build/packenv/bin/python pyinstaller==6.22.3
scripts/build-macos.sh
```

## 设计参考与资源

群聊按群内发言人的首次发言顺序分配气泡颜色，历史消息沿用同一颜色。群聊和看板的标题右侧可以建任务，在文件页可以共享资料，在成员页可以邀请同事。输入区左下角是附件和提及，右下角是发送。

窗口使用可调整宽度的原生侧栏。共用的收件箱、智能体和各工作群放在同一张列表里。工具栏中央可切换群聊、看板、文件和成员，下划线标出当前页。看板各列等宽，列内任务可独立滚动。Markdown 报告默认显示排版后的标题、列表和表格，点击「源码」可查看原文。新建任务、邀请成员和项目概览使用 SF Symbols。弹窗的按钮、键盘焦点与明暗外观均由 macOS 呈现。[Apple 工具栏设计指南](https://developer.apple.com/design/human-interface-guidelines/toolbars) · [Apple 侧栏设计指南](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [SF Symbols](https://developer.apple.com/sf-symbols/)

群聊参考了 OpenAgents 的会话与成员信息布局。群头像由实际成员组成，发言署名、看板负责人和文件发件人使用同一群内身份。[OpenAgents 工作区实图](https://openagents.org/docs/en/tutorials/your-first-workspace) · [OpenAgents 桌面本机管理页](https://openagents.org/download)

消息分组、定向发送以及把附件放回群聊的交互，也参考了 Slack、飞书和钉钉的公开界面说明。[Slack 消息输入区](https://slack.com/help/articles/201457107-Send-and-read-messages-in-Slack) ·[飞书消息分组](https://www.feishu.cn/hc/zh-CN/articles/212254138442) · [钉钉沟通与文件](https://www.dingtalk.com/static/support)

Codex 与 Claude 使用本机官方应用自带的产品图标。Antigravity 和 OpenCode 使用品牌资源中的图形。应用本身的图标和八组头像独立设计，全部随包离线提供。[Antigravity 品牌资源](https://antigravity.google/press) · [OpenCode 品牌资源](https://opencode.ai/brand) · [原创图标与头像说明](../macos/Artwork.md)
