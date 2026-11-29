import AppKit
import SwiftUI
import ScreenCaptureKit
import Vision

// Render the actual native views with the example in a disposable app bundle.
@main struct ViewSnapshots:App {
    @StateObject private var store=Workspace()
    var body:some Scene{
        Window(productName,id:"preview"){
            RootView().environment(\.locale,Locale(identifier:InterfaceLanguage.code(InterfaceLanguage.selected))).environmentObject(store).task{
                do{
                    try await render()
                    store.shutdown();NSApp.terminate(nil)
                }catch{FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8));store.shutdown();exit(1)}
            }
        }.defaultSize(width:1180,height:750).windowToolbarStyle(.unified(showsTitle:false))
    }
    @MainActor func render()async throws{
        let args=CommandLine.arguments
        guard let flag=args.firstIndex(of:"--preview-dir"),args.indices.contains(flag+1),args.contains("--data-dir") else{throw APIError(message:"需要独立的输出和数据目录")}
        let destination=URL(fileURLWithPath:args[flag+1],isDirectory:true)
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        let fm=FileManager.default
        let sandbox=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let previous=sandbox.appendingPathComponent("同事间",isDirectory:true)
        let named=sandbox.appendingPathComponent(productName,isDirectory:true)
        defer{try? fm.removeItem(at:sandbox)}
        try fm.createDirectory(at:previous,withIntermediateDirectories:true)
        guard Workspace.defaultDirectory(in:sandbox)==named else{throw APIError(message:"新安装目录错误")}
        try Data().write(to:previous.appendingPathComponent("workroom.sqlite3"))
        guard Workspace.defaultDirectory(in:sandbox)==named else{throw APIError(message:"升级后应使用英文目录")}
        try fm.createDirectory(at:named,withIntermediateDirectories:true)
        try Data().write(to:named.appendingPathComponent("workroom.sqlite3"))
        guard Workspace.defaultDirectory(in:sandbox)==named else{throw APIError(message:"新版数据库选择错误")}
        await store.start()
        guard store.ready,let group=store.data.rooms.first else{throw APIError(message:store.serviceIssue)}
        guard let window=NSApp.windows.first(where:{$0.contentView != nil && $0.canBecomeKey && $0.isVisible}),
              let content=window.contentView else{throw APIError(message:"预览窗口未就绪")}
        window.setContentSize(NSSize(width:1240,height:760))
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if let selected=UserDefaults.standard.string(forKey:OfficeAppearance.preference),selected != "system" {
            let expected:NSAppearance.Name=selected=="dark" ? .darkAqua:.aqua
            guard window.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])==expected else{throw APIError(message:"窗口外观未应用")}
        }
        let picks=GroupIdentity.suggestions(index:0,excluding:[])
        guard picks.count==4,Set(picks).count==4,GroupIdentity.suggestions(index:0,excluding:[picks[0]]).allSatisfy({$0 != picks[0]}) else{throw APIError(message:"名字推荐重复")}
        let custom=GroupIdentity(name:" 自定义 Rowan ",avatar:"anime:02",roleTitle:"Editor",role:"Review group documents.")
        guard custom.validIdentity,custom.validRole,custom.payload("p")["name"]=="自定义 Rowan" else{throw APIError(message:"自定义身份无效")}
        func save(_ name:String)async throws{
            try await Task.sleep(nanoseconds:450_000_000)
            content.layoutSubtreeIfNeeded();window.displayIfNeeded()
            if name=="群聊" {
                func conversation(in view:NSView)->NSScrollView? {
                    if let scroll=view as? NSScrollView,let doc=scroll.documentView,scroll.contentSize.width>350,
                       doc.bounds.height>scroll.contentSize.height+60 {return scroll}
                    return view.subviews.lazy.compactMap{conversation(in:$0)}.first
                }
                guard let scroll=conversation(in:content),let doc=scroll.documentView else{throw APIError(message:"conversation scroll view not found")}
                let remaining=doc.isFlipped ? doc.bounds.maxY-scroll.documentVisibleRect.maxY : scroll.documentVisibleRect.minY-doc.bounds.minY
                guard remaining<=2 else {throw APIError(message:"latest group notice clipped: \(remaining) pt below viewport")}
                print("PASS latest message and its bottom inset visible (\(remaining) pt below viewport)")
            }
            guard #available(macOS 14.4, *) else{throw APIError(message:"窗口预览需要 macOS 14.4 或更新版本")}
            let windows=try await SCShareableContent.currentProcess.windows
            guard let target=windows.first(where:{$0.windowID==CGWindowID(window.windowNumber)}) else{throw APIError(message:"找不到预览窗口")}
            let filter=SCContentFilter(desktopIndependentWindow:target)
            let config=SCStreamConfiguration()
            config.showsCursor=false
            config.ignoreShadowsSingleWindow=true
            config.width=Int(target.frame.width*window.backingScaleFactor)
            config.height=Int(target.frame.height*window.backingScaleFactor)
            let screenshot=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
            let rep=NSBitmapImageRep(cgImage:screenshot)
            guard let bytes=rep.representation(using:.png,properties:[:]) else{throw APIError(message:"PNG 编码失败")}
            try bytes.write(to:destination.appendingPathComponent(name+".png"),options:.atomic)
        }
        for style in PortraitStyle.allCases {
            for index in 0..<PortraitStyle.count {
                guard Portraits.image(style.key(index)) != nil else { throw APIError(message:"missing portrait: \(style.key(index))") }
            }
        }
        if args.contains("--check-wide-library") {
            func checkLibraryWidth() throws {
                func libraryScroll(in view: NSView) -> NSScrollView? {
                    if let scroll=view as? NSScrollView, scroll.bounds.width > 400 { return scroll }
                    return view.subviews.lazy.compactMap { libraryScroll(in: $0) }.first
                }
                content.layoutSubtreeIfNeeded()
                guard let scroll=libraryScroll(in:content) else {throw APIError(message:"agent library scroll view missing")}
                let frame=scroll.convert(scroll.bounds,to:nil)
                guard abs(frame.maxX-window.frame.width)<3 else {throw APIError(message:"agent library right gap: \(window.frame.width-frame.maxX)")}
                print("PASS agent library spans to right edge at width \(window.frame.width) pt")
            }
            window.setContentSize(NSSize(width:2240,height:900))
            try await Task.sleep(for:.milliseconds(350))
            try checkLibraryWidth()
            window.toggleFullScreen(nil)
            for _ in 0..<100 where !window.styleMask.contains(.fullScreen) { try await Task.sleep(for:.milliseconds(30)) }
            try await Task.sleep(for:.milliseconds(900))
            guard window.styleMask.contains(.fullScreen) else {throw APIError(message:"failed to enter native full screen")}
            try checkLibraryWidth()
            try await save("全屏智能体")
            window.toggleFullScreen(nil)
            try await Task.sleep(for:.milliseconds(1000))
            window.setContentSize(NSSize(width:1240,height:760))
        }
        try await save("智能体")
        if args.contains("--check-group-controls") {
            // Exercise the sidebar button away from its centered label at the default test size.
            for x in [CGFloat(40),CGFloat(155)] {
                let point=NSPoint(x:x,y:window.frame.height-104)
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                        windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)
                    NSApp.postEvent(try event.unwrapForCheck("could not click New group"),atStart:false)
                }
                try await Task.sleep(for:.milliseconds(400))
                guard store.sheet?.id == Sheet.newRoom.id, window.attachedSheet != nil else { throw APIError(message:"new group sheet missing") }
                store.sheet=nil
                try await Task.sleep(for:.milliseconds(400))
            }
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLanguages = InterfaceLanguage.isEnglish ? ["en-US"] : ["zh-Hans","en-US"]
            try VNImageRequestHandler(url:destination.appendingPathComponent("智能体.png")).perform([textRequest])
            for (label, sheet) in [(L("并行上限"), Sheet.providerLimits), (L("新建配置"), Sheet.profile(nil))] {
                if sheet.id == Sheet.profile(nil).id && !store.data.providers.contains(where:{ $0.installed && $0.supported }) { continue }
                let frames = (textRequest.results ?? []).compactMap { observation -> CGRect? in
                    guard let text=observation.topCandidates(1).first,
                          let range=text.string.range(of:label,options:.caseInsensitive) else {return nil}
                    return try? text.boundingBox(for:range)?.boundingBox
                }
                guard frames.count == 1, let frame=frames.first, frame.midX > 0.65 else {
                    throw APIError(message:"Expected one visible right-aligned button: "+label)
                }
                let location = NSPoint(x:frame.midX*window.frame.width,y:frame.midY*window.frame.height)
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    let event=NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                        windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)
                    NSApp.postEvent(try event.unwrapForCheck("could not click "+label),atStart:false)
                }
                try await Task.sleep(for:.milliseconds(400))
                guard window.attachedSheet != nil, store.sheet?.id == sheet.id else { throw APIError(message:"Wrong sheet for "+label) }
                print("PASS clicked "+label+" in its library heading")
                store.sheet=nil
                try await Task.sleep(for:.milliseconds(350))
            }
        }
        store.selection = .room(group.id);try await store.refresh()
        for _ in 0..<50 where store.currentRoom?.id != group.id {try await Task.sleep(nanoseconds:50_000_000)}
        let actors=Set(store.members.map(\.id))
        let posts=store.messages.filter{actors.contains($0.sender)}
        guard !posts.isEmpty,posts.allSatisfy({$0.model?.isEmpty==false}) else{throw APIError(message:"示例消息缺少回合模型")}
        if args.contains("--check-group-controls") {
            try await checkGroupControls(window,group)
        }
        try await save("群聊")
        store.tab=1;try await save("看板")
        store.tab=2;try await save("文件")
        store.tab=3;try await save("成员")
        if args.contains("--capture-activity") {
            guard args.contains("--live") else { throw APIError(message:"live capture needs explicit --live consent") }
            let providers=["codex","claude","antigravity"]
            var profiles=[Profile]()
            for provider in providers {
                guard let model=store.members.first(where:{$0.provider==provider && !$0.actual.isEmpty})?.actual else{throw APIError(message:"示例群缺少实测模型")}
                if !store.data.profiles.contains(where:{$0.provider==provider && $0.model==model}) {
                    _=try await store.request("/api/profiles",["provider":provider,"model":model])
                    try await store.refresh()
                }
                guard let profile=store.data.profiles.first(where:{$0.provider==provider && $0.model==model}) else{throw APIError(message:"找不到模型配置")}
                profiles.append(profile)
            }
            let members=zip(profiles,[("沈禾","编辑","撰写会议日程"),("林澈","分析师","检查会议安排"),("许棠","复核员","复核交付物")]).enumerated().map{index,pair in
                ["profile":pair.0.id,"name":pair.1.0,"role_title":pair.1.1,"role_prompt":pair.1.2,"avatar":["portrait:01","anime:05","portrait:06"][index]]
            }
            let raw=try await store.request("/api/rooms",["title":"周会筹备","members":members,"lead":profiles[0].id])
            guard let id=(try JSONSerialization.jsonObject(with:raw) as? [String:Int])?["room"] else{throw APIError(message:"创建验收群失败")}
            store.selection = .room(id)
            try await store.mutate("message",["body":"大家好，下周三十点开周会。沈禾，你收到这个时间了吗？只跟大家打个招呼就好。"],in:id)
            for _ in 0..<100 where !store.messages.contains(where:{$0.sender==profiles[0].id}) || store.jobs.contains(where:{$0.status=="running"}){
                try await Task.sleep(for:.seconds(1));try await store.refresh()
            }
            guard store.tasks.isEmpty,store.messages.contains(where:{$0.sender==profiles[0].id}) else{throw APIError(message:"会议问候没有得到普通群聊回复")}
            try await store.mutate("pause",["paused":true],in:id)
            try await store.mutate("tasks",["to":profiles[0].id,"title":"整理周会议程","body":"用议程.md 交付下周三十点的会议安排，列出三项议题和每项的准备材料。"],in:id)
            try await store.mutate("tasks",["to":profiles[1].id,"title":"核对会前准备事项","body":"用清单.md 交付参会人需要提前准备的事项。"],in:id)
            try await store.mutate("pause",["paused":false],in:id)
            for _ in 0..<80 where store.members.filter({$0.activity.state=="running"}).count<2 {
                try await Task.sleep(for:.milliseconds(80));try await store.refresh()
            }
            guard store.members.filter({$0.activity.state=="running"}).count==2,store.members.contains(where:{$0.activity.state=="available"}) else{throw APIError(message:"未观察到两位并行成员与一位空闲成员")}
            try await save("成员状态")
            for _ in 0..<120 where store.tasks.contains(where:{$0.status != "review"}){
                try await Task.sleep(for:.seconds(1));try await store.refresh()
            }
            guard store.tasks.count==2,store.tasks.allSatisfy({$0.status=="review"}) else{throw APIError(message:"任务未完成实际交付")}
        }
        if let task=store.tasks.first {
            store.sheet = .task(task.id)
            store.selection = .library
            guard store.sheet==nil,store.members.isEmpty,store.messages.isEmpty else{throw APIError(message:"导航后残留前一个群的信息")}
        }
    }

    @MainActor private func checkGroupControls(_ window:NSWindow,_ group:Room) async throws {
        let settings=UserDefaults.standard
        let sidebarKey="workroom.sidebarVisible"
        let previousSidebar=settings.object(forKey:sidebarKey),previousOverview=settings.object(forKey:GroupOverview.preference)
        defer {
            settings.set(previousSidebar,forKey:sidebarKey);settings.set(previousOverview,forKey:GroupOverview.preference)
            window.setContentSize(NSSize(width:1240,height:760))
        }
        var largestOffset:CGFloat=0
        var narrowestBar=CGFloat.greatestFiniteMagnitude
        let minimumBarWidth:CGFloat = InterfaceLanguage.code(InterfaceLanguage.selected).hasPrefix("en") ? 344 : 218
        func centeredTabBar() throws -> (NSToolbar, NSView) {
            guard let bar = window.toolbar,
                  let view = bar.items.first(where: { bar.centeredItemIdentifiers.contains($0.itemIdentifier) })?.view else {
                throw APIError(message: "missing centered native toolbar item")
            }
            return (bar, view)
        }
        for width in [930,1040,1240,1440] {
            window.setContentSize(NSSize(width:width,height:760))
            for visible in [true,false] {
                settings.set(visible,forKey:sidebarKey)
                for tab in 0..<4 {
                    store.tab=tab
                    settings.set(tab.isMultiple(of:2),forKey:GroupOverview.preference)
                    try await Task.sleep(for:.milliseconds(130))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let (bar,view) = try centeredTabBar()
                    let rect=view.convert(view.bounds,to:nil)
                    guard rect.width>=minimumBarWidth else{throw APIError(message:"group tab bar too narrow: \(rect.width) pt")}
                    for other in (bar.visibleItems ?? []).compactMap(\.view) where other !== view {
                        guard !rect.intersects(other.convert(other.bounds,to:nil)) else {throw APIError(message:"group tab bar overlaps a toolbar action")}
                    }
                    let error=abs(rect.midX-window.frame.width/2)
                    guard error<=3 else{throw APIError(message:"toolbar center offset: \(error) pt at \(width), tab \(tab), sidebar \(visible)")}
                    largestOffset=max(largestOffset,error)
                    narrowestBar=min(narrowestBar,rect.width)
                }
                if width == 930 {
                    for tab in 0..<4 {
                        let (_,view) = try centeredTabBar()
                        let rect = view.convert(view.bounds, to: nil)
                        let centers = [rect.minX + 7, rect.minX + rect.width * 0.375,
                                       rect.minX + rect.width * 0.625, rect.maxX - 7]
                        let location = CGPoint(x: centers[tab], y: rect.midY)
                        for action in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            let event = NSEvent.mouseEvent(with: action, location: location, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                context: nil, eventNumber: 0, clickCount: 1, pressure: action == .leftMouseDown ? 1 : 0)
                            NSApp.postEvent(try event.unwrapForCheck("could not synthesize tab click"), atStart: false)
                        }
                        for _ in 0..<50 where store.tab != tab { try await Task.sleep(for: .milliseconds(20)) }
                        guard store.tab == tab else { throw APIError(message: "tab \(tab) did not respond at \(location)") }
                    }
                }
            }
        }
        store.tab=0
        store.sheet = .memory(group)
        try await Task.sleep(for:.milliseconds(350))
        guard window.attachedSheet != nil else{throw APIError(message:"memory sheet failed to open")}
        store.sheet=nil
        let profile=try store.data.profiles.first.unwrapForCheck("no profile")
        let payload:[String:Any]=["title":"Delete QA", "members":[["profile":profile.id,"name":"June","role_title":"Editor","role_prompt":"Review files.","avatar":"anime:01"]]]
        struct Created:Decodable {let room:Int}
        let id=try JSONDecoder().decode(Created.self,from:try await store.request("/api/rooms",payload)).room
        store.selection = .room(id)
        for _ in 0..<100 where store.currentRoom?.id != id {try await Task.sleep(for:.milliseconds(20))}
        _=try await store.request("/api/preferences/provider-limits",[profile.provider:3])
        try await store.refresh()
        guard store.data.providerLimits[profile.provider]==3 else{throw APIError(message:"failed to persist provider capacity")}
        try await store.mutate("files",["name":"sample.txt","content":"remove"],in:id)
        try await checkBoardColumns(window)
        try await checkFileDeletion(window,room:id)
        try await store.disband(try store.currentRoom.unwrapForCheck("missing room"))
        let archived=try store.currentRoom.unwrapForCheck("missing archive")
        guard archived.isClosed else{throw APIError(message:"archive state not updated")}
        store.deleteTarget=archived
        try await Task.sleep(for:.milliseconds(250))
        func findButton(_ title:String,in view:NSView?) -> NSButton? {
            guard let view else{return nil}
            if let button=view as? NSButton,button.title==title{return button}
            return view.subviews.lazy.compactMap{findButton(title,in:$0)}.first
        }
        guard let cancel=findButton(L("取消"),in:window.attachedSheet?.contentView) ??
                window.attachedSheet?.contentView.flatMap({findButton("Cancel",in:$0) ?? findButton("取消",in:$0)}) else{throw APIError(message:"missing cancel button in deletion confirmation")}
        cancel.performClick(nil)
        try await Task.sleep(for:.milliseconds(300))
        guard store.currentRoom?.id==id,store.deleteTarget==nil else{throw APIError(message:"cancelled deletion changed room")}
        store.deleteTarget=archived
        try await Task.sleep(for:.milliseconds(250))
        guard let confirm=findButton(L("永久删除"),in:window.attachedSheet?.contentView) else{throw APIError(message:"missing destructive button in confirmation")}
        confirm.performClick(nil)
        for _ in 0..<200 where store.data.rooms.contains(where:{$0.id==id}) {try await Task.sleep(for:.milliseconds(25))}
        guard store.roomID==nil,!store.data.rooms.contains(where:{$0.id==id}),!FileManager.default.fileExists(atPath:store.directory.appendingPathComponent("rooms/\(id)").path) else {throw APIError(message:"deleted room still present")}
        if let files=archived.files_directory, FileManager.default.fileExists(atPath:files) {throw APIError(message:"deleted group file directory still present")}
        store.selection = .room(group.id)
        for _ in 0..<100 where store.currentRoom?.id != group.id {try await Task.sleep(for:.milliseconds(20))}
        print("PASS four widths × four tabs × sidebar shown/hidden; minimum tab bar width \(narrowestBar) pt, max center offset \(largestOffset) pt. Memory sheet, capacity edit, archive, cancel and permanent deletion passed.")
    }
    @MainActor private func checkBoardColumns(_ window:NSWindow) async throws {
        guard let room = store.currentRoom else { throw APIError(message:"missing board fixture") }
        let original = store.data.tasks
        defer { store.data.tasks = original; window.setContentSize(NSSize(width:1240,height:760)) }
        store.tab = 1
        func innerScrolls(in view:NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView, scroll.superview?.enclosingScrollView != nil { return [scroll] }
            return view.subviews.flatMap { innerScrolls(in:$0) }
        }
        for statuses in [["done"], Array(repeating:"done",count:24) + ["cancelled"]] {
            // This is a layout fixture. No jobs are enqueued for these cards.
            store.data.tasks = statuses.enumerated().map { index, status in
                WorkTask(id:1000+index, room:room.id, parent:nil, owner:store.members.first?.id ?? "",
                         title:"交付复核 / Delivery review", status:status, assignment:nil)
            }
            for width in [930, 1640] {
                window.setContentSize(NSSize(width:width,height:800))
                try await Task.sleep(for:.milliseconds(260))
                guard let content=window.contentView else { throw APIError(message:"missing window") }
                content.layoutSubtreeIfNeeded()
                let scrolls = innerScrolls(in:content).sorted { $0.convert($0.bounds,to:nil).minX < $1.convert($1.bounds,to:nil).minX }
                let frames = scrolls.map { $0.convert($0.bounds,to:nil) }
                let expected = statuses.contains("cancelled") ? 5 : 4
                guard frames.count == expected, let reference=frames.first, reference.height > 380, reference.width >= 165,
                      frames.allSatisfy({abs($0.width-reference.width) <= 1 && abs($0.height-reference.height) <= 1 && abs($0.minY-reference.minY) <= 1}) else {
                    throw APIError(message:"Unequal board columns at \(width): \(frames)")
                }
                if statuses.count > 4 {
                    guard let doc=scrolls[3].documentView, doc.bounds.height > scrolls[3].contentSize.height else { throw APIError(message:"long column did not scroll independently") }
                }
                print("PASS \(expected) equal board columns at \(width) pt: \(reference.size)")
            }
        }
    }
    @MainActor private func checkFileDeletion(_ window:NSWindow,room:Int) async throws {
        let doc=try store.documents.first.unwrapForCheck("missing sample file")
        guard store.messages.contains(where:{$0.refs.contains(doc.id)}),store.index.files[doc.id] != nil else {throw APIError(message:"shared file was not attached to the chat")}
        store.tab=2
        try await Task.sleep(for:.milliseconds(250))
        func table(in view:NSView?) -> NSScrollView? {
            guard let view else{return nil}
            if let scroll=view as? NSScrollView,scroll.contentSize.width>450,scroll.documentView != nil{return scroll}
            return view.subviews.lazy.compactMap{table(in:$0)}.first
        }
        func button(_ titles:Set<String>,in view:NSView?) -> NSButton? {
            guard let view else{return nil}
            if let button=view as? NSButton,titles.contains(button.title){return button}
            return view.subviews.lazy.compactMap{button(titles,in:$0)}.first
        }
        for width in [930,1640] {
            window.setContentSize(NSSize(width:width,height:900))
            try await Task.sleep(for:.milliseconds(180))
            let scroll = try table(in:window.contentView).unwrapForCheck("missing one-file table")
            let inset = window.contentLayoutRect.maxY - scroll.convert(scroll.bounds,to:nil).maxY
            guard inset >= 45, inset < 140 else { throw APIError(message:"group header and file column headings used \(inset) pt at width \(width)") }
            print("PASS first file starts \(inset) pt below content top at width \(width)")
        }
        for confirm in [false,true] {
            let scroll=try table(in:window.contentView).unwrapForCheck("missing files table")
            let clip=scroll.contentView
            let y=clip.isFlipped ? clip.bounds.minY+19 : clip.bounds.maxY-19
            let location=clip.convert(CGPoint(x:clip.bounds.maxX-36,y:y),to:nil)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)
                NSApp.postEvent(try event.unwrapForCheck("could not click file row"),atStart:false)
            }
            for _ in 0..<40 where window.attachedSheet == nil {try await Task.sleep(for:.milliseconds(25))}
            let titles:Set<String>=confirm ? [L("删除此版本")] : [L("取消"),"Cancel","取消"]
            let action=try button(titles,in:window.attachedSheet?.contentView).unwrapForCheck("file row did not open the expected confirmation")
            action.performClick(nil)
            for _ in 0..<50 where window.attachedSheet != nil {try await Task.sleep(for:.milliseconds(25))}
            if confirm {
                for _ in 0..<80 where store.index.files[doc.id] != nil {try await Task.sleep(for:.milliseconds(25))}
            } else if store.index.files[doc.id] == nil || !FileManager.default.fileExists(atPath:doc.path) {
                throw APIError(message:"cancelling file deletion removed its version")
            }
        }
        store.tab=0
        guard store.index.files[doc.id] == nil,!store.messages.contains(where:{$0.refs.contains(doc.id)}),
              !FileManager.default.fileExists(atPath:doc.path) else {throw APIError(message:"deleted file still available from group chat")}
        do {
            _=try await store.request("/api/rooms/\(room)/files/\(doc.id)")
        } catch {
            print("PASS native Files row, cancel and confirm; attachment removed from chat, disk and API.")
            return
        }
        throw APIError(message:"deleted file still downloadable")
    }
}

private extension Optional {
    func unwrapForCheck(_ issue:String)throws->Wrapped {
        guard let value=self else{throw APIError(message:issue)}
        return value
    }
}
