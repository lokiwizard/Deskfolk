import SwiftUI

enum StopTarget {
    case task(WorkTask)
    case reply(room: Int, job: Int, member: String)

    var action: String {
        switch self {
        case .task: return L("停止任务")
        case .reply: return L("停止回复")
        }
    }

    var question: String {
        switch self {
        case .task(let task): return LF("停止任务「%@」？", task.title)
        case .reply(_, _, let member): return LF("中断%@的本次回复？", member)
        }
    }

    var description: String {
        switch self {
        case .task(let task): return LF("停止任务「%@」", task.title)
        case .reply(_, _, let member): return LF("停止%@的回复", member)
        }
    }

    @MainActor func stop(in store: Workspace) async throws {
        switch self {
        case .task(let task): try await store.mutate("stop", ["task": task.id], in: task.room)
        case .reply(let room, let job, _): try await store.mutate("stop", ["job": job], in: room)
        }
    }
}

extension WorkTask {
    var canStop: Bool { ["todo", "running", "waiting", "failed"].contains(status) }
}

extension Workspace {
    func stopTarget(for job: Job) -> StopTarget? {
        guard let room = currentRoom, !room.isClosed, ["running", "queued"].contains(job.status) else { return nil }
        if let task = tasks.first(where: { $0.id == job.task && $0.owner == job.agent && $0.canStop }) { return .task(task) }
        return .reply(room: room.id, job: job.id, member: name(job.agent))
    }

    func stopTarget(for member: Member) -> StopTarget? {
        guard currentRoom?.isClosed == false, member.activity.state != "stopping" else { return nil }
        if let job = jobs.first(where: { $0.agent == member.id && $0.status == "running" })
            ?? jobs.first(where: { $0.agent == member.id && $0.status == "queued" }) { return stopTarget(for: job) }
        if let task = tasks.first(where: { $0.id == member.activity.task && $0.owner == member.id && $0.canStop }) { return .task(task) }
        return nil
    }
}

struct ActiveJobList: View {
    @EnvironmentObject private var store:Workspace
    let jobs:[Job]
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(L("执行中的工作")).officeFont(.headline)
            ForEach(jobs){job in
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        Text(job.task.flatMap{store.index.tasks[$0]?.title} ?? L("正在回复消息")).officeFont(.callout).lineLimit(2)
                        Text(store.name(job.agent)+" · "+systemText(job.detail)).officeFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let target=store.stopTarget(for:job){StopWorkButton(target:target,iconOnly:true)}
                }
            }
        }.padding(14).frame(width:335)
    }
}

struct MemberStopControl: View {
    @EnvironmentObject private var store:Workspace
    let member:Member
    @State private var showing=false
    var body:some View {
        let jobs=store.jobs.filter{$0.agent==member.id && ["running","stopping"].contains($0.status)}
        if jobs.count>1 {
            Button{showing.toggle()}label:{ActionGlyph(symbol:"list.bullet")}
                .buttonStyle(.borderless).help(L("执行中的工作")).accessibilityLabel(L("执行中的工作"))
                .popover(isPresented:$showing){ActiveJobList(jobs:jobs)}
                .onDisappear{showing=false}
        } else if let target=store.stopTarget(for:member){StopWorkButton(target:target,iconOnly:true)}
    }
}

struct StopWorkButton: View {
    @EnvironmentObject private var store: Workspace
    let target: StopTarget
    var iconOnly = false
    var memberName: String?
    @State private var confirming = false
    @State private var pending: StopTarget?

    private var title: String {
        guard let memberName else { return target.action }
        switch target {
        case .task: return LF("停止%@的任务", memberName)
        case .reply: return LF("停止%@的回复", memberName)
        }
    }

    var body: some View {
        Button { pending = target; confirming = true } label: {
            if iconOnly { ActionGlyph(symbol:"stop.circle") }
            else { Label(title, systemImage: "stop.circle").lineLimit(1).truncationMode(.middle) }
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .accessibilityLabel(iconOnly ? target.description : title).help(target.description)
        .confirmationDialog(pending?.question ?? target.question, isPresented: $confirming, titleVisibility: .visible, presenting: pending) { selected in
            Button(selected.action, role: .destructive) { store.perform { try await selected.stop(in: store) } }
            Button(L("取消"), role: .cancel) { }
        } message: { _ in
            Text(L("已发送的消息和交付文件会保留。其他任务会继续。"))
        }
    }
}
