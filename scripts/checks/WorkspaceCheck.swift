import AppKit
import Combine
import SwiftUI

/// Run inside a copy of the app with --data-dir pointing to a disposable benchmark fixture.
@main struct WorkspaceCheck: App {
    @StateObject private var workspace = Workspace()
    var body: some Scene {
        Window(productName, id: "qa-workspace") {
            RootView().environmentObject(workspace).task {
                do { try await check(); workspace.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8)); workspace.shutdown(); exit(1) }
            }
        }.defaultSize(width: 1180, height: 750).windowToolbarStyle(.unifiedCompact(showsTitle: false))
    }
    @MainActor func check() async throws {
        guard CommandLine.arguments.contains("--data-dir") else {throw APIError(message:"test requires its own workspace")}
        await workspace.start()
        guard workspace.ready,workspace.data.rooms.count==12,let window=NSApp.windows.first(where:{$0.isVisible}) else {throw APIError(message:"fixture could not open \(workspace.serviceIssue)")}
        let rooms=workspace.data.rooms.sorted {$0.id<$1.id}
        var timings=[Double]()
        for room in rooms.prefix(6) {
            let begin=ProcessInfo.processInfo.systemUptime
            workspace.selection = .room(room.id)
            for _ in 0..<300 where workspace.currentRoom?.id != room.id {try await Task.sleep(for:.milliseconds(5))}
            guard workspace.currentRoom?.id==room.id else{throw APIError(message:"group failed to load")}
            await Task.yield();window.contentView?.layoutSubtreeIfNeeded();window.displayIfNeeded()
            timings.append((ProcessInfo.processInfo.systemUptime-begin)*1000)
        }
        let ordered=timings.sorted()
        print("Native selection to first post-load window layout, milliseconds: \(timings); median \((ordered[2]+ordered[3])/2)")
        #if WORKROOM_PAGES
        let room=rooms[5].id
        let initialCount = Workspace.recentMessageCount
        guard workspace.messages.count==initialCount else{throw APIError(message:"native initial page was not bounded")}
        try await Task.sleep(for:.seconds(1));try await workspace.refresh()
        var updates=0
        let subscription=workspace.$data.dropFirst().sink {_ in updates+=1}
        for _ in 0..<12 {try await workspace.refresh()}
        guard updates==0 else{throw APIError(message:"idle refresh published \(updates) snapshots")}
        try await workspace.loadEarlier(in:room)
        guard workspace.messages.count==initialCount+80 else{throw APIError(message:"incorrect history page")}
        let origin=workspace.messages[0].id
        _=try await workspace.request("/api/rooms/\(room)/message",["body":"Native QA update", "post_only":true]);try await workspace.refresh()
        guard workspace.messages.count==initialCount+81,workspace.messages.first?.id==origin else{throw APIError(message:"history lost on a live update")}
        let raw=try await workspace.request("/api/state?room=\(room)")
        let all=try JSONDecoder().decode(Snapshot.self,from:raw)
        guard let deep=all.messages?.first?.id else{throw APIError(message:"missing history")}
        workspace.focusedMessage=deep
        try await workspace.refresh()
        guard workspace.messages.first?.id==deep,workspace.messages.count<=80,workspace.data.nextMessage != nil else{throw APIError(message:"unchanged-state jump to older message failed")}
        let currentDraft=workspace.draft(in:room);currentDraft.text="only in group six";currentDraft.recipient="note"
        try await workspace.loadLater(in:room)
        guard workspace.messages.count==160 else {throw APIError(message:"forward paging failed")}
        try await workspace.latest(in:room)
        guard workspace.messages.last?.body=="Native QA update",workspace.data.nextMessage==nil else {throw APIError(message:"latest window mismatch")}
        let hits=try await workspace.find("第 12 条",in:room,full:false,offset:0,anchor:0)
        guard hits.total==1 else{throw APIError(message:"native search did not find the older row")}
        workspace.selection = .room(rooms[0].id)
        for _ in 0..<300 where workspace.currentRoom?.id != rooms[0].id {try await Task.sleep(for:.milliseconds(5))}
        guard workspace.messages.count==initialCount,workspace.messages.allSatisfy({$0.id<deep}) else{throw APIError(message:"cross-room history leak")}
        guard workspace.draft(in:rooms[0].id).text.isEmpty,workspace.draft(in:room).text=="only in group six",workspace.draft(in:room).recipient=="note" else{throw APIError(message:"drafts not scoped to room")}
        let searchHost=NSHostingView(rootView:ChatFind(room:rooms[0].id,fullHistory:false,close:{}).environmentObject(workspace))
        let searchWindow=NSWindow(contentRect:NSRect(x:40,y:40,width:520,height:60),styleMask:[.titled],backing:.buffered,defer:false)
        searchWindow.contentView=searchHost;searchWindow.makeKeyAndOrderFront(nil)
        defer {searchWindow.orderOut(nil)}
        try await Task.sleep(for:.milliseconds(100))
        func searchControl(in view:NSView)->NSSearchField? {
            if let field=view as? NSSearchField {return field}
            for child in view.subviews {if let field=searchControl(in:child){return field}}
            return nil
        }
        guard let field=searchControl(in:searchHost),let editor=field.currentEditor(),searchWindow.firstResponder===editor else{throw APIError(message:"find did not take keyboard focus")}
        withExtendedLifetime(subscription) {}
        print("PASS 12 idle refreshes without publication, native pagination, live merge, unchanged-state deep link and room isolation")
        #endif
    }
}
