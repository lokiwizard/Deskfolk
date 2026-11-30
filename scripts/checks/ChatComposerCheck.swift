import AppKit
import SQLite3
import SwiftUI
import ScreenCaptureKit

/// Run against the bundled example in a disposable --data-dir.
@main struct ChatComposerCheck: App {
    @StateObject private var store = Workspace()
    var body: some Scene {
        Window("Composer check", id: "composer-check") {
            RootView().environmentObject(store).task {
                do { try await check(); store.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8)); store.shutdown(); exit(1) }
            }
        }.defaultSize(width: 1180, height: 750)
    }

    @MainActor func check() async throws {
        guard CommandLine.arguments.contains("--data-dir"),ProcessInfo.processInfo.environment["DESKFOLK_OFFLINE_TEST"]=="1" else {
            throw APIError(message:"test requires isolated data and DESKFOLK_OFFLINE_TEST=1")
        }
        await store.start()
        guard store.ready, let room = store.data.rooms.first, let window = NSApp.windows.first(where: { $0.isVisible }) else {
            throw APIError(message: "example could not start: \(store.serviceIssue)")
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        store.selection = .room(room.id)
        func editor(in view: NSView?) -> RoleTextView? {
            guard let view else { return nil }
            if let text = view as? RoleTextView { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        for _ in 0..<100 where editor(in: window.contentView) == nil { try await Task.sleep(for: .milliseconds(30)) }
        guard let editor = editor(in:window.contentView), let input = editor.chatInput, let member = store.members.first else {
            throw APIError(message: "group composer or example member missing")
        }
        let draft = store.draft(in:room.id)
        draft.recipient = "note"
        try await store.mutate("pause",["paused":true],in:room.id)
        let original = store.messages.last?.id ?? 0
        let currentPosts = { self.store.messages.filter { $0.id > original && $0.sender == "user" } }
        let automatic = NSRange(location:NSNotFound,length:0)
        func key(_ modifiers: NSEvent.ModifierFlags = [], code: UInt16 = 36) throws {
            guard window.makeFirstResponder(editor),
                  let character = [125:"\u{f701}", 126:"\u{f700}", 53:"\u{1b}", 76:"\u{3}", 36:"\r"][code],
                  let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,characters:character,charactersIgnoringModifiers:character,isARepeat:false,keyCode:code)
            else { throw APIError(message: "could not deliver a keyboard event") }
            window.sendEvent(event)
        }
        func latest() async throws {
            try await Task.sleep(for:.milliseconds(180))
            for _ in 0..<100 where draft.sending { try await Task.sleep(for:.milliseconds(25)) }
            try await store.refresh()
        }
        func click(_ point: CGPoint, in target: NSWindow) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else {
                    throw APIError(message:"could not construct mouse click")
                }
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for:.milliseconds(200))
        }
        func bounds() throws -> CGRect {
            guard let scroll = editor.enclosingScrollView else { throw APIError(message:"composer viewport missing") }
            return scroll.convert(scroll.bounds, to:nil)
        }
        func capture(_ window: NSWindow, _ name: String) async throws {
            guard let index=CommandLine.arguments.firstIndex(of:"--preview-dir"), CommandLine.arguments.indices.contains(index+1),
                  #available(macOS 14.4, *) else {return}
            let windows = try await SCShareableContent.currentProcess.windows
            guard let match = windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {throw APIError(message:"test window missing")}
            let configuration = SCStreamConfiguration()
            configuration.showsCursor=false; configuration.ignoreShadowsSingleWindow=true
            configuration.width=Int(match.frame.width*window.backingScaleFactor);configuration.height=Int(match.frame.height*window.backingScaleFactor)
            let bitmap=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:match),configuration:configuration)
            let folder=URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try NSBitmapImageRep(cgImage:bitmap).representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(name+".png"))
        }
        try key()
        try await latest()
        guard currentPosts().isEmpty else { throw APIError(message: "empty Return posted a message") }
        guard editor.placeholderVisible else { throw APIError(message:"empty editor lost its placeholder") }
        editor.setMarkedText("k", selectedRange:NSRange(location:1,length:0), replacementRange:automatic)
        guard !editor.placeholderVisible else { throw APIError(message:"placeholder overlaps IME composition") }
        editor.insertText("开头", replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        guard !editor.placeholderVisible else { throw APIError(message:"placeholder overlaps typed text") }
        editor.insertText("",replacementRange:automatic)
        editor.setMarkedText("shuju",selectedRange:NSRange(location:5,length:0),replacementRange:automatic)
        try key()
        try await latest()
        guard currentPosts().isEmpty else { throw APIError(message:"Return during composition sent a partial message") }
        editor.insertText("数据",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        try key(.shift)
        editor.insertText("复核",replacementRange:automatic)
        guard draft.text == "数据\n复核" else { throw APIError(message:"Shift–Return lost the line break: \(draft.text)") }
        try key()
        try await latest()
        guard currentPosts().map(\.body) == ["数据\n复核"], draft.text.isEmpty else { throw APIError(message:"Return did not send exactly one multiline message") }

        guard editor.placeholderVisible else { throw APIError(message:"placeholder did not return after sending") }
        editor.insertText("请 @ 接手",replacementRange:automatic)
        editor.setSelectedRange(NSRange(location:3,length:0))
        try await Task.sleep(for:.milliseconds(150))
        guard input.query == "" else { throw APIError(message:"missing typed fragment at \(editor.selectedRange()), found \(String(describing: input.query)) in \(editor.string)") }
        try await capture(window, "typed-mention")
        let typed = try bounds()
        try await click(CGPoint(x:typed.minX+54,y:typed.minY-25),in:window)
        try await Task.sleep(for:.milliseconds(120))
        guard draft.text.hasPrefix("请 @"+member.name+" "),draft.text.hasSuffix("接手") else { throw APIError(message:"mention replaced text beyond the caret") }
        editor.insertText("hello@example.com",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        try await Task.sleep(for:.milliseconds(350))
        guard input.query == nil else { throw APIError(message:"email opened the mention list") }
        let toolbar = try bounds()

        try await click(CGPoint(x:toolbar.minX+48, y:toolbar.minY-20), in:window)
        guard input.query == "", window.firstResponder === editor else { throw APIError(message:"toolbar @ did not open the focused member picker") }
        try await capture(window,"button-mention")
        try key([],code:125)
        try key([],code:126)
        try key([],code:76)
        try await latest()
        guard draft.text == "hello@example.com @"+member.name+" ", currentPosts().count == 1 else {
            throw APIError(message:"keypad selection from toolbar sent the draft or replaced text beyond the caret")
        }
        try key([],code:76)
        try await latest()
        guard currentPosts().count==2,currentPosts().last?.mentions.contains(member.id)==true else {throw APIError(message:"keypad Enter failed to send the addressed message")}
        let extra = try await store.request("/api/profiles", ["provider":member.provider, "model":"offline-keyboard-fixture"])
        guard let id = try JSONDecoder().decode([String:String].self, from:extra)["profile"] else {
            throw APIError(message:"could not create the fifth fixture member")
        }
        let identity = GroupIdentity(name:"Casey",avatar:"anime:02",roleTitle:"Reviewer",role:"Read the fixture.")
        try await store.mutate("invite",identity.payload(id),in:room.id)
        try await Task.sleep(for:.milliseconds(120))
        let choices = store.members
        guard choices.count > 4 else { throw APIError(message:"missing scrollable fixture") }
        editor.insertText("请 @ 接手",replacementRange:automatic)
        editor.setSelectedRange(NSRange(location:3,length:0))
        try key([],code:126)
        guard input.highlighted(in:choices)?.id == choices.first?.id else { throw APIError(message:"Up at the first member selected a different row") }
        for _ in choices { try key([],code:125) }
        guard input.highlightedID == choices.last?.id else { throw APIError(message:"Down did not reach the last member") }
        try await Task.sleep(for:.milliseconds(150))
        try key([],code:126)
        let picked = choices[choices.count-2]
        try key()
        try await latest()
        guard draft.text == "请 @"+picked.name+" 接手",currentPosts().count == 2,window.firstResponder === editor else {
            throw APIError(message:"inline arrows and Return failed to select the highlighted member")
        }
        func replaceDraft(_ value: String) {
            editor.insertText(value,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        }
        replaceDraft("@Cas")
        try key([],code:125)
        guard input.matches(in:choices).map(\.id) == [id] else { throw APIError(message:"filter selected a nonmatching member") }
        try key([],code:53)
        try await Task.sleep(for:.milliseconds(130))
        guard input.query == nil, draft.text == "@Cas" else { throw APIError(message:"Escape reopened the chooser or changed the draft") }
        editor.insertText("e",replacementRange:automatic)
        try key()
        guard draft.text == "@Casey " else { throw APIError(message:"editing a dismissed query did not reopen it") }
        replaceDraft("@")
        editor.setMarkedText("k",selectedRange:NSRange(location:1,length:0),replacementRange:automatic)
        try key([],code:125)
        try key()
        try await latest()
        guard currentPosts().count == 2, !choices.contains(where:{ draft.text.contains("@"+$0.name+" ") }) else {
            throw APIError(message:"mention navigation intercepted input-method composition")
        }
        replaceDraft("")
        print("PASS inline and toolbar arrows, list boundaries, filtered selection, Escape, keypad Enter and IME priority; choosing a mention preserves the draft without sending.")
        let previousJob=store.jobs.map(\.id).max() ?? 0
        replaceDraft("＠")
        try key()
        editor.insertText("@",replacementRange:automatic)
        try key([],code:125)
        try key()
        editor.insertText("请分别回复",replacementRange:automatic)
        try key()
        try await latest()
        let expected=Array(choices.prefix(2).map(\.id))
        guard currentPosts().count==3,currentPosts().last?.mentions==expected,
              store.jobs.filter({$0.id>previousJob}).map(\.agent)==expected else {
            throw APIError(message:"two selected mentions did not create two room-local deliveries in mentions-only mode")
        }
        print("PASS full-width @ and two keyboard selections in mentions-only mode enqueue exactly one turn per member.")
        if CommandLine.arguments.contains("--check-pointer") {
            guard let display = NSScreen.screens.first else { throw APIError(message:"screen missing") }
            func quartz(_ point: CGPoint) -> CGPoint { CGPoint(x:point.x,y:display.frame.maxY-point.y) }
            let saved = quartz(NSEvent.mouseLocation)
            defer { CGWarpMouseCursorPosition(saved) }
            func matches(_ cursor: NSCursor, _ expected: NSCursor) -> Bool {
                cursor == expected || (cursor.hotSpot == expected.hotSpot && cursor.image.tiffRepresentation == expected.image.tiffRepresentation)
            }
            func move(_ point: CGPoint, expect: NSCursor) async throws {
                let position = quartz(window.convertPoint(toScreen:point))
                CGWarpMouseCursorPosition(position)
                let motion=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:position,mouseButton:.left)
                motion?.post(tap: .cghidEventTap)
                try await Task.sleep(for:.milliseconds(200))
                let cursor = NSCursor.current
                guard matches(cursor, expect) else {
                    throw APIError(message:"cursor mismatch at \(point): expected \(expect.hotSpot), got \(cursor.hotSpot), arrow \(NSCursor.arrow.hotSpot); pointer \(NSEvent.mouseLocation) / expected \(window.convertPoint(toScreen:point)), key=\(window.isKeyWindow)")
                }
            }
            let before = store.messages.last?.id ?? 0
            // Hold the visible page still until the recorded reply is ready to display.
            store.data.nextMessage = before + 1
            var db: OpaquePointer?
            guard sqlite3_open_v2(store.directory.appendingPathComponent("workroom.sqlite3").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
                throw APIError(message:"isolated fixture unavailable")
            }
            defer {sqlite3_close(db)}
            sqlite3_busy_timeout(db, 2000)
            let sql = """
                INSERT INTO messages(room,sender,recipient,kind,body,refs,created,model,mentions,author_name,role_title)
                SELECT room,agent,'','talk','Recorded reply for pointer check','[]',strftime('%s','now'),model,'[]',name,role_title
                FROM members WHERE room=\(room.id) ORDER BY rowid LIMIT 1
                """
            guard sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK else { throw APIError(message:"could not replay group reply") }
            NSApp.activate(ignoringOtherApps:true)
            window.makeKeyAndOrderFront(nil)
            for _ in 0..<40 where !window.isKeyWindow { try await Task.sleep(for:.milliseconds(50)) }
            guard window.isKeyWindow else {throw APIError(message:"test window could not obtain pointer focus")}
            let rect = try bounds()
            let field = CGPoint(x:rect.minX+55,y:rect.midY)
            let action = CGPoint(x:rect.minX+48,y:rect.minY-20)
            try await move(field,expect:.iBeam)
            try await move(action,expect:.arrow)
            try await store.latest(in:room.id)
            try await Task.sleep(for:.milliseconds(120))
            guard store.messages.contains(where: { $0.id > before && $0.sender == member.id }) else {throw APIError(message:"reply missing from latest page")}
            func actionRegion(in view:NSView?) -> ChatActionCursor.Region? {
                guard let view else {return nil}
                if let area=view as? ChatActionCursor.Region, area.bounds.contains(area.convert(action,from:nil)) {return area}
                return view.subviews.lazy.compactMap{actionRegion(in:$0)}.first
            }
            guard let region=actionRegion(in:window.contentView) else {throw APIError(message:"missing action cursor region")}
            // Hold one window coordinate through the production cursor repair, independent of
            // physical mouse activity elsewhere on the Mac. No mouse movement runs between the calls.
            NSCursor.iBeam.set()
            region.restoreActionCursor(at:action)
            guard matches(NSCursor.current,.arrow) else {throw APIError(message:"stale I-beam on stationary button")}
            NSCursor.iBeam.set()
            region.restoreActionCursor(at:field)
            guard matches(NSCursor.current,.iBeam) else {throw APIError(message:"action cursor escaped onto text")}
            try await move(field,expect:.iBeam)
            try await move(action,expect:.arrow)
            try await move(field,expect:.iBeam)
            print("PASS a recorded agent reply displayed beneath a stationary pointer, stale I-beam repaired on the @ button, correct text/arrow on return trips")
        }
        print("PASS empty Return, IME composition, Shift–Return, Return and keypad Enter posted to real group; mouse and keyboard picked the addressed member; mid-draft mention and email boundaries passed.")
    }
}
