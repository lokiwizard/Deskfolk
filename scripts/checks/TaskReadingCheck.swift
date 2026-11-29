import AppKit
import ScreenCaptureKit
import SwiftUI
import Vision
import WebKit

/// Launch with a disposable ticket fixture. Every operation runs locally.
@main struct TaskReadingCheck: App {
    @StateObject private var store = Workspace()
    var body: some Scene {
        Window("Deskfolk", id: "reading-check") {
            RootView().environmentObject(store).task {
                do { try await run(); store.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error)\n".utf8)); store.shutdown(); exit(1) }
            }
        }.defaultSize(width: 1180, height: 750)
    }

    @MainActor private func run() async throws {
        try require(CommandLine.arguments.contains("--data-dir"), "requires a disposable workspace")
        try checkChatMessages()
        await store.start()
        guard let room = store.data.rooms.first, let main = NSApp.windows.first(where: { $0.isVisible }) else {
            throw APIError(message: "workspace missing")
        }
        NSApp.activate()
        main.makeKeyAndOrderFront(nil)
        store.selection = .room(room.id)
        try await store.refresh()
        try await store.mutate("pause", ["paused":true], in:room.id)
        let end = "End of instructions"
        let body = (1...70).map { "Review item \($0). 核对技术路线、应用场景与交付要求。" }.joined(separator:"\n") + "\n" + end
        try await store.mutate("tasks", ["title":"Report review", "body":body], in:room.id)
        guard let task = store.tasks.last(where: { $0.assignment == body }) else { throw APIError(message:"brief was truncated in storage") }
        store.sheet = .task(task.id)
        try await settle()
        guard let sheet = main.attachedSheet, let scroll = find(NSScrollView.self, in:sheet.contentView) else {
            throw APIError(message:"task detail scroll view missing")
        }
        let shortHeight = scroll.documentView!.bounds.height
        try await click(label:L("展开全文"), in:sheet)
        _ = try await location(of:L("收起全文"), in:sheet)
        try require(scroll.documentView!.bounds.height > shortHeight + 500, "expanded text height \(scroll.documentView!.bounds.height), collapsed height \(shortHeight)")
        try await click(label:L("收起全文"), in:sheet)
        try require(abs(scroll.documentView!.bounds.height - shortHeight) < 3, "collapse changed the initial layout")
        try await click(label:L("展开全文"), in:sheet)
        let document = scroll.documentView!
        let bottom = document.isFlipped ? document.bounds.height - scroll.contentSize.height : 0
        scroll.contentView.scroll(to:NSPoint(x:0, y:max(0,bottom)))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        _ = try await location(of:end, in:sheet)
        _ = try await location(of:L("关闭"), in:sheet)
        try await click(label:L("关闭"), in:sheet)
        print("PASS expanded/collapsed and scrolled to the last instruction in a 70-line task; footer stayed visible.")

        guard let file = store.documents.first(where: { $0.task != nil }), let ownerTask = file.task else {
            throw APIError(message:"example has no delivered file")
        }
        store.sheet = .task(ownerTask)
        try await settle()
        guard let originatingSheet = main.attachedSheet else { throw APIError(message:"delivery sheet missing") }
        let deliveryHeading = try await location(of:L("交付文件"), in:originatingSheet)
        let fileLink = NSPoint(x:deliveryHeading.x, y:deliveryHeading.y - 31)
        try await click(at:fileLink, in:originatingSheet)
        let preview = try previewWindow(for:file)
        try require(preview.sheetParent == nil && preview.canBecomeKey && preview.styleMask.contains(.resizable) && preview.collectionBehavior.contains(.fullScreenPrimary), "preview is not an independent resizable window")
        let size = preview.contentView!.bounds.size
        try require(size.width > 760 && size.height > 480, "small default preview: \(size)")
        store.preview(file)
        try require(try previewWindow(for:file) === preview, "duplicate preview for same attachment")
        preview.performClose(nil)
        try await settle()
        try require(main.attachedSheet === originatingSheet, "closing preview lost the originating task sheet")
        store.sheet = nil
        try await settle()

        let report = """
        # Delivery review

        ## Review checklist

        - Check the source material
          - Confirm the reporting period
        - Read the final summary

        1. Review
        2. Approve

        | Item | Owner | Count |
        | :--- | :--- | ---: |
        | **Draft** | June | 12 |
        | Notes | | 3 |

        ```text
        total = 2 ** 3
        ```

        """ + String(repeating:"Read **source** as written. ", count:6500) + "\nREPORT END\n"
        try await store.mutate("files", ["name":"long-report.md", "content":report], in:room.id)
        store.tab = 2
        try await settle()
        try await click(label:"long-report.md", in:main)
        let longFile = store.documents.first { $0.name == "long-report.md" }!
        let reader = try previewWindow(for:longFile)
        try await checkReport(in:reader)
        try await click(label:L("源码"), in:reader)
        guard let text = find(NSTextView.self, in:reader.contentView), let viewport = text.enclosingScrollView else {
            throw APIError(message:"missing native document reader")
        }
        try require(text.string == report && text.isSelectable && !text.isEditable, "source bytes or selection changed")
        for width in [540, 1060] {
            reader.setContentSize(NSSize(width:width,height:570))
            try await settle()
            try require(text.frame.width <= viewport.contentSize.width + 2 && text.textContainer?.widthTracksTextView == true, "horizontal clipping at width \(width)")
        }
        text.scrollRangeToVisible(NSRange(location:(report as NSString).length-2,length:1))
        try await settle()
        _ = try await location(of:"REPORT END", in:reader)
        try await click(label:L("预览"), in:reader)
        try await checkReport(in:reader)
        reader.toggleFullScreen(nil)
        for _ in 0..<60 where !reader.styleMask.contains(.fullScreen) { try await Task.sleep(for:.milliseconds(50)) }
        try require(reader.styleMask.contains(.fullScreen), "native full screen unavailable")
        try await Task.sleep(for:.milliseconds(600))
        reader.toggleFullScreen(nil)
        for _ in 0..<60 where reader.styleMask.contains(.fullScreen) { try await Task.sleep(for:.milliseconds(50)) }
        try await settle()
        try await store.mutate("delete_file", ["file":longFile.id], in:room.id)
        for _ in 0..<80 where reader.isVisible { try await Task.sleep(for:.milliseconds(50)) }
        try require(!reader.isVisible && store.index.files[longFile.id] == nil, "deleted file still visible=\(reader.isVisible), in room snapshot=\(store.index.files[longFile.id] != nil), full screen=\(reader.styleMask.contains(.fullScreen))")
        print("PASS clicked task and Files attachments, reused and closed a preview without losing task; initial size \(size), wrapped at two widths, full screen, exact \(report.utf8.count) UTF-8 bytes and last line visible.")
    }

    @MainActor private func checkReport(in window: NSWindow) async throws {
        let check = """
        document.querySelector('h1')?.textContent === 'Delivery review' &&
        document.querySelector('h2')?.textContent === 'Review checklist' &&
        document.querySelector('ul li ul li')?.textContent.includes('Confirm') &&
        document.querySelectorAll('ol li').length === 2 &&
        document.querySelectorAll('th[scope="col"]').length === 3 &&
        document.querySelector('tr:nth-child(2) td strong')?.textContent === 'Draft' &&
        document.querySelector('tr:nth-child(3) td:nth-child(2)')?.textContent === '' &&
        document.querySelector('tr:nth-child(3) td:nth-child(3)')?.textContent === '3' &&
        document.querySelector('pre code')?.textContent.includes('2 ** 3') &&
        document.querySelector('article')?.textContent.includes('REPORT END')
        """
        for _ in 0..<150 {
            if let web = find(WKWebView.self, in:window.contentView), !web.isLoading {
                let matched = await withCheckedContinuation { continuation in
                    web.evaluateJavaScript(check, in:nil, in:.defaultClient) { result in
                        continuation.resume(returning:(try? result.get() as? Bool) == true)
                    }
                }
                if matched { return }
            }
            try await Task.sleep(for:.milliseconds(80))
        }
        throw APIError(message:"Missing formatted headings, nested lists, table cells, code, or report ending")
    }

    private func checkChatMessages() throws {
        let sample = "结果：**报告已完成**。\n\n**下一步：**请核对\n- \u{60}a ** b\u{60}"
        try require(ChatMessageText.plain("**交付：**请看 `**示例：**原样`") == "交付：请看 **示例：**原样", "inline code interfered with an adjacent CJK label")
        let styled = ChatMessageText.render(sample)
        try require(String(styled.characters) == "结果：报告已完成。\n\n下一步：请核对\n• a ** b", "office message lost text or exposed emphasis")
        try require(styled.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }, "bold emphasis lost")
        try require(ChatMessageText.plain("使&#x7528; **报告**") == "使用 报告", "numeric entity was not decoded")
        try require(ChatMessageText.plain("# 说明\n```python\nvalue = 2 ** 3\nprint('**')\n```\n完成") == "说明\nvalue = 2 ** 3\nprint('**')\n完成", "source in code fence changed")
        try require(ChatMessageText.plain(#"文件 *.md，公式 a * b，转义 \*\*"#) == "文件 *.md，公式 a * b，转义 **", "literal stars changed")
        print("PASS formatted emphasis, CJK labels, HTML entities, multiline messages, fenced code and literal stars.")
    }

    @MainActor private func previewWindow(for file: Document) throws -> NSWindow {
        let matches = NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue == "file-preview-\(file.room)-\(file.id)" }
        guard matches.count == 1 else { throw APIError(message:"Expected one open preview for \(file.name), found \(matches.count) in \(NSApp.windows.filter(\.isVisible).map { ($0.title,$0.identifier?.rawValue) })") }
        return matches[0]
    }

    @MainActor private func location(of text:String, in window:NSWindow) async throws -> NSPoint {
        // ScreenCaptureKit composites a sheet together with its parent on macOS.
        let captured = window.sheetParent ?? window
        guard #available(macOS 14.4, *),
              let target = try await SCShareableContent.currentProcess.windows.first(where:{ $0.windowID == CGWindowID(captured.windowNumber) }) else {
            throw APIError(message:"Cannot capture test window")
        }
        let config = SCStreamConfiguration()
        config.width = Int(target.frame.width * window.backingScaleFactor)
        config.height = Int(target.frame.height * window.backingScaleFactor)
        config.includeChildWindows = true
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:target), configuration:config)
        if let path = ProcessInfo.processInfo.environment["DESKFOLK_READING_CAPTURE"] {
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path))
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = InterfaceLanguage.isEnglish ? ["en-US"] : ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage:image).perform([request])
        let observations = (request.results ?? []).compactMap { $0.topCandidates(1).first }
        let exact = observations.filter { $0.string.caseInsensitiveCompare(text) == .orderedSame }
        let shorter = observations.sorted { $0.string.count < $1.string.count }
        for item in exact + shorter {
            if let range = item.string.range(of:text, options:.caseInsensitive), let box = try item.boundingBox(for:range)?.boundingBox {
                let point = NSPoint(x:box.midX * captured.frame.width, y:box.midY * captured.frame.height)
                let local = window.convertPoint(fromScreen: captured.convertPoint(toScreen: point))
                if NSRect(origin:.zero,size:window.frame.size).contains(local) {
                    return local
                }
            }
        }
        throw APIError(message:"Missing visible text \(text) in \(observations.map(\.string).joined(separator:" | "))")
    }

    @MainActor private func click(label:String, in window:NSWindow) async throws {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for:.milliseconds(120))
        try await click(at:location(of:label,in:window), in:window)
    }

    @MainActor private func click(at point:NSPoint, in window:NSWindow) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)
            NSApp.postEvent(event!,atStart:false)
        }
        try await settle()
    }

    @MainActor private func find<T:NSView>(_ type:T.Type, in view:NSView?) -> T? {
        guard let view else { return nil }
        return (view as? T) ?? view.subviews.lazy.compactMap { find(type,in:$0) }.first
    }

    private func settle() async throws { try await Task.sleep(for:.milliseconds(450)) }

    private func require(_ condition: Bool, _ message:String) throws {
        if !condition { throw APIError(message:message) }
    }
}
