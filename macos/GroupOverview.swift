import SwiftUI

struct MemberActivity: Decodable {
    let state: String
    let task: Int?
    let detail: String?

    var label: String {
        switch state {
        case "running": return L("执行中")
        case "stopping": return L("正在停止")
        case "queued": return L("排队中")
        case "paused": return L("已暂停")
        case "waiting": return L("等待交接")
        case "todo": return L("待处理")
        case "review": return L("待验收")
        case "done": return L("已完成")
        case "cancelled": return L("已停止")
        case "failed": return L("需处理")
        case "closed": return L("已归档")
        case "idle", "available": return L("空闲")
        default: return L("未知状态")
        }
    }
    var symbol: String {
        switch state {
        case "running": return "circle.lefthalf.filled"
        case "stopping": return "stop.circle"
        case "waiting", "queued": return "clock"
        case "todo": return "circle.dashed"
        case "review": return "checkmark.circle"
        case "done": return "checkmark.circle.fill"
        case "cancelled": return "xmark.circle"
        case "failed": return "exclamationmark.circle"
        case "paused": return "pause.circle"
        case "closed": return "archivebox"
        default: return "circle"
        }
    }
    var ink: Color {
        switch state {
        case "running": return Office.runningInk
        case "failed": return Office.errorInk
        case "review", "queued", "waiting": return Office.accent
        default: return .secondary
        }
    }
}

extension Workspace {
    func activity(for task: WorkTask) -> MemberActivity {
        if task.status == "todo", let member = index.members[task.owner],
           member.activity.task == task.id, ["queued", "paused"].contains(member.activity.state) {
            return member.activity
        }
        return MemberActivity(state: task.status, task: task.id, detail: nil)
    }
}

struct StatusLabel: View {
    let activity: MemberActivity
    var count:Int=1
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: activity.symbol).imageScale(.small)
            Text(count>1 ? LF("%ld 项执行中",count) : activity.label)
        }.officeFont(size: 11.5, weight: .medium).foregroundStyle(activity.ink).fixedSize()
    }
}

struct GroupOverview: View {
    @EnvironmentObject var store: Workspace
    static let preference = "workroom.groupOverview"
    static let minimumRoomWidth: CGFloat = 790
    static let width: CGFloat = 232
    private var openTasks: [WorkTask] { store.tasks.filter { !["done", "cancelled"].contains($0.status) } }
    private var tracking: [WorkTask] { store.tasks.filter { $0.status != "cancelled" } }
    private var submitted: Int { tracking.filter { ["review","done"].contains($0.status) }.count }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(L("项目概览")).officeFont(size: 15, weight: .semibold).padding(.bottom, 20)
                HStack {
                    Text(L("群内成员")).officeFont(.callout, weight: .semibold)
                    Text(String(store.members.count)).officeFont(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(store.members) { member in
                    HStack(alignment: .top, spacing: 2) {
                    Button {
                        if store.currentRoom?.isClosed == true { store.tab = 3 } else { store.sheet = .roomMember(member) }
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            MemberIcon(provider: member.provider, avatar: member.avatar, size: 30)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 3) {
                                    Text(member.name).officeFont(size: 12.5, weight: .semibold).lineLimit(1)
                                    Spacer(minLength: 2)
                                    StatusLabel(activity: member.activity,count:member.active_count ?? 0)
                                }
                                Text(member.displayRole).officeFont(size: 11.5).foregroundStyle(.secondary)
                                Text(verbatim: member.displayModel).officeFont(size: 10, design: .monospaced)
                                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                if let id = member.activity.task, member.activity.state != "review", let task = store.index.tasks[id] {
                                    Text(task.title).officeFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                                } else if member.activity.state == "running" {
                                    Text(L("正在回复消息")).officeFont(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(member.nameAndModel+" · "+member.activity.label)
                     .accessibilityLabel(member.nameAndModel+" · "+member.activity.label)
                    MemberStopControl(member:member)
                    }
                }.padding(.top, 4)
                Divider().padding(.vertical, 14)
                HStack {
                    Text(L("当前任务")).officeFont(.callout, weight: .semibold)
                    Spacer()
                    Button { store.tab = 1 } label: { ActionGlyph(symbol:"chevron.right") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help(L("打开看板")).accessibilityLabel(L("打开看板"))
                }
                if !tracking.isEmpty {
                    Text(LF("%ld/%ld 已交付", submitted, tracking.count)).officeFont(.caption).monospacedDigit().foregroundStyle(.secondary)
                    ProgressView(value: Double(submitted), total: Double(tracking.count)).progressViewStyle(.linear)
                        .tint(Office.accent).padding(.top, 4).padding(.bottom, 9).accessibilityLabel(L("交付进度"))
                }
                if openTasks.isEmpty {
                    Text(L("暂无进行中的任务")).officeFont(.caption).foregroundStyle(.secondary).padding(.top, 5)
                } else {
                    ForEach(openTasks) { task in
                        let activity = store.activity(for: task)
                        Button { store.sheet = .task(task.id) } label: {
                            HStack(alignment: .top, spacing: 7) {
                                Image(systemName: activity.symbol).font(.callout).foregroundStyle(activity.ink)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(task.title).officeFont(.callout).lineLimit(2)
                                    Text(store.ownerName(task.owner)+" · "+activity.label).officeFont(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.vertical, 6)
                    }
                }
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: Self.width).background(Office.sidebar)
    }
}
