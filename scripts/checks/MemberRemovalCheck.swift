import AppKit
import SwiftUI

@main struct MemberRemovalCheck: App {
    @StateObject private var store = Workspace()
    var body: some Scene {
        Window("Member removal check", id: "member-check") {
            RootView().environmentObject(store).task {
                do { try await check(); store.shutdown(); NSApp.terminate(nil) }
                catch {
                    FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8))
                    store.shutdown(); exit(1)
                }
            }
        }.defaultSize(width: 1240, height: 780).windowToolbarStyle(.unifiedCompact(showsTitle: false))
    }

    @MainActor func check() async throws {
        guard CommandLine.arguments.contains("--data-dir") else { throw APIError(message: "isolated data directory required") }
        await store.start()
        guard store.ready, let window = NSApp.windows.first(where: { $0.isVisible }) else {
            throw APIError(message: "workspace unavailable: \(store.serviceIssue)")
        }
        window.makeKeyAndOrderFront(nil); NSApp.activate()
        let profiles = store.data.profiles.prefix(2)
        guard profiles.count == 2 else { throw APIError(message: "sample needs two models") }
        let members = zip(profiles, ["June", "Rowan"]).map { profile, name in
            ["profile":profile.id, "name":name, "role_title":"Editor", "role_prompt":"Review the files.", "avatar":"anime:01"]
        }
        struct Created: Decodable { let room: Int }
        let data = try await store.request("/api/rooms",["members":members, "title":"Membership check"])
        let id = try JSONDecoder().decode(Created.self, from:data).room
        store.selection = .room(id)
        try await store.mutate("pause", ["paused":true], in:id)
        try await store.mutate("tasks", ["to":members[0]["profile"]!, "title":"Original card","body":"Review."], in:id)
        let originalCard = store.tasks.first?.id
        try await Task.sleep(for:.milliseconds(250))
        guard let bar = window.toolbar, let host = bar.items.first(where:{bar.centeredItemIdentifiers.contains($0.itemIdentifier)})?.view else {
            throw APIError(message:"group tabs unavailable")
        }
        let frame = host.convert(host.bounds,to:nil)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type, location:CGPoint(x:frame.maxX-8,y:frame.midY), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber, context:nil,
                eventNumber:0, clickCount:1, pressure:type == .leftMouseDown ? 1 : 0)
            if let event {NSApp.postEvent(event,atStart:false)}
        }
        for _ in 0..<60 where store.tab != 3 {try await Task.sleep(for:.milliseconds(30))}
        guard store.tab == 3 else {throw APIError(message:"Members tab click did not navigate")}

        func click(_ point: CGPoint, in target:NSWindow) async throws {
            NSApp.activate()
            target.makeKeyAndOrderFront(nil)
            for _ in 0..<40 where !target.isKeyWindow { try await Task.sleep(for:.milliseconds(25)) }
            guard target.isKeyWindow else { throw APIError(message:"native click target did not obtain keyboard focus") }
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                guard let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:target.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0) else {
                    throw APIError(message:"Could not create a click")
                }
                NSApp.postEvent(event,atStart:false)
            }
            try await Task.sleep(for:.milliseconds(450))
        }
        func list(in view:NSView?) -> NSScrollView? {
            guard let view else{return nil}
            if let scroll=view as? NSScrollView,scroll.contentSize.width>450,scroll.documentView != nil{return scroll}
            return view.subviews.lazy.compactMap{list(in:$0)}.first
        }
        func button(_ titles:Set<String>,in view:NSView?) -> NSButton? {
            guard let view else{return nil}
            if let button=view as? NSButton,titles.contains(button.title){return button}
            return view.subviews.lazy.compactMap{button(titles,in:$0)}.first
        }
        guard let clip=list(in:window.contentView)?.contentView else{throw APIError(message:"Members list unavailable")}
        let firstRow=CGPoint(x:clip.bounds.maxX-62,y:clip.isFlipped ? clip.bounds.minY+31:clip.bounds.maxY-31)
        try await click(clip.convert(firstRow,to:nil),in:window)
        guard case let .roomMember(subject)=store.sheet,subject.name=="June",let settings=window.attachedSheet,let content=settings.contentView else {
            throw APIError(message:"Failed to open June's settings; sheet=\(String(describing:store.sheet?.id)), windows=\(NSApp.windows.filter(\.isVisible).map{$0.title}).")
        }
        func modelField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == L("使用 CLI 默认模型") { return field }
            return view.subviews.lazy.compactMap { modelField(in: $0) }.first
        }
        let originalHeight = content.bounds.height
        // The bottom actions stay pinned while the settings sheet grows above them.
        let collapsedY: CGFloat = 86
        func rowPoint(x: CGFloat, distanceFromBottom: CGFloat) -> CGPoint {
            let y = content.isFlipped ? content.bounds.maxY - distanceFromBottom : content.bounds.minY + distanceFromBottom
            return content.convert(CGPoint(x:x,y:y), to:nil)
        }
        guard modelField(in: content) == nil else { throw APIError(message:"model section initially open") }
        try await click(rowPoint(x: 95, distanceFromBottom: collapsedY), in: settings)
        guard modelField(in: content) != nil else { throw APIError(message:"click on model settings text failed") }
        try await click(rowPoint(x: content.bounds.maxX - 52, distanceFromBottom: collapsedY + content.bounds.height - originalHeight), in: settings)
        guard modelField(in: content) == nil else { throw APIError(message:"click on model settings row trailing space failed") }
        print("PASS model settings label opens and trailing space closes the section")
        for confirm in [false,true] {
            let footer=CGPoint(x:82,y:content.isFlipped ? content.bounds.maxY-34 : content.bounds.minY+34)
            try await click(content.convert(footer,to:nil),in:settings)
            let choices:Set<String>=confirm ? [L("移除成员")] : ["取消","Cancel"]
            var candidate:NSButton?
            for _ in 0..<100 where candidate==nil {
                let alerts=NSApp.windows.filter{$0.isVisible && $0 !== settings && $0 !== window}
                candidate=alerts.lazy.compactMap({button(choices,in:$0.contentView)}).first
                if candidate==nil {try await Task.sleep(for:.milliseconds(30))}
            }
            guard let action=candidate else{
                throw APIError(message:"Expected confirmation on Settings after clicking \(footer); windows=\(NSApp.windows.filter(\.isVisible).map{$0.title})")
            }
            action.performClick(nil);try await Task.sleep(for:.milliseconds(350))
            if !confirm {
                guard store.members.count==2,store.tasks.first?.owner==subject.id,window.attachedSheet===settings else{
                    throw APIError(message:"Cancellation changed the member or its card")
                }
            }
        }
        for _ in 0..<100 where store.members.count != 1 || store.sheet != nil {try await Task.sleep(for:.milliseconds(30))}
        guard store.roomID==id,store.members.count==1,store.members[0].name=="Rowan",store.tasks.first?.id==originalCard,
              store.tasks.first?.owner==store.members[0].id,store.index.formerMembers[subject.id]?.avatar=="anime:01",
              store.name(subject.id)=="June",store.sheet==nil else {
            throw APIError(message:"confirmed removal lost the historical identity or failed to hand over the card")
        }
        print("PASS actual Members tab and Settings clicks, cancel and confirm removal, original card transferred to Rowan, June's historic identity and avatar preserved.")
    }
}
