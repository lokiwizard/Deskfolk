import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct NewTaskView:View {
    let room:Int
    @EnvironmentObject var store:Workspace
    @Environment(\.dismiss) var dismiss
    @State private var title="";@State private var bodyText="";@State private var owner="";@State private var busy=false
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text(L("新建任务")).officeFont(.title2, weight: .semibold)
            TextField(L("任务名称"),text:$title)
            Picker(L("负责人"),selection:$owner){
                Text(L("自动分派 · 优先空闲成员")).tag("")
                ForEach(store.members){Text($0.nameAndModel).tag($0.id)}
            }
            Text(L("交付要求")).officeFont(.headline)
            TextEditor(text:$bodyText).frame(height:90).overlay(RoundedRectangle(cornerRadius:5).stroke(.quaternary))
            HStack{Spacer();Button(L("取消")){dismiss()}.buttonStyle(.bordered).keyboardShortcut(.cancelAction);Button(L("创建并指派")){
                busy=true;store.perform{defer{busy=false};try await store.mutate("tasks",["title":title,"to":owner,"body":bodyText],in:room);dismiss()}
            }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command).disabled(busy || store.members.isEmpty || title.isEmpty || bodyText.isEmpty)}
        }.padding(24).frame(width:460)
    }
}
struct TaskDetail: View {
    @EnvironmentObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    let id: Int
    @State private var owner = ""

    var body: some View {
        if let task = store.tasks.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(LF("任务 #%ld", id)).foregroundStyle(.secondary)
                    Spacer()
                    StatusLabel(activity: store.activity(for: task))
                }.padding(.horizontal, 24).padding(.vertical, 14)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(task.title).officeFont(.title2, weight: .semibold).textSelection(.enabled)
                        HStack {
                            Picker(L("负责人"), selection: $owner) {
                                if store.index.members[task.owner] == nil {
                                    Text(store.ownerName(task.owner)).tag(task.owner)
                                }
                                ForEach(store.members) { Text($0.nameAndModel).tag($0.id) }
                            }.fixedSize(horizontal: false, vertical: true)
                            if owner != task.owner && !owner.isEmpty {
                                Button(L("改派")) {
                                    store.perform { try await store.mutate("reassign", ["task":id, "to":owner], in:task.room) }
                                }
                            }
                        }
                        .disabled(store.data.room?.isClosed == true || ["review","done","running","cancelled"].contains(task.status))
                        .onChange(of: task.owner, initial: true) { _, value in owner = value }
                        if let text = task.assignment, !text.isEmpty {
                            TaskInstructions(text: store.readable(text))
                        }
                        Divider()
                        let files = store.index.taskFiles[id] ?? []
                        if !files.isEmpty {
                            Text(L("交付文件")).officeFont(.headline)
                            ForEach(files) { file in
                                Button { store.preview(file) } label: { Label(file.name, systemImage:"doc.text") }
                                    .buttonStyle(.link)
                            }
                        }
                        Text(L("执行记录")).officeFont(.headline)
                        ForEach(store.jobs.filter { $0.task == id }) { job in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(store.name(job.agent))
                                    Spacer()
                                    Text(stateNames[job.status] ?? job.status).officeFont(.caption).foregroundStyle(.secondary)
                                }
                                if !job.actual.isEmpty {
                                    Text(job.actual).officeFont(.caption, design:.monospaced).foregroundStyle(.secondary)
                                }
                                if !job.detail.isEmpty {
                                    Text(systemText(job.detail)).officeFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                if job.status == "failed", store.index.members[job.agent] != nil,
                                   task.status != "cancelled", store.data.room?.isClosed != true {
                                    Button(L("重试此回合")) {
                                        store.perform { try await store.mutate("retry", ["job":job.id], in:task.room) }
                                    }.controlSize(.small)
                                }
                            }
                            Divider()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
                Divider()
                HStack {
                    if store.currentRoom?.isClosed == false && task.canStop { StopWorkButton(target:.task(task)) }
                    if task.status == "review" && store.data.room?.isClosed != true {
                        Button(L("通过验收")) {
                            store.perform { try await store.mutate("accept", ["task":id], in:task.room); dismiss() }
                        }.buttonStyle(.borderedProminent)
                    }
                    Spacer()
                    Button(L("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 24).padding(.vertical, 12)
            }
            .frame(minWidth: 440, idealWidth: 620, maxWidth: .infinity,
                   minHeight: 320, idealHeight: 540, maxHeight: .infinity)
        } else {
            VStack { Text(L("找不到这项任务")); Button(L("关闭")) { dismiss() } }.padding(24)
        }
    }
}

private struct TaskInstructions: View {
    let text: String
    @State private var expanded = false
    @State private var visibleHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var instructions: some View {
        Text(verbatim: text).officeFont(.body).frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("交付要求")).officeFont(.headline)
                Spacer()
                if expanded || fullHeight > visibleHeight + 1 {
                    Button(L(expanded ? "收起全文" : "展开全文")) { expanded.toggle() }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("task-instructions-toggle")
                        .accessibilityValue(L(expanded ? "已展开" : "已收起"))
                }
            }
            instructions.lineLimit(expanded ? nil : 5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
                .background(alignment: .topLeading) {
                    if !expanded {
                        instructions.fixedSize(horizontal: false, vertical: true)
                            .hidden().accessibilityHidden(true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    }
                }
        }
    }
}

@MainActor func selectAvatar() throws -> String? {
    let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.title=L("选择成员头像")
    guard panel.runModal() == .OK,let url=panel.url else{return nil}
    let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:384] as CFDictionary
    guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let thumb=CGImageSourceCreateThumbnailAtIndex(src,0,options),
          let ctx=CGContext(data:nil,width:128,height:128,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    else{throw APIError(message:L("无法读取此图片"))}
    let factor=128.0/CGFloat(min(thumb.width,thumb.height))
    let w=CGFloat(thumb.width)*factor,h=CGFloat(thumb.height)*factor
    ctx.interpolationQuality = .high;ctx.draw(thumb,in:CGRect(x:(128-w)/2,y:(128-h)/2,width:w,height:h))
    guard let image=ctx.makeImage(),let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else{throw APIError(message:L("无法生成头像"))}
    return "photo:"+png.base64EncodedString()
}
