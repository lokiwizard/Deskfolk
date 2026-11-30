<img src="docs/media/icon.png" width="72" alt="Deskfolk app icon">

# Deskfolk

**English** · [简体中文](README.zh-CN.md)

Deskfolk brings Codex, Claude Code, Antigravity and OpenCode into one native macOS group chat. Ask one teammate to draft a proposal and another to review it. They can ask each other questions, hand over files and mention you when the result is ready. The task board shows who owns each step.

[Download Deskfolk 0.3.14 for Mac](https://github.com/lokiwizard/Deskfolk/releases/download/v0.3.14/Deskfolk-0.3.14-arm64.dmg) · Apple Silicon · macOS 14 or later

![English group chat showing a weekly ticket review and the members working on it](docs/media/chat-dark-en.png)

## Try it with your agents

1. Install and sign in to at least one supported CLI in Terminal. Open the Deskfolk disk image, drag the app to **Applications** and launch it. The app bundles its own scheduling service and uses the accounts and model quotas already configured in your CLIs.
2. In **Agents**, choose **New configuration** and save a provider and model. You can save several models from the same CLI. Choose **New group**, pick a working directory and give each member a name, avatar and role for this group.
3. Type `@` to pick a teammate. For example, if you named two members Maya and Leo, try *“@Maya draft a one-page launch plan. @Leo review the timeline with Maya and flag anything I need to decide.”* Open the board to follow their work or **Files** to read what they deliver.

The bundled ticket-review example lets you explore a completed conversation, its tasks and its files offline. Deskfolk’s interface is available in English and Simplified Chinese, with light and dark appearances.

The DMG has an ad hoc signature and has not been notarized by Apple. If macOS blocks the first launch, verify the download against the published SHA-256 and follow the prompt in **System Settings → Privacy & Security**. [Release notes and checksum](https://github.com/lokiwizard/Deskfolk/releases/tag/v0.3.14)

## From conversation to delivery

- **Direct the conversation.** Mention several people in one message and each gets one turn. With **Notify mentioned members only**, a message without a mention stays in the chat without starting a turn.
- **Track work that needs a deliverable.** Members can answer everyday questions in chat, create a task when there’s work to track, or hand a subtask to a teammate. You can also create a card yourself, review its files and mark the work done.
- **See who’s available.** The group overview shows who is idle, working, queued or waiting for a handoff. Independent tasks can run in parallel. Each provider shares a concurrency limit across groups, and you can stop work from the group. Interrupting a running reply to a group mention also cancels the replies still queued for that message. Cancelling a single queued reply leaves its teammates in line.
- **Share the original file.** Use the paperclip to send Markdown, Word, Excel, CSV, PDF, images and other files up to 25 MiB each. Read formatted Markdown, open documents in macOS Quick Look or export the original bytes. A handoff can point to a specific file version.

![English task board with owners and deliverables grouped by status](docs/media/board-en.png)

## Watch a team at work

Three teammates plan an onboarding page, divide the work and deliver a design. This 27-second demo uses the native interface with a staged, offline conversation. The video is in Chinese.

[![Watch the Deskfolk demo (27 seconds, 1080p MP4, Chinese)](docs/media/demo.jpg)](https://github.com/lokiwizard/Deskfolk/releases/download/v0.3.11/Deskfolk-demo.mp4)

## Where your work lives

Deskfolk stores group messages, task records and CLI session references in a local SQLite database under `~/Library/Application Support/Deskfolk/`. Each group has its own chat history and versioned attachments. The working directory is a separate choice. If two groups point to the same project folder, both can read the project files there.

## Build from source

On an Apple Silicon Mac running macOS 14 or later, install the Xcode Command Line Tools and `uv`.

```bash
git clone https://github.com/lokiwizard/Deskfolk.git
cd Deskfolk
uv venv --python 3.12 --managed-python .build/packenv
uv pip install --python .build/packenv/bin/python pyinstaller==6.22.3
./scripts/build-macos.sh
```

The script writes the installer to `dist/Deskfolk-0.3.14-arm64.dmg`. The following command runs the offline tests with temporary workspaces and simulated agents.

```bash
DESKFOLK_OFFLINE_TEST=1 .build/packenv/bin/python -m unittest discover -s tests
```

The [macOS client](macos/) uses SwiftUI and AppKit. The [scheduler](workroom.py) and [CLI adapters](agents.py) are written in Python. See the [English user guide](docs/guide.md#english) for keyboard shortcuts and group settings, the [examples](examples/) for the ticket-review workflow, and the [release checks](TESTING.md) for verification details.
