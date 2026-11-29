import SwiftUI
import AppKit

struct BoardView:View {
    @EnvironmentObject var store:Workspace
    @Environment(\.interfaceTypography) private var typography
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var lanes: [(String,String,[String])] {
        var columns=[(L("待处理"),"circle.dashed",["todo","failed"]),(L("进行中"),"circle.lefthalf.filled",["running","waiting"]),(L("待验收"),"checkmark.circle",["review"]),(L("已完成"),"checkmark.circle.fill",["done"])]
        if store.tasks.contains(where:{$0.status=="cancelled"}) { columns.append((L("已停止"),"xmark.circle",["cancelled"])) }
        return columns
    }
    var body:some View {
        GeometryReader{geo in
            let lanes=self.lanes
            let subsets=lanes.map { lane in store.tasks.filter { lane.2.contains($0.status) } }
            let spacing: CGFloat = 12
            let available = geo.size.width - 32 - CGFloat(lanes.count - 1) * spacing
            let minimum = max(166, typography.native(13).pointSize * 12)
            let width = max(minimum, available / CGFloat(lanes.count))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(lanes.indices, id: \.self) { i in
                        let lane = lanes[i]
                        let subset = subsets[i]
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 7) {
                                Image(systemName:lane.1).foregroundStyle(Office.boardTint(lane.2[0]))
                                Text(lane.0).officeFont(size:13,weight:.semibold).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(String(subset.count)).officeFont(.caption).monospacedDigit()
                                    .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }.padding(.horizontal, 12).padding(.vertical, 10)
                            Divider().padding(.horizontal, 10)
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(subset) { task in taskCard(task) }
                                    if subset.isEmpty {
                                        Text(L("暂无任务")).officeFont(.caption).foregroundStyle(.secondary)
                                            .frame(maxWidth:.infinity).padding(.top, 9)
                                    }
                                }.padding(8)
                            }
                        }
                        .frame(width: width)
                        .frame(maxHeight:.infinity, alignment:.top)
                        .background(Office.lane, in: RoundedRectangle(cornerRadius:10, style:.continuous))
                        .accessibilityElement(children:.contain)
                        .accessibilityIdentifier("board-column-" + lane.2[0])
                    }
                }.padding(16)
            }
        }
    }
    private func taskCard(_ task:WorkTask)->some View {
        let tint = Office.boardTint(task.status)
        let shape = RoundedRectangle(cornerRadius:8,style:.continuous)
        return VStack(alignment:.leading,spacing:9){
            Button{store.sheet = .task(task.id)}label:{
            VStack(alignment:.leading,spacing:8){
                Text(task.title).officeFont(size:13,weight:.medium).fixedSize(horizontal:false,vertical:true)
                let activity=store.activity(for:task)
                if ["failed","waiting","cancelled","queued","paused"].contains(activity.state){StatusLabel(activity:activity)}
                HStack(spacing:5){
                    let m=store.index.members[task.owner]
                    let former=store.index.formerMembers[task.owner]
                    MemberIcon(provider:m?.provider ?? former?.provider ?? "",avatar:m?.avatar ?? former?.avatar,size:24)
                    Text(store.ownerName(task.owner)).officeFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let m{Text(m.displayModel).officeFont(size:9.5,design:.monospaced).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(m.displayModel)}
                    Spacer(minLength:0)
                    let count=store.index.taskFiles[task.id]?.count ?? 0
                    if count>0{Image(systemName:"paperclip");Text(String(count)).monospacedDigit()}
                }.officeFont(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(stateNames[task.status] ?? "")
            if let file=store.index.taskFiles[task.id]?.last{
                Button{store.preview(file)}label:{Label(file.name,systemImage:"doc.text").officeFont(.caption).lineLimit(1)}.buttonStyle(.plain).foregroundStyle(Office.accent)
            }
            if task.status=="review" && store.data.room?.isClosed==false{
                Button(L("通过验收")){store.perform{try await store.mutate("accept",["task":task.id],in:task.room)}}.buttonStyle(.bordered).controlSize(.small)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(9)
            .background {
                if reduceTransparency { shape.fill(Office.raised) }
                else { shape.fill(tint.opacity(scheme == .dark ? 0.16 : 0.10)) }
            }
            .overlay(shape.strokeBorder(tint.opacity(reduceTransparency ? 0.85 : 0.38),lineWidth:0.75).allowsHitTesting(false))
    }
}
struct DocumentsView:View {
    @EnvironmentObject var store:Workspace
    @State private var deletion:Document?
    var body:some View {
        let canDelete = store.currentRoom?.isClosed == false
        let duplicateNames = Set(Dictionary(grouping:store.documents,by:\.name).filter { $0.value.count > 1 }.keys)
        if store.documents.isEmpty{EmptyViewState(icon:"folder",title:L("暂无共享文件"))}
        else {
            VStack(alignment:.leading,spacing:0){
                HStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Text(L("文件名")).padding(.leading, 34)
                        Spacer()
                        Text(L("提供者")).frame(width:86,alignment:.leading)
                        Text(L("大小")).frame(width:70,alignment:.trailing)
                    }
                    if canDelete { Color.clear.frame(width:28, height:1) }
                }
                .officeFont(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 24).padding(.vertical, 8)
                .fixedSize(horizontal:false, vertical:true)
                .background(Office.sidebar)
                Divider()
                ScrollView{LazyVStack(alignment:.leading,spacing:0){
                    ForEach(store.documents.reversed()){doc in
                        HStack(spacing:8) {
                        Button{store.preview(doc)}label:{
                            HStack(spacing:10){Image(systemName:doc.name.hasSuffix(".csv") ? "tablecells":"doc.text").font(.system(size:15)).foregroundStyle(Office.accent).frame(width:24)
                                Text(doc.name).officeFont(.callout, weight: .medium).lineLimit(1)
                                if duplicateNames.contains(doc.name) { Text("#\(doc.id)").officeFont(.caption).monospacedDigit().foregroundStyle(.secondary) }
                                Spacer();Text(store.name(doc.author)).frame(width:86,alignment:.leading)
                                Text(fileSize(doc.size)).monospacedDigit().frame(width:70,alignment:.trailing)
                            }.contentShape(Rectangle()).officeFont(.callout).padding(.vertical,13)
                        }.buttonStyle(.plain)
                        if canDelete {
                            Button { deletion=doc } label:{ ActionGlyph(symbol:"trash") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary)
                                .help(LF("删除「%@」的这个版本",doc.name)).accessibilityLabel(LF("删除「%@」的这个版本",doc.name))
                        }
                        }.contextMenu {
                            Button(L("打开文件")){store.preview(doc)}
                            if canDelete {Button(L("删除此版本…"),role:.destructive){deletion=doc}}
                        }
                        Divider()
                    }
                }.padding(.horizontal,24)}
            }.confirmationDialog(L("删除这个文件版本？"),isPresented:Binding(get:{deletion != nil},set:{if !$0{deletion=nil}}),titleVisibility:.visible,presenting:deletion){doc in
                Button(L("删除此版本"),role:.destructive){store.perform{try await store.mutate("delete_file",["file":doc.id],in:doc.room)}}
                Button(L("取消"),role:.cancel){}
            } message:{doc in Text(LF("将移除「%@」(#%ld) 和群聊中的对应附件。其他版本及已导出的副本会保留。",doc.name,doc.id))}
        }
    }
}
struct MembersView:View {
    @EnvironmentObject var store:Workspace
    var body:some View {
        ScrollView{LazyVStack(alignment:.leading,spacing:0){
            ForEach(store.members){m in
                HStack(spacing:12){
                    MemberIcon(provider:m.provider,avatar:m.avatar,size:40)
                    VStack(alignment:.leading,spacing:4){HStack(spacing:7){Text(m.name).officeFont(size:14,weight:.semibold);Text(m.displayModel).officeFont(size:11,design:.monospaced).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(m.displayModel)};Text(m.displayRole+" · "+store.cli(m.provider)).officeFont(.callout).foregroundStyle(.secondary)}
                    Spacer()
                    StatusLabel(activity:m.activity,count:m.active_count ?? 0)
                    MemberStopControl(member:m)
                    if store.data.room?.isClosed != true{Button(L("成员设置")){store.sheet = .roomMember(m)}.buttonStyle(.bordered).controlSize(.small)}
                }.padding(.vertical,13);Divider()
            }
        }.padding(.horizontal,24)}
    }
}
@MainActor func shareGroupFiles(_ store: Workspace) {
    guard let room = store.roomID else { return }
    let window = NSApp.keyWindow
    store.perform {
        let panel = NSOpenPanel()
        panel.title = L("共享文件到群聊…")
        panel.prompt = L("共享")
        panel.message = L("群成员可在「文件」中查看。支持 UTF-8 文本，如 Markdown、CSV 和代码，每个文件最多 240 KB。")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let result: NSApplication.ModalResponse
        if let window { result = await panel.beginSheetModal(for: window) }
        else { result = await panel.begin() }
        guard result == .OK else { return }
        for url in panel.urls {
            let content = try await readSharedText(url)
            _ = try await store.request("/api/rooms/\(room)/files", ["name": url.lastPathComponent, "content": content])
        }
        try await store.refresh()
    }
}

private func readSharedText(_ url:URL) async throws -> String {
    let limit=240_000
    let error=APIError(message:L("请选择不超过 240 KB 的 UTF-8 文本文件"))
    if let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>limit {throw error}
    let handle=try FileHandle(forReadingFrom:url);defer {try? handle.close()}
    let bytes=try handle.read(upToCount:limit+1) ?? Data()
    guard bytes.count<=limit,let text=String(data:bytes,encoding:.utf8) else {throw error}
    return text
}
