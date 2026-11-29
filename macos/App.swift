import SwiftUI
import AppKit

var stateNames:[String:String] {["todo":L("待处理"),"running":L("执行中"),"waiting":L("等待交接"),"review":L("待验收"),"done":L("已完成"),"failed":L("需处理"),"queued":L("排队中"),"replaced":L("已改派"),"stopping":L("正在停止"),"cancelled":L("已停止")]}
var kindNames:[String:String] {["assign":L("指派任务"),"ask":L("提问"),"reply":L("答复"),"handoff":L("交接"),"deliver":L("提交成果"),"upload":L("共享文件"),"accept":L("验收"),"error":L("运行失败"),"notice":L("工作台通知")]}

#if !WORKROOM_SNAPSHOTS
@MainActor final class DeskfolkLifecycle: NSObject, NSApplicationDelegate {
    weak var workspace:Workspace?
    func applicationWillTerminate(_ notification:Notification) { workspace?.shutdown() }
}
@main struct DeskfolkApp: App {
    @NSApplicationDelegateAdaptor(DeskfolkLifecycle.self) private var lifecycle
    @StateObject private var store=Workspace()
    @AppStorage(InterfaceLanguage.preference) private var language="system"
    var body: some Scene {
        Window(productName, id:"workspace") {
            RootView().id(language).environment(\.locale,Locale(identifier:InterfaceLanguage.code(language))).environmentObject(store).task { lifecycle.workspace=store;await store.start() }
        }
        .defaultSize(width:1240,height:780)
        .windowToolbarStyle(.unified(showsTitle:false))
        .commands {
            CommandGroup(replacing:.newItem) {
                Button(L("新建工作群…")) {store.sheet = .newRoom}.keyboardShortcut("n")
                Button(L("新建任务…")) {store.sheet = .newTask}.keyboardShortcut("n",modifiers:[.command,.option])
                    .disabled(store.currentRoom?.isClosed != false)
                Button(L("新建配置…")) {store.sheet = .profile(nil)}.keyboardShortcut("n",modifiers:[.command,.shift])
            }
        }
    }
}

#endif

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject var store:Workspace
    @AppStorage(GroupOverview.preference) private var overviewOpen=true
    @AppStorage("workroom.sidebarVisible") private var sidebarVisible=true
    var body: some View {
        HSplitView {
            if sidebarVisible { WorkspaceSidebar().frame(minWidth:190,idealWidth:224,maxWidth:294) }
            GeometryReader{geometry in
            Group {
                if !store.ready {
                    VStack(spacing:12) {
                        if store.serviceIssue.isEmpty {ProgressView();Text(L("正在检测本机工作环境")).foregroundStyle(.secondary)}
                        else {Text(L("无法打开工作台")).officeFont(.title3);Text(store.serviceIssue).textSelection(.enabled);Button(L("重试")){Task {await store.start()}}}
                    }.padding()
                } else {
                    switch store.selection {
                    case .library, .none: LibraryView()
                    case .inbox: InboxView()
                    case .groups:
                        VStack(spacing:14){Image(systemName:"bubble.left.and.bubble.right").font(.system(size:32,weight:.light));Text(L("选择一个工作群"));Button(L("新建工作群")){store.sheet = .newRoom}}.foregroundStyle(.secondary)
                    case .room(let id):
                        if let room=store.currentRoom ?? store.data.rooms.first(where: { $0.id == id }) {RoomView(room:room,canDock:geometry.size.width>=GroupOverview.minimumRoomWidth,overviewOpen:$overviewOpen)}
                        else {ProgressView()}
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Office.canvas)
        }
        }
        .toolbar {
            ToolbarItem(placement:.navigation) {
                Button { sidebarVisible.toggle() } label: { Label(L("切换侧栏"),systemImage:"sidebar.left") }
                    .keyboardShortcut("s",modifiers:[.control,.command]).help(L("切换侧栏"))
            }
        }
        .onAppear {
            OfficeAppearance.saved.apply()
            let open=openWindow
            store.desktopMentions.showWorkspace = {
                open(id:"workspace")
                if let window=NSApp.windows.first(where:{$0.identifier?.rawValue=="workspace"}) {
                    if window.isMiniaturized {window.deminiaturize(nil)}
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
        .tint(Office.accent)
        .frame(minWidth:930,minHeight:565)
        .sheet(item:$store.sheet) { item in
            switch item {
            case .newRoom: NewRoomView()
            case .profile(let p): ProfileView(profile:p)
            case .newProfile(let key): ProfileView(profile:nil,startingProvider:key)
            case .roomMember(let m): MemberSettingsView(member:m)
            case .human: HumanSettingsView()
            case .typography: InterfaceFontSettings()
            case .providerLimits: ProviderLimitSettings(snapshot:store.data)
            case .invite: InviteView(room:store.roomID ?? -1)
            case .newTask: NewTaskView(room:store.roomID ?? -1)
            case .task(let id): TaskDetail(id:id)
            case .memory(let room): RoomMemoryView(room:room)
            }
        }
        .alert(L("操作未完成"),isPresented:Binding(get:{store.error != nil},set:{if !$0{store.error=nil}})){
            Button(L("好")){store.error=nil}
        } message:{Text(store.error ?? "")}
        .confirmationDialog(L("解散群聊？"),isPresented:Binding(get:{store.disbandRoom != nil},set:{if !$0{store.disbandRoom=nil}}),titleVisibility:.visible,presenting:store.disbandRoom){ room in
            Button(L("解散群聊"),role:.destructive){store.perform{try await store.disband(room)}}
            Button(L("取消"),role:.cancel){}
        }message:{room in Text(L("将停止「")+room.title+L("」正在执行和排队的任务。群聊记录与交付文件保存在「已解散」中。"))}
        .confirmationDialog(L("永久删除工作群？"),isPresented:Binding(get:{store.deleteTarget != nil},set:{if !$0{store.deleteTarget=nil}}),titleVisibility:.visible,presenting:store.deleteTarget){ room in
            Button(L("永久删除"),role:.destructive){store.perform{try await store.deleteArchived(room)}}
            Button(L("取消"),role:.cancel){}
        } message:{room in Text(LF("将永久删除「%@」的消息、成员、任务、附件和默认工作区。外部项目文件及各 CLI 自己保存的会话由你单独管理。此操作无法撤销。",room.title))}
        .modifier(WorkspaceTypography())
    }
}

struct Header:View {
    let title:String; let subtitle:String
    var body:some View {VStack(alignment:.leading,spacing:5){Text(title).officeFont(.title2, weight: .semibold);Text(subtitle).officeFont(.callout).foregroundStyle(.secondary).lineLimit(2)}.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,22).padding(.vertical,16)}
}
struct InboxView:View {
    @EnvironmentObject var store:Workspace
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            Header(title:L("待我处理"),subtitle:L("查看提到你的消息，以及需要验收或重试的任务。"))
            let alerts=store.data.alerts ?? []
            if store.inbox.isEmpty && alerts.isEmpty {EmptyViewState(icon:"tray",title:L("暂无待处理事项"))}
            else {List {
                if !alerts.isEmpty {
                    Section(L("提到我的")) {
                        ForEach(alerts) { alert in
                            Button { store.openMention(room:alert.room,message:alert.id) } label:{
                                HStack(spacing:12){
                                    Image(systemName:"at").foregroundStyle(Office.accent)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(LF("%@ 提到了你",alert.sender)).officeFont(.headline)
                                        Text(ChatMessageText.plain(alert.body)).officeFont(.callout).lineLimit(2)
                                        Text(alert.group_title).officeFont(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).padding(.vertical,5)
                        }
                    }
                }
                if !store.inbox.isEmpty {
                    Section(L("任务")) {
                        ForEach(store.inbox) { item in
                            Button {store.openTask(item)} label:{
                                HStack{VStack(alignment:.leading){Text(item.task.title);Text(item.room.title).officeFont(.caption).foregroundStyle(.secondary)};Spacer();Text(stateNames[item.task.status] ?? "").foregroundStyle(.secondary)}.contentShape(Rectangle())
                            }.buttonStyle(.plain).padding(.vertical,6)
                        }
                    }
                }
            }.listStyle(.inset)}
        }
    }
}
struct EmptyViewState:View {
    let icon:String;let title:String
    var body:some View {VStack(spacing:9){Image(systemName:icon).font(.title2).foregroundStyle(.tertiary);Text(title).foregroundStyle(.secondary)}.frame(maxWidth:.infinity,maxHeight:.infinity)}
}
