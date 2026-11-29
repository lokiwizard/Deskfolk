import SwiftUI

struct ChatFind: View {
    @EnvironmentObject private var store: Workspace
    let room: Int
    let fullHistory: Bool
    let close: () -> Void
    @State private var text = ""
    @State private var position = 0
    @State private var results: MessageHits?
    @State private var resultPage = -1
    @State private var issue = ""
    private struct Lookup: Equatable { let text:String; let full:Bool; let page:Int }
    private var key: Lookup { Lookup(text:text.trimmingCharacters(in:.whitespacesAndNewlines),full:fullHistory,page:position/100) }

    var body: some View {
        HStack(spacing: 8) {
            ConversationSearchField(text:Binding(get:{text},set:{ value in
                let previous=key.text;text=value
                if key.text != previous {reset()}
            }),move:move,close:close).frame(height:24)
            if !issue.isEmpty { Text(issue).officeFont(.caption).foregroundStyle(.secondary).lineLimit(1).help(issue) }
            else if let results { Text(results.total==0 ? L("没有匹配的消息") : "\(position+1)/\(results.total)").officeFont(.caption).monospacedDigit().foregroundStyle(.secondary) }
            ControlGroup {
                Button { move(-1) } label: { Image(systemName:"chevron.up") }.help(L("上一条匹配")).accessibilityLabel(L("上一条匹配")).keyboardShortcut(.return,modifiers:.shift)
                Button { move(1) } label: { Image(systemName:"chevron.down") }.help(L("下一条匹配")).accessibilityLabel(L("下一条匹配"))
            }.controlSize(.small).disabled((results?.total ?? 0)<2)
            Button(L("完成"),action:close).controlSize(.small)
        }.padding(.horizontal,16).padding(.vertical,7).background(Office.sidebar)
        .onExitCommand(perform:close)
        .onChange(of:fullHistory) { _,_ in reset() }
        .task(id:key) {
            let lookup=key
            guard !lookup.text.isEmpty else{return}
            guard lookup.text.unicodeScalars.count<=200 else {issue=L("最多输入 200 个字符");return}
            do {
                if results==nil {try await Task.sleep(for:.milliseconds(160))}
                let found=try await store.find(lookup.text,in:room,full:lookup.full,offset:lookup.page*100,anchor:results?.anchor ?? 0)
                guard !Task.isCancelled,key==lookup,store.currentRoom?.id==room else{return}
                results=found;resultPage=lookup.page;issue="";showCurrent()
            } catch {if !Task.isCancelled && key==lookup {issue=error.localizedDescription}}
        }
    }
    private func reset() { position=0;results=nil;resultPage = -1;issue="";if store.focusedMessage != nil {store.focusedMessage=nil} }
    private func move(_ step:Int) {
        guard let total=results?.total,total>0 else{return}
        position=(position+step+total)%total
        if resultPage==position/100 { showCurrent() }
    }
    private func showCurrent() {
        guard let hits=results?.ids,hits.indices.contains(position%100) else{return}
        let message=hits[position%100]
        store.focusedMessage=message
        store.perform { try await store.locate(message,in:room) }
    }
}

private final class ConversationSearchControl: NSSearchField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {return}
        DispatchQueue.main.async { [weak self,weak window] in
            if let self,let window,self.window===window {window.makeFirstResponder(self)}
        }
    }
}

private struct ConversationSearchField: NSViewRepresentable {
    @Binding var text:String
    let move:(Int)->Void
    let close:()->Void
    final class Coordinator:NSObject,NSSearchFieldDelegate {
        var field:ConversationSearchField
        init(_ field:ConversationSearchField){self.field=field}
        func controlTextDidChange(_ note:Notification) {
            guard let control=note.object as? NSSearchField,(control.currentEditor() as? NSTextView)?.hasMarkedText() != true else{return}
            field.text=control.stringValue
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
            guard !textView.hasMarkedText() else{return false}
            switch command {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
                field.move(NSApp.currentEvent?.modifierFlags.contains(.shift)==true ? -1:1);return true
            case #selector(NSResponder.cancelOperation(_:)):field.close();return true
            default:return false
            }
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSSearchField {
        let field=ConversationSearchControl();field.delegate=context.coordinator
        field.placeholderString=L("查找群内消息");field.setAccessibilityLabel(L("查找群内消息"))
        field.setContentHuggingPriority(.defaultLow,for:.horizontal)
        return field
    }
    func updateNSView(_ field:NSSearchField,context:Context){
        context.coordinator.field=self
        if field.stringValue != text,(field.currentEditor() as? NSTextView)?.hasMarkedText() != true {field.stringValue=text}
    }
}
