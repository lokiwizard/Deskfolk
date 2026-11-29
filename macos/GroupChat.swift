import SwiftUI
import AppKit

struct RoomView: View {
    @EnvironmentObject private var store: Workspace
    let room: Room
    let canDock: Bool
    @Binding var overviewOpen: Bool
    @State private var overviewPopover = false
    @State private var fullHistory = false
    @State private var finding = false
    @State private var showDirectory = false

    private var showsInspector: Bool { canDock && overviewOpen && store.tab == 0 }
    private var activeCount: Int { store.tasks.filter { ["running", "waiting"].contains($0.status) }.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GroupFace(room: room, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(room.title).officeFont(.title2, weight: .semibold).lineLimit(1).help(room.title)
                    HStack(spacing: 6) {
                        if store.currentRoom != nil {
                        Text(store.members.count == 1 ? L("1 位成员") : LF("%ld 位成员", store.members.count))
                        if activeCount > 0 {
                            Text("·")
                            Text(activeCount == 1 ? L("1 项任务进行中") : LF("%ld 项任务进行中", activeCount)).monospacedDigit()
                        }
                        if room.isClosed || room.paused == 1 {
                            Text("·")
                            if room.isClosed { Text(L("已解散")) }
                            else {
                                Label(L("新工作已暂停"), systemImage:"pause.circle")
                                    .help(L("正在执行的工作会继续。排队的消息和任务将在恢复后开始处理。"))
                                Button(L("恢复")) { setQueuePaused(false) }.buttonStyle(.link)
                            }
                        }
                        Text("·")
                        }
                        directoryButton
                    }.officeFont(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !room.isClosed {
                    Group {
                        switch store.tab {
                        case 2:
                            Button { shareGroupFiles(store) } label: { Label(L("共享文件…"), systemImage:"paperclip") }
                        case 3:
                            Button { store.sheet = .invite } label: { Label(L("邀请智能体"), systemImage:"person.badge.plus") }
                        default:
                            Button { store.sheet = .newTask } label: { Label(L("新建任务"), systemImage:"plus") }
                                .help(L("新建任务")+" (⌥⌘N)")
                        }
                    }.labelStyle(.titleAndIcon).buttonStyle(.bordered).controlSize(.regular)
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if store.currentRoom?.id != room.id {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { switch store.tab {
            case 1: BoardView()
            case 2: DocumentsView()
            case 3: MembersView()
            default:
                HStack(spacing: 0) {
                    ChatView(room: room.id, fullHistory: $fullHistory, finding: $finding, showsTaskSummary: !showsInspector).id(room.id)
                        .frame(maxWidth: .infinity)
                    if showsInspector { Divider(); GroupOverview() }
                }
            }
            }
        }
        .toolbar {
            if #available(macOS 26, *) { navigationTabs.sharedBackgroundVisibility(.hidden) }
            else { navigationTabs }
            ToolbarItemGroup(placement: .primaryAction) {
                if store.tab==0 {
                    Button { finding.toggle() } label: { Label(L("查找群内消息"),systemImage:"magnifyingglass") }
                        .keyboardShortcut("f",modifiers:.command).help(L("查找群内消息")+" (⌘F)")
                }
                Menu {
                    if !room.isClosed {
                        if store.tab != 3 {
                            Button { store.sheet = .invite } label: { Label(L("邀请智能体"),systemImage:"person.badge.plus") }
                        }
                        if store.tab == 2 || store.tab == 3 {
                            Button { store.sheet = .newTask } label: { Label(L("新建任务"),systemImage:"checklist") }
                        }
                        Divider()
                    }
                    if store.tab == 0 {
                        Toggle(L("显示完整记录"), isOn: $fullHistory)
                        Divider()
                    }
                    if !room.isClosed {
                        Button { setQueuePaused(room.paused == 0) } label: {
                            Label(room.paused == 1 ? L("恢复领取新工作") : L("暂停领取新工作"),
                                  systemImage: room.paused == 1 ? "play.circle" : "pause.circle")
                        }.help(L("正在执行的工作会继续。排队的消息和任务将在恢复后开始处理。"))
                    }
                    Button(L("在访达中打开项目目录")) { store.openDirectory(room.cwd) }
                    Button(L("群记忆与存储…")) { store.sheet = .memory(room) }
                    if !room.isClosed {
                        Button(L("更换群工作目录…")) { store.changeDirectory(room) }
                        Divider()
                        Button(L("解散群聊…"), role: .destructive) { store.disbandRoom = room }
                    } else {
                        Divider()
                        Button(L("永久删除工作群…"),role:.destructive){store.deleteTarget=room}
                    }
                } label: { Label(L("群选项"), systemImage: "ellipsis") }.help(L("群选项"))
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    if canDock && store.tab == 0 { overviewOpen.toggle() } else { overviewPopover.toggle() }
                } label: { Label(L("项目概览"), systemImage: "sidebar.right") }
                .help(L("项目概览"))
                .accessibilityAddTraits(showsInspector || overviewPopover ? [.isSelected] : [])
                .popover(isPresented: $overviewPopover) { GroupOverview().frame(height: 440) }
            }
        }
        .onChange(of: room.id) { _, _ in
            overviewPopover = false
            fullHistory = false
            finding = false
            showDirectory = false
        }
        .onChange(of: store.tab) { _, _ in overviewPopover = false; finding = false }
        .onChange(of: store.sheet?.id) { _, sheet in if sheet != nil { overviewPopover = false } }
    }

    private var navigationTabs: some ToolbarContent {
        ToolbarItem(placement: .principal) { RoomTabPicker(selection: $store.tab).fixedSize() }
    }

    private func setQueuePaused(_ paused: Bool) {
        store.perform { try await store.mutate("pause", ["paused": paused], in: room.id) }
    }

    private var directoryButton: some View {
        Button { showDirectory = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                Text(URL(fileURLWithPath: room.cwd).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .buttonStyle(.plain).help(room.cwd).accessibilityLabel(L("群工作目录"))
        .popover(isPresented: $showDirectory) {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("群工作目录"), systemImage: "folder").officeFont(.headline)
                Text(room.cwd).officeFont(size: 12, design: .monospaced).textSelection(.enabled)
                HStack {
                    Button(L("在访达中打开")) { showDirectory = false; store.openDirectory(room.cwd) }
                    if !room.isClosed { Button(L("更换目录…")) { showDirectory = false; store.changeDirectory(room) } }
                }
                Divider()
                Button(L("群记忆与存储…")) { showDirectory=false;store.sheet = .memory(room) }.buttonStyle(.link)
            }.padding(16).frame(width: 355, alignment: .leading)
        }
    }
}
private struct RoomTabPicker: NSViewRepresentable {
    @Binding var selection: Int
    private let items = [("群聊","bubble.left.and.bubble.right"), ("看板","rectangle.split.3x1"),
                         ("文件","folder"), ("成员","person.2")]

    final class Tab: NSButton {
        var selected = false { didSet { if oldValue != selected { needsDisplay = true } } }
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard selected else { return }
            NSColor(Office.accent).setFill()
            let y = isFlipped ? bounds.maxY - 3 : bounds.minY + 1
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 15, y: y, width: 30, height: 2),
                         xRadius: 1, yRadius: 1).fill()
        }
        override func keyDown(with event: NSEvent) {
            if [123,124].contains(event.keyCode), event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty,
               let siblings = (superview as? NSStackView)?.arrangedSubviews,
               let next = siblings[min(max(0, tag + (event.keyCode == 124 ? 1 : -1)), siblings.count - 1)] as? Tab {
                window?.makeFirstResponder(next)
                next.performClick(nil)
            } else { super.keyDown(with: event) }
        }
    }

    final class Coordinator: NSObject {
        var selection: Binding<Int>
        init(_ selection: Binding<Int>) { self.selection = selection }
        @objc func select(_ sender: NSButton) { selection.wrappedValue = sender.tag }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selection) }

    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.distribution = .fillEqually
        stack.setAccessibilityLabel(L("群内视图"))
        for (index, item) in items.enumerated() {
            let button = Tab(title:L(item.0), target:context.coordinator, action:#selector(Coordinator.select(_:)))
            button.tag = index
            button.isBordered = false
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.image = NSImage(systemSymbolName:item.1, accessibilityDescription:nil)?
                .withSymbolConfiguration(.init(pointSize:13,weight:.regular))
            button.setAccessibilityRole(.radioButton)
            button.setAccessibilityLabel(button.title)
            button.setAccessibilityIdentifier("room-tab-" + String(index))
            stack.addArrangedSubview(button)
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        }
        return stack
    }

    func updateNSView(_ stack: NSStackView, context: Context) {
        context.coordinator.selection = $selection
        let settings = context.environment.interfaceTypography
        let buttons = stack.arrangedSubviews.compactMap { $0 as? Tab }
        let font = settings.native(13)
        for button in buttons {
            button.selected = button.tag == selection
            button.font = button.selected ? NSFontManager.shared.convert(font, toHaveTrait:.boldFontMask) : font
            button.contentTintColor = button.selected ? NSColor(Office.accent) : .secondaryLabelColor
            button.setAccessibilityValue(button.selected ? 1 : 0)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSStackView, context: Context) -> CGSize? {
        let font = context.environment.interfaceTypography.native(13)
        let widest = items.map { (L($0.0) as NSString).size(withAttributes:[.font:font]).width }.max() ?? 0
        return CGSize(width: CGFloat(items.count) * max(82, ceil(widest) + 40), height:32)
    }
}

struct RoomMemoryView: View {
    @EnvironmentObject private var store: Workspace
    @Environment(\.dismiss) private var dismiss
    let room: Room

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(L("群记忆与存储")).officeFont(.title2, weight: .semibold)
            HStack {Text(room.title).officeFont(.headline);Spacer();Text(LF("群编号 %ld",room.id)).officeFont(.caption).monospacedDigit().foregroundStyle(.secondary)}
            location(L("群记录数据库"),store.directory.appendingPathComponent("workroom.sqlite3"),
                     L("按群编号保存消息、任务、成员职责和会话编号。"),symbol:"externaldrive")
            if let path=room.files_directory {
                location(L("本群附件"),URL(fileURLWithPath:path),
                         L("本群交付文件按版本单独保存。"),symbol:"paperclip")
            }
            location(L("群工作目录"),URL(fileURLWithPath:room.cwd),
                     L("智能体在这里读取项目文件。"),symbol:"folder")
            Divider()
            Text(L("每次执行会读取本群近期消息、任务和交接文件。原生会话由对应 CLI 管理，Deskfolk 用会话编号续接。"))
                .officeFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack { Spacer();Button(L("关闭")){dismiss()}.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width:520)
    }

    private func location(_ title:String,_ url:URL,_ detail:String,symbol:String)->some View {
        VStack(alignment:.leading,spacing:4){
            HStack {
                Label(title,systemImage:symbol).officeFont(.callout, weight: .semibold)
                Spacer()
                if FileManager.default.fileExists(atPath:url.path) {
                    Button(L("在访达中显示")){NSWorkspace.shared.activateFileViewerSelecting([url])}.buttonStyle(.link).officeFont(.caption)
                }
            }
            Text(url.path).officeFont(.caption,design:.monospaced).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Text(detail).officeFont(.caption).foregroundStyle(.secondary)
        }
    }
}
struct ChatView:View {
    @EnvironmentObject var store:Workspace
    let room:Int;@Binding var fullHistory:Bool;@Binding var finding:Bool;let showsTaskSummary:Bool
    @State private var historyPeriod: HistoryPeriod?
    private var browsingHistory: Bool { historyPeriod != nil }
    @State private var inputFocusRequest = 0
    @State private var highlighted:Int?
    @State private var loadingLater=false
    @State private var showTask=false
    @State private var loadingEarlier=false
    @State private var atBottom=true
    @State private var initialScroll=true
    @State private var showActive=false
    var body:some View {
        VStack(spacing:0){
            if finding { ChatFind(room:room,fullHistory:fullHistory) { finding=false }; Divider() }
            if !browsingHistory,showsTaskSummary,let primary=store.tasks.first(where:{$0.parent==nil}){
                VStack(alignment:.leading,spacing:6){
                    HStack(spacing:7){
                        Button{showTask.toggle()}label:{HStack(spacing:7){Image(systemName:showTask ? "chevron.down":"chevron.right").font(.caption2);Image(systemName:"checklist");Text(primary.title).fontWeight(.medium).lineLimit(1)}}.buttonStyle(.plain)
                        Spacer();let delivered=store.tasks.filter{["review","done"].contains($0.status)}.count
                        Button{store.tab=1}label:{Text(LF("%ld/%ld 已交付",delivered,store.tasks.count)).monospacedDigit()}.buttonStyle(.plain).foregroundStyle(.secondary)
                    }.officeFont(.callout)
                    if showTask, let body = primary.assignment {
                        Text(store.readable(body)).officeFont(.callout).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                        Button(L("查看任务")) { store.sheet = .task(primary.id) }.buttonStyle(.link).officeFont(.callout)
                    }
                }.padding(.horizontal,18).padding(.vertical,7).background(Office.sidebar)
                Divider()
            }
            if let historyPeriod {
                ChatHistory(room: room, period: historyPeriod,
                            fullHistory: fullHistory, close: returnToLatest)
            } else { conversation }
            let active=store.jobs.filter{["running","stopping"].contains($0.status)}
            if active.count>1 {
                HStack {ProgressView().controlSize(.mini)
                    Button(LF("%ld 项执行中",active.count)){showActive.toggle()}.buttonStyle(.link)
                        .popover(isPresented:$showActive){ActiveJobList(jobs:active)}
                    Spacer()
                }.officeFont(.callout).padding(.horizontal,22).padding(.vertical,5).onDisappear{showActive=false}
            } else if let job=active.first{
                HStack(spacing:7){ProgressView().controlSize(.mini);Text(store.name(job.agent)+" · "+systemText(job.detail)).officeFont(.caption).foregroundStyle(.secondary);Spacer()
                    if let target=store.stopTarget(for:job){StopWorkButton(target:target,memberName:store.name(job.agent)).officeFont(.callout)}
                }.padding(.horizontal,22).padding(.vertical,5)
            }
            if store.data.room?.isClosed == true {
                Divider()
                HStack {
                    Label(L("群聊已解散，历史记录可查阅"), systemImage: "archivebox")
                    historyCalendar
                }.officeFont(.callout).foregroundStyle(.secondary).padding(12)
            }
            else { ChatComposer(room:room, buffer:store.draft(in:room), focusRequest:inputFocusRequest, historyCalendar: historyCalendar, didSend: { if browsingHistory { returnToLatest() } }) }
        }
        .onChange(of:store.focusedMessage) { _, id in if id != nil { historyPeriod = nil } }
        .onChange(of:finding) { _,shown in if shown { historyPeriod = nil } else {if store.focusedMessage != nil {store.focusedMessage=nil};inputFocusRequest += 1} }
        .onChange(of:store.focusedMessage.flatMap { id in store.messages.first(where:{$0.id==id && $0.superseded==true})?.id },initial:true) { _,hidden in
            if hidden != nil {fullHistory=true}
        }
        .task(id:highlighted) { if highlighted != nil { do {try await Task.sleep(for:.milliseconds(1350));highlighted=nil} catch {} } }
    }
    private var historyCalendar: HistoryCalendarButton {
        HistoryCalendarButton(room: room, fullHistory: fullHistory, selection: historyPeriod,
                              archived: store.currentRoom?.isClosed == true) { period in
            finding = false
            store.focusedMessage = nil
            historyPeriod = period
        }
    }

    private func returnToLatest() {
        initialScroll = true
        atBottom = true
        historyPeriod = nil
        if store.data.nextMessage != nil { store.perform { try await store.latest(in: room) } }
    }

    @ViewBuilder private var conversation: some View {
        let rows = fullHistory ? store.messages : store.index.compactPosts
        if rows.isEmpty && store.data.previousMessage == nil {
            EmptyViewState(icon:"bubble.left.and.bubble.right",title:L("发一条消息，开始群聊"))
        } else { ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing:0) {
                LazyVStack(alignment:.leading, spacing:18) {
                    if store.data.previousMessage != nil {
                        Button(L("载入更早的消息")) {
                            guard !loadingEarlier else { return }
                            let anchor=rows.first?.id
                            loadingEarlier=true
                            store.perform {
                                defer { loadingEarlier=false }
                                try await store.loadEarlier(in:room)
                                await Task.yield()
                                if let anchor,store.currentRoom?.id==room { proxy.scrollTo(anchor,anchor:.top) }
                            }
                        }.buttonStyle(.borderless).disabled(loadingEarlier).frame(maxWidth:.infinity)
                    }
                    ForEach(Array(rows.enumerated()),id: \.element.id) { index,post in
                        VStack(alignment:.leading,spacing:12) {
                            if index==0 || !Calendar.current.isDate(Date(timeIntervalSince1970:post.created),inSameDayAs:Date(timeIntervalSince1970:rows[index-1].created)) {
                                Text(Date(timeIntervalSince1970:post.created),format:.dateTime.year().month().day()).officeFont(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                            }
                            PostRow(m:post,fullHistory:fullHistory)
                        }.padding(.vertical,2).background(highlighted==post.id ? Office.accent.opacity(0.11):Color.clear,in:RoundedRectangle(cornerRadius:7)).id(post.id)
                    }
                    if store.data.nextMessage != nil {
                        Button(L("载入后续消息")) { loadingLater=true;store.perform { defer { loadingLater=false };try await store.loadLater(in:room) } }
                            .buttonStyle(.borderless).disabled(loadingLater).frame(maxWidth:.infinity)
                    }
                }.padding(.horizontal,22).padding(.vertical,17)
                Group {
                    if #available(macOS 15, *) { Color.clear }
                    else {
                        GeometryReader { geo in
                            Color.clear.preference(key: ChatBottom.self, value: geo.frame(in:.named("chatViewport")).maxY)
                        }
                    }
                }.frame(height:1).id(ChatEnd.bottom)
                }
            }
            .chatScrollAnchors(following:atBottom && store.data.nextMessage==nil && store.focusedMessage==nil)
            .modifier(ChatViewport(atBottom: $atBottom))
            .overlay(alignment:.bottomTrailing) {
                if (!atBottom || store.data.nextMessage != nil), !rows.isEmpty { Button {
                    if store.data.nextMessage != nil { store.perform { try await store.latest(in:room); await Task.yield(); if store.currentRoom?.id==room {proxy.scrollTo(ChatEnd.bottom,anchor:.bottom)} } }
                    else {proxy.scrollTo(ChatEnd.bottom,anchor:.bottom)}
                } label: { Image(systemName:"arrow.down") }
                    .buttonStyle(.bordered).help(L("回到最新消息")).accessibilityLabel(L("回到最新消息")).padding(10) }
            }
            .task(id:rows.last?.id) {
                let follow=initialScroll || atBottom
                initialScroll=false
                await Task.yield()
                if follow,!Task.isCancelled,store.data.nextMessage==nil,store.focusedMessage==nil {proxy.scrollTo(ChatEnd.bottom,anchor:.bottom)}
            }
            .task(id: store.focusedMessage.flatMap { id in rows.contains(where:{$0.id==id}) ? id : nil }) {
                if let id=store.focusedMessage,rows.contains(where:{$0.id==id}) {
                    await Task.yield();guard !Task.isCancelled else{return};proxy.scrollTo(id,anchor:.center);highlighted=id;store.focusedMessage=nil
                }
            }
        }}
    }
}
private enum ChatEnd: Hashable { case bottom }

private extension View {
    @ViewBuilder func chatScrollAnchors(following:Bool)->some View {
        if #available(macOS 15,*) {
            self.defaultScrollAnchor(.bottom,for:.initialOffset)
                .defaultScrollAnchor(following ? .bottom:nil,for:.sizeChanges)
                .defaultScrollAnchor(.top,for:.alignment)
        } else { self }
    }
}

private struct ChatViewport: ViewModifier {
    @Binding var atBottom: Bool
    @State private var height: CGFloat = 0

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY <= 72
            } action: { _, nearBottom in
                atBottom = nearBottom
            }
        } else {
            content.coordinateSpace(name: "chatViewport")
                .overlay { GeometryReader { geo in Color.clear.preference(key: ChatHeight.self, value: geo.size.height) }.allowsHitTesting(false) }
                .onPreferenceChange(ChatHeight.self) { height = $0 }
                .onPreferenceChange(ChatBottom.self) { bottom in
                    if height > 0 { atBottom = bottom <= height + 72 }
                }
        }
    }
}

private struct ChatBottom:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat){value=nextValue()}
}
private struct ChatHeight:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat){value=nextValue()}
}
private struct ChatComposer:View {
    @EnvironmentObject var store:Workspace
    let room:Int
    @ObservedObject var buffer:ComposerDraft
    let focusRequest: Int
    let historyCalendar: HistoryCalendarButton
    let didSend: () -> Void
    @StateObject private var input = ChatInput()
    private var canSend:Bool { !buffer.sending && !buffer.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    var body:some View {
                VStack(alignment:.leading,spacing:7){
                    Text(buffer.text.isEmpty ? " " : buffer.text).officeFont(size:14).lineLimit(6)
                        .padding(.horizontal,5).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,minHeight:43,alignment:.topLeading).hidden().accessibilityHidden(true)
                        .overlay(alignment:.topLeading){
                            RoleEditor(text: $buffer.text, label: L("写消息…"), hint: L("写消息…"),
                                       chatInput: input, mentionMembers: store.members, submit: send)
                        }
                    let matches = input.matches(in: store.members)
                    if !matches.isEmpty {
                        ChatMentionList(members: matches, highlighted: input.highlighted(in: matches)?.id) {
                            input.insertMention($0.name)
                        }
                    }
                    HStack(spacing:6){
                        Button{shareGroupFiles(store)}label:{ActionGlyph(symbol:"paperclip")}
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help(L("共享文件到群聊…")).accessibilityLabel(L("共享文件到群聊…"))
                        Button { input.toggleMembers() } label: { ActionGlyph(symbol:"at") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(store.members.isEmpty)
                            .accessibilityLabel(L("提及成员")).help(L("提及成员"))
                        historyCalendar
                        Divider().frame(height:13)
                        Menu{Button(L("自动分派")){buffer.recipient=""};Button(L("全群（仅留言）")){buffer.recipient="note"};Divider();ForEach(store.members){m in Button(m.nameAndModel){buffer.recipient=m.id}}}label:{Text(buffer.recipient.isEmpty ? L("自动分派"):buffer.recipient=="note" ? L("全群 · 仅留言"):L("发给 ")+store.name(buffer.recipient)).officeFont(.callout)}
                            .menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary).accessibilityLabel(L("选择收件人"))
                        Spacer()
                        Button(action:send){Label(L("发送"),systemImage:"paperplane").labelStyle(.titleAndIcon)}
                            .buttonStyle(.borderedProminent).controlSize(.regular).disabled(!canSend)
                            .keyboardShortcut(.return,modifiers:.command).help(L("回车发送，Shift + 回车换行"))
                    }
                    .background(ChatActionCursor(lastMessage: store.messages.last?.id,
                                                 busy: store.jobs.contains { $0.status == "running" || $0.status == "stopping" }))
                }.padding(.horizontal,15).padding(.vertical,12).background(Office.composer,in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(input.focused ? Office.accent:Office.controlBorder,lineWidth:input.focused ? 1.2:0.8).allowsHitTesting(false)).padding(.horizontal,18).padding(.top,6).padding(.bottom,14)
                    .onChange(of: focusRequest) { _, _ in input.focus() }
    }
    private func send(){
        let text=buffer.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,!buffer.sending,RoleTextView.canSubmit else{return}
        let original=buffer.text
        buffer.sending=true;let recipient=buffer.recipient
        store.focusedMessage=nil
        store.perform {
            defer {buffer.sending=false}
            _=try await store.request("/api/rooms/\(room)/message",["to":recipient=="note" ? "":recipient,"post_only":recipient=="note","body":text])
            if buffer.text==original && buffer.recipient==recipient && input.editor?.hasMarkedText() != true {buffer.text=""}
            if store.currentRoom?.id==room,store.data.nextMessage != nil {try await store.latest(in:room)}
            try await store.refresh()
            if store.currentRoom?.id == room { didSend() }
        }
    }
}
struct PostRow:View {
    @EnvironmentObject var store:Workspace
    let m:Post;let fullHistory:Bool
    @Environment(\.colorSchemeContrast) private var contrast
    private var hasChatFormatting: Bool {
        m.sender != "user" && m.sender != "system" && !["accept", "upload", "error"].contains(m.kind)
    }
    private var displayedBody: AttributedString {
        if m.sender == "system" || m.kind == "accept" || m.kind == "upload" { return AttributedString(systemText(m.body)) }
        let text = store.readable(m.body)
        return hasChatFormatting ? ChatMessageText.render(text) : AttributedString(text)
    }
    var body:some View {
        if m.sender=="system" && m.kind=="mention_notice" {
            Label(LF("%@ 提到了你",m.body),systemImage:"bell.badge").officeFont(.callout, weight: .medium).foregroundStyle(Office.accent)
                .frame(maxWidth:.infinity).accessibilityLabel(L("系统通知")+" · "+LF("%@ 提到了你",m.body))
        }else if m.sender=="system" && m.kind=="notice" {
            Text(systemText(m.body)).officeFont(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)
        }else{
            let member=store.index.members[m.sender]
            let former=store.index.formerMembers[m.sender]
            let task=m.task.flatMap { store.index.tasks[$0] }
            let mine=m.sender=="user"
            HStack(alignment:.top,spacing:10){
                if mine{Spacer(minLength:36)}else{MemberIcon(provider:member?.provider ?? former?.provider ?? m.sender,avatar:member?.avatar ?? former?.avatar,size:36)}
                VStack(alignment:mine ? .trailing:.leading,spacing:6){
                    HStack(spacing:6){
                        Text(m.author_name.flatMap{$0.isEmpty ? nil:$0} ?? store.name(m.sender)).officeFont(size:13,weight:.semibold).foregroundStyle(.primary)
                        if member != nil || m.model?.isEmpty==false{
                            let role=m.role_title.flatMap{$0.isEmpty ? nil:$0} ?? L("角色未记录")
                            Text(role).officeFont(size:11.5,weight:.medium).foregroundStyle(.secondary).lineLimit(1).help(role)
                            let model=m.model.flatMap{$0.isEmpty ? nil:$0} ?? L("模型未记录")
                            Text(model).officeFont(size:10.5,design:.monospaced).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model)
                        }
                        if m.mentions.isEmpty && !m.recipient.isEmpty{Image(systemName:"arrow.right").font(.system(size:9));Text(store.name(m.recipient)).officeFont(size:12).lineLimit(1)}
                        if m.kind=="ask" || m.kind=="reply"{Text(m.kind=="ask" ? L("提问"):L("答复")).officeFont(size:10.5,weight:.medium).foregroundStyle(Office.accent)}
                        Text(Date(timeIntervalSince1970:m.created),style:.time).officeFont(size:10.5).monospacedDigit().foregroundStyle(.secondary)
                    }.foregroundStyle(.secondary)
                    bubble(task:task, mine:mine)
                    ForEach(m.refs,id:\.self){id in if let f=store.index.files[id]{
                        Button{store.preview(f)}label:{FileTile(doc:f)}.buttonStyle(.plain).background(ChatActionCursor())
                    }}
                }.frame(maxWidth:680,alignment:mine ? .trailing:.leading)
                if mine{MemberIcon(provider:"user",avatar:store.data.human?.avatar,size:36)}else{Spacer(minLength:36)}
            }.frame(maxWidth:.infinity,alignment:.leading).contextMenu{
                if let task{Button(L("查看任务")){store.sheet = .task(task.id)}}
                Button(L("复制消息")){NSPasteboard.general.clearContents();NSPasteboard.general.setString(String(displayedBody.characters),forType:.string)}
            }
        }
    }
    private func bubble(task: WorkTask?, mine: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: mine ? 12 : 4, bottomLeadingRadius: 12,
                                           bottomTrailingRadius: 12, topTrailingRadius: mine ? 4 : 12, style: .continuous)
        let fill = mine ? Office.outgoingBubble : (store.index.bubbleColors[m.sender] ?? Office.lane)
        return VStack(alignment: .leading, spacing: 6) {
            if !m.mentions.isEmpty {
                Text(m.mentions.map { "@"+store.name($0) }.joined(separator:"  "))
                    .officeFont(.callout, weight:.semibold).foregroundStyle(Office.accent)
            }
            if let question=m.question_body, let sender=m.question_sender {
                HStack(spacing:8) {
                    Capsule().fill(.secondary.opacity(0.55)).frame(width:2)
                    Text(store.name(sender)+"  "+(sender == "user" || sender == "system" ? store.readable(question) : ChatMessageText.plain(store.readable(question)))).officeFont(.callout)
                        .foregroundStyle(.secondary).lineLimit(2)
                }.fixedSize(horizontal:false, vertical:true)
            }
            if m.kind == "assign", let task {
                Button { store.sheet = .task(task.id) } label: {
                    HStack(spacing:8) {
                        Image(systemName:"checklist")
                        VStack(alignment:.leading,spacing:3) {
                            Text(task.title).officeFont(.callout,weight:.semibold).lineLimit(2)
                            Text(L("指派任务 · ")+store.activity(for:task).label).officeFont(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).background(ChatActionCursor())
            }
            if m.kind != "assign" || fullHistory || task == nil {
                Text(displayedBody)
                    .officeFont(size:14).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
        }
        .padding(.horizontal,12).padding(.vertical,8)
        .background(fill,in:shape)
        .overlay { if contrast == .increased { shape.strokeBorder(.secondary,lineWidth:1).allowsHitTesting(false) } }
    }

}
struct FileTile:View {
    let doc:Document
    var body:some View {
        HStack(spacing:9){
            let isCSV=doc.name.lowercased().hasSuffix(".csv")
            Image(systemName:isCSV ? "tablecells":"doc.text").font(.system(size:16)).foregroundStyle(Office.accent)
                .frame(width:25,height:28)
            VStack(alignment:.leading,spacing:2){Text(doc.name).officeFont(size:12.5,weight:.semibold).lineLimit(1);Text(fileSize(doc.size)).officeFont(.caption2).monospacedDigit().foregroundStyle(.secondary)}
            Spacer(minLength:12);Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
        }.padding(.horizontal,8).padding(.vertical,6).frame(width:191,alignment:.leading)
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Office.border,lineWidth:0.7)).contentShape(Rectangle())
    }
}
