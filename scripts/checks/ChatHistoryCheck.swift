import AppKit
import SQLite3
import Vision
import ScreenCaptureKit
import SwiftUI

@main struct ChatHistoryCheck: App {
    @StateObject private var store = Workspace()

    var body: some Scene {
        Window("Chat history check", id: "history-check") {
            RootView().environmentObject(store).environment(\.locale, Locale(identifier:InterfaceLanguage.code(InterfaceLanguage.selected))).task {
                do { try await run(); store.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8)); store.shutdown(); exit(1) }
            }
        }.defaultSize(width: 1180, height: 750)
    }

    @MainActor private func run() async throws {
        guard CommandLine.arguments.contains("--data-dir"), ProcessInfo.processInfo.environment["DESKFOLK_OFFLINE_TEST"] == "1" else {throw APIError(message:"disposable workspace required")}
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"America/New_York")!
        guard HistoryPeriod(year:2024,month:3,day:10).interval(in:calendar)?.duration == 23*3600,
              HistoryPeriod(year:2024,month:11,day:3).interval(in:calendar)?.duration == 25*3600,
              HistoryPeriod(year:2024,month:2).interval(in:calendar)?.duration == 29*86400 else {throw APIError(message:"calendar boundary regression")}
        await store.start()
        guard let profile=store.data.profiles.first, let sample=store.data.rooms.first,
              let window=NSApp.windows.first(where:{$0.isVisible}) else {throw APIError(message:"example unavailable")}
        let raw=try await store.request("/api/rooms",["title":"History QA","members":[["profile":profile.id,"name":"Casey","avatar":"anime:01","role_title":"Editor","role_prompt":"Review text."]]])
        guard let room=(try JSONSerialization.jsonObject(with:raw) as? [String:Int])?["room"] else {throw APIError(message:"missing new room")}
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        store.selection = .room(room)
        var fixture = Calendar.current.dateComponents([.year, .month], from: Date())
        fixture.day = 17
        fixture.hour = 12
        let stamp = Calendar.current.date(from: fixture)!.timeIntervalSince1970
        var database:OpaquePointer?
        guard sqlite3_open_v2(store.directory.appendingPathComponent("workroom.sqlite3").path,&database,SQLITE_OPEN_READWRITE,nil)==SQLITE_OK else {throw APIError(message:"fixture database missing")}
        defer {sqlite3_close(database)}
        let insert="INSERT INTO messages(room,sender,recipient,kind,body,refs,created)"
        let sql="""
        BEGIN IMMEDIATE;
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<55)
        \(insert) SELECT \(room),'user','','talk','Historical ' || i,'[]',\(stamp) FROM n;
        \(insert) VALUES(\(sample.id),'user','','talk','Other room secret','[]',\(stamp + 86400));
        COMMIT;
        """
        guard sqlite3_exec(database,sql,nil,nil,nil)==SQLITE_OK else {throw APIError(message:String(cString:sqlite3_errmsg(database)))}
        try await store.refresh()
        let draft = store.draft(in:room)
        draft.text="Unsent draft"
        // Query through the real client while the group contains more messages than its live window.
        let fixtureDay=Calendar.current.dateInterval(of:.day,for:Date(timeIntervalSince1970:stamp))!
        let page=try await store.history(in:room,during:fixtureDay,before:0,anchor:0,full:false)
        guard page.hasMore,page.messages.count==50,page.messages.first?.body=="Historical 55",
              !page.messages.contains(where:{$0.body=="Other room secret"}) else {throw APIError(message:"incorrect first page")}

        func pause() async throws {try await Task.sleep(for:.milliseconds(230))}
        try await pause()
        func openCalendar() async throws -> NSWindow {
            try await press("Browse chat history by date", in:window)
            for _ in 0..<60 {
                if let panel = NSApp.windows.first(where:{ $0 !== window && $0.isVisible && (276...345).contains($0.frame.width) && $0.frame.height > 220 }) {
                    try await pause()
                    return panel
                }
                try await Task.sleep(for:.milliseconds(30))
            }
            throw APIError(message:"missing calendar popover: "+NSApp.windows.filter(\.isVisible).map{String(describing:$0.frame)}.joined(separator:","))
        }
        let first = try await openCalendar()
        if let path=ProcessInfo.processInfo.environment["DESKFOLK_CALENDAR_CAPTURE"] {
            let image=try await capture(first)
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path))
        }
        if ProcessInfo.processInfo.environment["DESKFOLK_CALENDAR_SNAPSHOT_ONLY"] == "1" { return }
        try await expect("View month",in:first)
        let present = try await marked("17", in:first)
        let foreign = try await marked("18", in:first)
        guard present && !foreign else { throw APIError(message:"incorrect visible day markers") }
        try await click(NSPoint(x:first.frame.width-36,y:first.frame.height-35),in:first)
        try await pause()
        let nextMonth = Calendar.current.date(byAdding:.month,value:1,to:fixtureDay.start)!
        let header = nextMonth.formatted(.dateTime.year().month(.wide).locale(Locale(identifier:"en_US")))
        try await expect(header,in:first)
        try await click(NSPoint(x:first.frame.width-64,y:first.frame.height-35),in:first)
        try await pause()
        try await press("17", in:first)
        try await pause()
        guard !first.isVisible else {throw APIError(message:"selecting a day left the calendar open")}
        try await press("Next page", in:window)
        try await pause()
        try await expect("Historical 1", in:window)
        try await press("Previous page", in:window)
        try await pause()
        let second = try await openCalendar()
        try await press("18",in:second)
        try await pause()
        try await expect("No messages in this period",in:window)
        let third = try await openCalendar()
        try await press("View year",in:third)
        try await pause()
        try await expect("Next page",in:window)
        let fourth = try await openCalendar()
        try await press("View month",in:fourth)
        try await pause()
        try await expect("Next page",in:window)
        try await store.mutate("message",["body":"Arrived during history","post_only":true],in:room)
        try await pause()
        try await expect("Next page", in:window)
        try await press(L("回到最新消息"),in:window)
        try await pause()
        try await expect("Arrived during history",in:window)
        guard draft.text=="Unsent draft" else {throw APIError(message:"lost draft")}
        let openBeforeSwitch = try await openCalendar()
        store.selection = .room(sample.id)
        try await store.refresh()
        for _ in 0..<60 where store.currentRoom?.id != sample.id {try await Task.sleep(for:.milliseconds(40))}
        guard store.currentRoom?.id == sample.id else {throw APIError(message:"sample group not selected")}
        try await pause()
        guard !openBeforeSwitch.isVisible else {throw APIError(message:"filter survived group switch")}
        store.selection = .room(room)
        try await store.refresh()
        for _ in 0..<60 where store.currentRoom?.id != room {try await Task.sleep(for:.milliseconds(40))}
        guard let current=store.currentRoom,current.id == room else {throw APIError(message:"test group not selected")}
        try await store.disband(current)
        for _ in 0..<60 where store.currentRoom?.isClosed != true {try await Task.sleep(for:.milliseconds(40))}
        guard store.currentRoom?.isClosed == true else {throw APIError(message:"test group still open")}
        try await pause()
        let archived = try await openCalendar()
        try await press("17",in:archived)
        try await pause()
        try await expect("Next page",in:window)
        print("PASS native month popover, selecting days, empty day, whole year/month, paging, draft, group switch, archived group and daylight-saving boundaries.")
    }

    @MainActor private func capture(_ window:NSWindow) async throws -> CGImage {
        guard #available(macOS 14.4,*) else {throw APIError(message:"screen capture unavailable")}
        // ScreenCaptureKit composites native popovers into their owning window.
        let owner = NSApp.windows.first { $0.isVisible && $0.title == "Chat history check" } ?? window
        guard let target=try await SCShareableContent.currentProcess.windows.first(where:{$0.windowID==CGWindowID(owner.windowNumber)}) else {throw APIError(message:"missing test window")}
        let config=SCStreamConfiguration()
        config.width=Int(target.frame.width*owner.backingScaleFactor)
        config.height=Int(target.frame.height*owner.backingScaleFactor)
        config.showsCursor=false
        config.includeChildWindows=true
        config.ignoreShadowsSingleWindow=true
        let image=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:target),configuration:config)
        guard window !== owner else {return image}
        let scale=CGFloat(image.width)/owner.frame.width
        let rect=CGRect(x:(window.frame.minX-owner.frame.minX)*scale,y:(owner.frame.maxY-window.frame.maxY)*scale,
                        width:window.frame.width*scale,height:window.frame.height*scale)
        guard let crop=image.cropping(to:rect) else {throw APIError(message:"missing popover image")}
        return crop
    }
    @MainActor private func location(_ label:String,in window:NSWindow) async throws -> CGPoint {
        let image = try await capture(window)
        let request=VNRecognizeTextRequest()
        request.recognitionLanguages=["en-US"]
        try VNImageRequestHandler(cgImage:image).perform([request])
        let labels=(request.results ?? []).compactMap{$0.topCandidates(1).first}
        for item in labels.sorted(by:{$0.string.count < $1.string.count}) {
            if let range=item.string.range(of:label,options:.caseInsensitive), let rect=try item.boundingBox(for:range)?.boundingBox {
                return CGPoint(x:rect.midX*window.frame.width,y:rect.midY*window.frame.height)
            }
        }
        throw APIError(message:"Missing "+label+" in "+labels.map(\.string).joined(separator:" | "))
    }
    @MainActor private func marked(_ day: String, in window: NSWindow) async throws -> Bool {
        let point = try await location(day, in: window)
        let image = try await capture(window)
        let scale = CGFloat(image.width) / window.frame.width
        let rect = CGRect(x: (point.x - 4) * scale, y: (window.frame.height - point.y + 5) * scale,
                          width: 8 * scale, height: 11 * scale).integral
        guard let crop = image.cropping(to: rect) else {throw APIError(message:"missing day marker area")}
        let bitmap = NSBitmapImageRep(cgImage:crop)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
                   color.blueComponent-color.redComponent > 0.16, color.blueComponent-color.greenComponent > 0.08 {return true}
            }
        }
        return false
    }

    @MainActor private func press(_ label:String,in window:NSWindow) async throws {
        @MainActor func editor(_ v:NSView) -> RoleTextView? {
            if let field = v as? RoleTextView {return field}
            return v.subviews.lazy.compactMap{editor($0)}.first
        }
        let point:NSPoint
        if label == "Browse chat history by date", let scroll=editor(window.contentView!)?.enclosingScrollView {
            let rect=scroll.convert(scroll.bounds,to:nil)
            point=NSPoint(x:rect.minX+82,y:rect.minY-21)
        } else {
            point=try await location(label,in:window)
        }
        try await click(point,in:window)
    }

    @MainActor private func click(_ point:NSPoint,in window:NSWindow) async throws {
        if window.title != "Chat history check", let screen = NSScreen.screens.first {
            let global = window.convertPoint(toScreen: point)
            let position = CGPoint(x:global.x, y:screen.frame.maxY-global.y)
            let saved = NSEvent.mouseLocation
            defer { CGWarpMouseCursorPosition(CGPoint(x:saved.x,y:screen.frame.maxY-saved.y)) }
            CGWarpMouseCursorPosition(position)
            try await Task.sleep(for:.milliseconds(100))
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                guard let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0) else {throw APIError(message:"missing popover event")}
                window.sendEvent(event)
                try await Task.sleep(for:.milliseconds(65))
            }
            return
        }
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            guard let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0) else {throw APIError(message:"missing event")}
            NSApp.postEvent(event,atStart:false)
        }
    }
    @MainActor private func expect(_ label:String,in window:NSWindow) async throws {
        _ = try await location(label,in:window)
    }

}
