import SwiftUI
import AppKit

struct RoomFace:Decodable {let provider,avatar:String}
struct FormerMember: Decodable { let agent, name, provider, avatar: String }

struct Room: Decodable, Identifiable {
    let files_directory: String?
    let id: Int; let title, cwd: String; let paused: Int; let closed: Int?
    let updated:Double?; let preview,speaker,previewSender,previewKind:String?; let pending:Int?
    let faces:[RoomFace]?
    var isClosed: Bool {closed == 1}
    var previewText:String {
        guard let preview,!preview.isEmpty else{return L("暂无消息")}
        if previewKind=="mention_notice"{return LF("%@ 提到了你",preview)}
        if previewSender == "system" || previewKind == "accept" || previewKind == "upload" { return systemText(preview) }
        return previewSender == nil || previewSender == "user" || previewKind == "error" ? preview : ChatMessageText.plain(preview)
    }
    var previewSpeaker:String {speaker.flatMap{$0.isEmpty ? nil:$0} ?? (previewSender=="user" ? L("你"):"")}
}
struct Provider: Decodable, Identifiable {
    let agent, name, command, path, version: String; let installed, supported: Bool
    var id: String { agent }
}
struct Profile: Decodable, Identifiable {
    let id, provider, model: String
    var modelLabel:String {model.isEmpty ? L("CLI 默认模型"):model}
}
struct Member: Decodable, Identifiable {
    let agent, profile_id, name, model, provider, actual, session, role_title, role_prompt: String; let avatar:String?; let room:Int
    let activity:MemberActivity
    let active_count:Int?
    var id: String { agent }
}
struct WorkTask: Decodable, Identifiable { let id,room: Int; let parent: Int?; let owner, title, status: String; let assignment:String? }
extension Member {
    var displayModel:String{!actual.isEmpty ? actual : model.isEmpty ? L("CLI 默认模型"):model}
    var displayRole:String{role_title.isEmpty ? L("角色待设置"):role_title}
    var nameAndModel:String{[name,displayRole,displayModel].joined(separator:" · ")}
}
struct Post: Decodable, Identifiable {
    let question_body,question_sender:String?; let superseded:Bool?
    let id: Int; let task, reply: Int?; let sender, recipient, kind, body: String; let model, author_name, role_title:String?; let refs: [Int]; let mentions:[String]; let created: Double
}
struct HumanProfile:Decodable {var name="",avatar=""}
struct MentionAlert:Decodable,Identifiable {let id,room:Int;let sender,body,group_title:String;let created:Double}
struct Document: Decodable, Identifiable { let id, size,room: Int; let task: Int?; let name, author, sha, path: String }
struct Job: Decodable, Identifiable {
    let id: Int; let task: Int?; let agent, status, detail, requested, actual, session: String; let seen: [Int]
}
struct ModelChoice: Decodable, Identifiable { let id, name: String }
struct Snapshot: Decodable {
    var formerMembers: [FormerMember]?
    var speakerOrder: [String]?
    var promptProfile:String?; var previousMessage,nextMessage:Int?
    var rooms: [Room] = []; var providers: [Provider] = []; var profiles: [Profile] = []
    var sampleGoal: String = ""; var sampleGoalEN:String?; var room: Room?; var members: [Member]?; var tasks: [WorkTask]?
    var messages: [Post]?; var files: [Document]?; var jobs: [Job]?; var inboxTasks:[WorkTask]?
    var human:HumanProfile?;var alerts:[MentionAlert]?
    var providerLimits:[String:Int] = [:]
    var concurrencyCeiling:Int = 1
}
struct MessagePage: Decodable { let messages:[Post]; let previousMessage,nextMessage:Int? }
struct MessageHits: Decodable { let ids:[Int]; let total,anchor:Int }
struct DatedMessages: Decodable {
    let messages: [Post]
    let hasMore: Bool
    let anchor: Int
    let firstCreated, lastCreated: Double?
}
struct CalendarActivity: Decodable {
    let days: Set<Int>
    let firstCreated, lastCreated: Double?
}
@MainActor final class ComposerDraft:ObservableObject {
    @Published var text=""
    @Published var recipient=""
    @Published var sending=false
}
struct RoomIndex {
    let members:[String:Member]
    let bubbleColors:[String:Color]
    let formerMembers:[String:FormerMember]
    let tasks:[Int:WorkTask]
    let files:[Int:Document]
    let taskFiles:[Int:[Document]]
    let compactPosts:[Post]

    init(_ snapshot:Snapshot) {
        bubbleColors=Dictionary(uniqueKeysWithValues:(snapshot.speakerOrder ?? []).enumerated().map { ($0.element, Office.speakerFill($0.offset)) })
        members=Dictionary(uniqueKeysWithValues:(snapshot.members ?? []).map { ($0.id,$0) })
        formerMembers=Dictionary(uniqueKeysWithValues:(snapshot.formerMembers ?? []).map { ($0.agent,$0) })
        tasks=Dictionary(uniqueKeysWithValues:(snapshot.tasks ?? []).map { ($0.id,$0) })
        let documents=snapshot.files ?? []
        files=Dictionary(uniqueKeysWithValues:documents.map { ($0.id,$0) })
        taskFiles=Dictionary(grouping:documents.compactMap { file in file.task.map { ($0,file) } },by: { $0.0 }).mapValues { $0.map { $0.1 } }
        compactPosts=(snapshot.messages ?? []).filter { $0.superseded != true }
    }
}
enum Destination: Hashable { case library, inbox, groups, room(Int) }
enum Sheet: Identifiable {
    case typography, providerLimits
    case newRoom, profile(Profile?), newProfile(String), roomMember(Member), human, invite, newTask, task(Int), memory(Room)
    var id: String {
        switch self {
        case .typography: return "typography"
        case .providerLimits: return "providerLimits"
        case .newRoom: return "group"
        case .human: return "human"
        case .profile(let p): return "profile-" + (p?.id ?? "new")
        case .newProfile(let provider): return "new-" + provider
        case .roomMember(let m): return "member-" + m.id
        case .invite: return "invite"
        case .newTask: return "new-task"
        case .task(let t): return "task-\(t)"
        case .memory(let r): return "memory-\(r.id)"
        }
    }
}
struct APIError: LocalizedError { let message: String; var errorDescription: String? { message } }

@MainActor final class Workspace: ObservableObject {
    @Published var data = Snapshot()
    @Published var selection: Destination? = .library {
        didSet {if selection != oldValue{onNavigate()}}
    }
    @Published var tab = 0
    @Published var sheet: Sheet?
    @Published var disbandRoom: Room?
    @Published var deleteTarget: Room?
    @Published var error: String?
    @Published var ready = false
    @Published var focusedMessage:Int?
    private let filePreviews = FilePreviewWindows()
    func preview(_ document: Document) {
        guard let room = currentRoom, room.id == document.room, index.files[document.id] != nil else { return }
        filePreviews.open(document, roomTitle: room.title, author: name(document.author), store: self)
    }

    let desktopMentions=DesktopMentions()
    private var knownAlerts:Set<Int>?
    @Published var serviceIssue = ""
    @Published var inbox: [InboxItem] = []
    struct InboxItem: Identifiable {
        let room: Room; let task: WorkTask
        var id: Int { task.id }
    }
    let directory: URL
    private let usesDefaultDirectory: Bool
    private var process: Process?
    private var endpoint: URL?
    private var token = ""
    private var poll: Task<Void, Never>?
    static let recentMessageCount = 32
    private var navigationRefresh: Task<Void, Never>?
    private var revision = 0
    private var validator:(path:String,tag:String)?
    private(set) var index=RoomIndex(Snapshot())
    private var drafts=[Int:ComposerDraft]()
    func draft(in room:Int)->ComposerDraft {
        if let draft=drafts[room] {return draft}
        let draft=ComposerDraft();drafts[room]=draft;return draft
    }
    private var pendingTask:(room:Int,id:Int)?
    private var starting = false
    private var endpointFile: URL?
    private var logHandle: FileHandle?
    var roomID: Int? { if case .room(let id) = selection { return id }; return nil }
    var currentRoom:Room? {guard let room=data.room,room.id==roomID else{return nil}; return room}
    var members: [Member] { currentRoom == nil ? [] : data.members ?? [] }
    var tasks: [WorkTask] { currentRoom == nil ? [] : data.tasks ?? [] }
    var messages: [Post] { currentRoom == nil ? [] : data.messages ?? [] }
    var documents: [Document] { currentRoom == nil ? [] : data.files ?? [] }
    var jobs: [Job] { currentRoom == nil ? [] : data.jobs ?? [] }
    func name(_ id: String) -> String {
        switch id { case "user": return data.human.flatMap{$0.name.isEmpty ? nil:$0.name} ?? L("你"); case "system": return L("工作台"); case "": return L("全群"); default: return currentRoom == nil ? id : index.members[id]?.name ?? index.formerMembers[id]?.name ?? id }
    }
    func ownerName(_ id:String)->String { id.isEmpty ? L("待指派") : name(id) }
    func cli(_ id: String) -> String { data.providers.first{$0.id==id}?.name ?? id }
    func readable(_ message:String) -> String {
        var value=message
        guard currentRoom != nil else { return value }
        func replaceID(_ id:String, name:String) {
            guard value.contains(id) else { return }
            value=value.replacingOccurrences(of:"（"+id+"）",with:"")
                .replacingOccurrences(of:id,with:"@"+name)
        }
        for member in members { replaceID(member.id,name:member.name) }
        for member in index.formerMembers.values { replaceID(member.agent,name:member.name) }
        return value
    }
    static func defaultDirectory(in support:URL)->URL {
        support.appendingPathComponent(productName,isDirectory:true)
    }
    nonisolated static func migrateDataIfNeeded(to directory:URL, helper:URL) throws {
        let fm=FileManager.default
        let support=directory.deletingLastPathComponent()
        let needsMove = !fm.fileExists(atPath:directory.appendingPathComponent("workroom.sqlite3").path)
            && ["Wrenhall","同事间"].contains { fm.fileExists(atPath:support.appendingPathComponent($0+"/workroom.sqlite3").path) }
        guard needsMove || fm.fileExists(atPath:directory.appendingPathComponent(".deskfolk-relocating").path) else { return }
        let process=Process(), diagnostic=Pipe()
        process.executableURL=helper
        process.arguments=["--migrate-data","--data",directory.path]
        process.standardError=diagnostic
        try process.run()
        let detail=String(decoding:diagnostic.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0: return
        case 2: throw APIError(message:L("请先退出正在使用这份数据的旧版应用，再点重试。"))
        case 3: throw APIError(message:L("Deskfolk 目录中已有其他文件。请将这些文件移到别处，再点重试。")+"\n"+directory.path)
        default: throw APIError(message:L("工作数据迁移未完成。")+"\n"+detail)
        }
    }
    init() {
        let args = CommandLine.arguments
        if let n=args.firstIndex(of:"--data-dir"), n+1<args.count {
            usesDefaultDirectory=false
            directory=URL(fileURLWithPath:args[n+1],isDirectory:true)
        } else {
            usesDefaultDirectory=true
            directory=Self.defaultDirectory(in:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0])
        }
    }
    func start() async {
        guard !starting, !ready else { return }
        starting=true; defer { starting=false }
        do {
            serviceIssue=""
            let fm=FileManager.default
            let helper=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/"+productName+"Service")
            guard fm.isExecutableFile(atPath:helper.path) else { throw APIError(message:L("安装包缺少本机调度器。")) }
            if usesDefaultDirectory {
                try await Task.detached { [directory] in try Self.migrateDataIfNeeded(to:directory,helper:helper) }.value
            }
            try fm.createDirectory(at:directory,withIntermediateDirectories:true)
            if !fm.fileExists(atPath:directory.appendingPathComponent("workroom.sqlite3").path),
               let seed=Bundle.main.url(forResource:InterfaceLanguage.code(InterfaceLanguage.selected)=="en" ? "ReviewExample-en":"ReviewExample",withExtension:nil) {
                // Install the seed DB last so an interrupted first launch can retry the file copy.
                let target=directory.appendingPathComponent("rooms")
                if !fm.fileExists(atPath:target.path) { try fm.copyItem(at:seed.appendingPathComponent("rooms"),to:target) }
                try fm.copyItem(at:seed.appendingPathComponent("workroom.sqlite3"),to:directory.appendingPathComponent("workroom.sqlite3"))
            }
            let marker=fm.temporaryDirectory.appendingPathComponent("deskfolk-"+UUID().uuidString)
            endpointFile=marker
            let child=Process(); child.executableURL=helper
            child.arguments=["--port","0","--data",directory.path,"--endpoint-file",marker.path,"--parent-pid",String(ProcessInfo.processInfo.processIdentifier)]
            var env=ProcessInfo.processInfo.environment
            let home=fm.homeDirectoryForCurrentUser.path
            env["PATH"]=([home+"/.local/bin",home+"/.npm-global/bin","/opt/homebrew/bin","/usr/local/bin",env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator:":")
            #if WORKROOM_SNAPSHOTS
            if !CommandLine.arguments.contains("--live") { env["DESKFOLK_OFFLINE_TEST"] = "1" }
            #endif
            token=UUID().uuidString+UUID().uuidString
            env["WORKROOM_TOKEN"]=token; child.environment=env
            let log=directory.appendingPathComponent("service.log")
            if !fm.fileExists(atPath:log.path) { fm.createFile(atPath:log.path,contents:nil) }
            let handle=try FileHandle(forWritingTo:log); try handle.truncate(atOffset:0)
            logHandle=handle; child.standardError=handle; child.standardOutput=handle
            try child.run(); process=child
            for _ in 0..<240 {
                if let txt=try? String(contentsOf:marker,encoding:.utf8), let url=URL(string:txt),url.host=="127.0.0.1" { endpoint=url; break }
                if !child.isRunning { break }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            guard endpoint != nil else {
                let detail=(try? String(contentsOf:log,encoding:.utf8))?.suffix(500) ?? ""
                throw APIError(message:L("调度器未启动。")+"\n"+detail)
            }
            try await refresh()
            ready=true
            desktopMentions.onSelect={ [weak self] room,message in self?.openMention(room:room,message:message) }
            poll=Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds:1_500_000_000)
                    guard !Task.isCancelled,let self else { break }
                    do {
                        try await self.refresh()
                        if !self.serviceIssue.isEmpty { self.serviceIssue="" }
                    } catch { if self.serviceIssue != error.localizedDescription { self.serviceIssue=error.localizedDescription } }
                }
            }
        } catch {
            serviceIssue=error.localizedDescription
            shutdown()
        }
    }
    func shutdown() {
        filePreviews.closeAll()
        navigationRefresh?.cancel(); navigationRefresh=nil
        poll?.cancel(); poll=nil
        desktopMentions.onSelect=nil
        if let p=process,p.isRunning { p.terminate() }
        process=nil;endpoint=nil;validator=nil;revision+=1;ready=false
        if let f=endpointFile { try? FileManager.default.removeItem(at:f) }
        try? logHandle?.close();logHandle=nil
    }
    func request(_ path:String,_ body:[String:Any]?=nil,timeout:TimeInterval=30) async throws -> Data {
        try await fetch(path,body,timeout:timeout).0
    }
    func uploadAttachment(_ file: URL, to room: Int) async throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let (isFile, fileSize) = try await Task.detached(priority: .userInitiated) {
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            return (info.isRegularFile == true, info.fileSize)
        }.value
        guard isFile else { throw APIError(message: L("请选择普通文件")) }
        guard let size = fileSize, size <= 25 * 1024 * 1024 else {
            throw APIError(message: L("每个附件最多 25 MiB"))
        }
        var parts = URLComponents()
        parts.path = "/api/rooms/\(room)/files"
        parts.queryItems = [URLQueryItem(name: "name", value: file.lastPathComponent)]
        guard let path = parts.string else { throw APIError(message: L("需要普通文件名")) }
        _ = try await fetch(path.replacingOccurrences(of: "+", with: "%2B"), timeout: 120, file: file)
    }
    private func fetch(_ path:String,_ body:[String:Any]?=nil,timeout:TimeInterval=30,tag:String?=nil,file:URL?=nil) async throws -> (Data,HTTPURLResponse) {
        guard let base=endpoint, let url=URL(string:path,relativeTo:base) else { throw APIError(message:L("调度器未连接")) }
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        if let tag {req.setValue(tag,forHTTPHeaderField:"If-None-Match")}
        req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        let (raw, response): (Data, URLResponse)
        if let file {
            req.httpMethod = "POST"
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            (raw, response) = try await URLSession.shared.upload(for: req, fromFile: file)
        } else {
            if let body { req.httpMethod="POST";req.setValue("application/json",forHTTPHeaderField:"Content-Type");req.httpBody=try JSONSerialization.data(withJSONObject:body) }
            (raw, response) = try await URLSession.shared.data(for: req)
        }
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode) || (http.statusCode==304 && tag != nil) else {
            let info=try? JSONSerialization.jsonObject(with:raw) as? [String:Any]
            throw APIError(message:systemText(info?["error"] as? String ?? L("本机请求失败")))
        }
        return (raw,http)
    }
    private nonisolated static func decode<T:Decodable>(_ type:T.Type,_ raw:Data) async throws -> T {
        try JSONDecoder().decode(type,from:raw)
    }
    private func publish(_ snapshot:Snapshot) {
        index=RoomIndex(snapshot)
        filePreviews.closeDeleted(in: snapshot, files: index.files)
        for room in snapshot.rooms where room.isClosed { drafts.removeValue(forKey:room.id) }
        if let room=snapshot.room,let draft=drafts[room.id], !["","note"].contains(draft.recipient),index.members[draft.recipient]==nil { draft.recipient="" }
        data=snapshot
    }
    func refresh() async throws {
        revision += 1; let generation=revision;let target=roomID
        let path="/api/state"+(target.map{"?room=\($0)&recent=\(Self.recentMessageCount)"} ?? "?overview=1")
        let (raw,http)=try await fetch(path,tag:validator?.path==path ? validator?.tag : nil)
        guard generation==revision,roomID==target else { return }
        if http.statusCode==304 { try await revealDestination(in:target); return }
        var next=try await Self.decode(Snapshot.self,raw)
        guard generation==revision,roomID==target else { return }
        if let tag=http.value(forHTTPHeaderField:"ETag"){validator=(path,tag)}
        if let target,currentRoom?.id==target,let old=data.messages {
            if data.nextMessage != nil {
                next.messages=old;next.previousMessage=data.previousMessage;next.nextMessage=data.nextMessage
            } else if let previous=next.previousMessage,let boundary=old.lastIndex(where:{$0.id==previous}) {
                next.messages=Array(old[...boundary])+(next.messages ?? [])
                next.previousMessage=data.previousMessage
            }
        }
        publish(next)
        let alerts=next.alerts ?? []
        if let knownAlerts {for alert in alerts where !knownAlerts.contains(alert.id){desktopMentions.post(alert)}}
        knownAlerts=Set(alerts.map(\.id))
        if let tasks=next.inboxTasks {
            let rooms=Dictionary(uniqueKeysWithValues:next.rooms.map{($0.id,$0)})
            inbox=tasks.compactMap{task in rooms[task.room].map{InboxItem(room:$0,task:task)}}
        }
        try await revealDestination(in:target)
    }
    private func revealDestination(in target:Int?) async throws {
        if let pending=pendingTask,target==pending.room,index.tasks[pending.id] != nil {
            pendingTask=nil;tab=1;sheet = .task(pending.id)
        }
        if let target,let focus=focusedMessage { try await locate(focus,in:target) }
    }
    func locate(_ message:Int,in room:Int) async throws {
        guard currentRoom?.id==room,focusedMessage==message,!messages.contains(where:{$0.id==message}) else{return}
        let raw=try await request("/api/rooms/\(room)/messages?around=\(message)")
        let page=try await Self.decode(MessagePage.self,raw)
        guard !Task.isCancelled,currentRoom?.id==room,focusedMessage==message else{return}
        replaceWindow(with:page)
    }
    private func replaceWindow(with page:MessagePage) {
        revision+=1
        if page.nextMessage==nil {validator=nil}
        var next=data;next.messages=page.messages;next.previousMessage=page.previousMessage;next.nextMessage=page.nextMessage
        publish(next)
    }
    func loadEarlier(in room:Int) async throws {
        guard currentRoom?.id==room,data.previousMessage != nil,let first=messages.first?.id else{return}
        let raw=try await request("/api/rooms/\(room)/messages?before=\(first)")
        let page=try await Self.decode(MessagePage.self,raw)
        guard currentRoom?.id==room,messages.first?.id==first else{return}
        var next=data;next.messages=page.messages+messages;next.previousMessage=page.previousMessage
        publish(next)
    }
    func loadLater(in room:Int) async throws {
        guard currentRoom?.id==room,data.nextMessage != nil,let last=messages.last?.id else{return}
        let raw=try await request("/api/rooms/\(room)/messages?after=\(last)")
        let page=try await Self.decode(MessagePage.self,raw)
        guard currentRoom?.id==room,messages.last?.id==last else{return}
        var next=data;next.messages=messages+page.messages;next.nextMessage=page.nextMessage
        if page.nextMessage==nil {revision+=1;validator=nil}
        publish(next)
    }
    func latest(in room:Int) async throws {
        guard currentRoom?.id==room else{return}
        if focusedMessage != nil { focusedMessage=nil }
        let raw=try await request("/api/rooms/\(room)/messages")
        let page=try await Self.decode(MessagePage.self,raw)
        guard currentRoom?.id==room else{return}
        replaceWindow(with:page)
        // A poll may have observed newer posts while the page request was in flight.
        validator=nil
    }
    func find(_ query:String,in room:Int,full:Bool,offset:Int,anchor:Int) async throws -> MessageHits {
        var url=URLComponents();url.path="/api/rooms/\(room)/search"
        url.queryItems=[URLQueryItem(name:"q",value:query),URLQueryItem(name:"full",value:full ? "1":"0"),
            URLQueryItem(name:"offset",value:String(offset)),URLQueryItem(name:"anchor",value:String(anchor))]
        guard let path=url.string else{throw APIError(message:L("消息范围无效"))}
        return try await Self.decode(MessageHits.self,request(path.replacingOccurrences(of:"+",with:"%2B")))
    }
    func history(in room: Int, during interval: DateInterval, before: Int, anchor: Int, full: Bool) async throws -> DatedMessages {
        let start = Int(interval.start.timeIntervalSince1970)
        let end = Int(interval.end.timeIntervalSince1970)
        let path = "/api/rooms/\(room)/history?start=\(start)&end=\(end)&before=\(before)&anchor=\(anchor)&full=\(full ? 1 : 0)"
        return try await Self.decode(DatedMessages.self, request(path))
    }
    func calendarActivity(in room: Int, boundaries: [Date], full: Bool) async throws -> CalendarActivity {
        let days = boundaries.map { String(Int($0.timeIntervalSince1970)) }.joined(separator: ",")
        return try await Self.decode(CalendarActivity.self, request("/api/rooms/\(room)/calendar?days=\(days)&full=\(full ? 1 : 0)"))
    }
    func openTask(_ item:InboxItem){
        pendingTask=(item.room.id,item.task.id)
        if roomID==item.room.id { perform { try await self.revealDestination(in:item.room.id) } }
        else { selection = .room(item.room.id) }
    }
    func openMention(room:Int,message:Int) {
        if ready && !data.rooms.contains(where:{$0.id==room}) {return}
        selection = .room(room);tab=0;focusedMessage=message
        perform { _=try await self.request("/api/alerts/read",["room":room,"message":message]);try await self.refresh() }
    }
    private func onNavigate() {
        if sheet != nil {sheet=nil}
        if focusedMessage != nil {focusedMessage=nil}
        validator=nil
        if pendingTask?.room != roomID {pendingTask=nil}
        let destinationTab = pendingTask == nil ? 0 : 1
        if tab != destinationTab { tab = destinationTab }
        revision += 1
        navigationRefresh?.cancel()
        if ready { navigationRefresh = Task { guard !Task.isCancelled else {return}; try? await refresh() } }
    }
    func perform(_ action: @escaping @MainActor () async throws -> Void) {
        Task { do {try await action()} catch {self.error=error.localizedDescription} }
    }
    func mutate(_ op:String,_ body:[String:Any],in rid:Int) async throws {
        _=try await request("/api/rooms/\(rid)/"+op,body)
        try await refresh()
    }
    func disband(_ room:Room) async throws {
        _=try await request("/api/rooms/\(room.id)/disband",[:])
        try await refresh()
    }
    func deleteArchived(_ room:Room) async throws {
        guard room.isClosed else {throw APIError(message:L("请先解散工作群"))}
        _=try await request("/api/rooms/\(room.id)/delete",[:])
        if roomID==room.id {selection = .groups}
        drafts.removeValue(forKey:room.id)
        inbox.removeAll{$0.room.id==room.id}
        await desktopMentions.clear(room:room.id)
        try await refresh()
    }
    func modelList(_ provider:String) async throws -> [ModelChoice] {
        struct Reply: Decodable { let models:[ModelChoice] }
        return try JSONDecoder().decode(Reply.self,from:try await request("/api/models/"+provider)).models
    }
    func openDirectory(_ path:String) { NSWorkspace.shared.open(URL(fileURLWithPath:path,isDirectory:true)) }
    func selectDirectory(current:String)->String? {
        let panel=NSOpenPanel()
        panel.title=L("选择群工作目录");panel.prompt=L("使用此目录");panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
        if !current.isEmpty{panel.directoryURL=URL(fileURLWithPath:current,isDirectory:true)}
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
    func changeDirectory(_ room:Room) {
        guard let selected=selectDirectory(current:room.cwd),selected != room.cwd else{return}
        perform{try await self.mutate("directory",["cwd":selected],in:room.id)}
    }
}
