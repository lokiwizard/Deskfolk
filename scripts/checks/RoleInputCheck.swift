import AppKit
import SwiftUI

@MainActor private final class Draft: ObservableObject {
    @Published var title = "数据分析师"
    @Published var text = "负责复核\n交付记录"
    @Published var updates = 0
}

private struct FormUnderTest: View {
    @ObservedObject var draft: Draft
    var body: some View {
        VStack(alignment: .leading) {
            Text("编辑部 · \(draft.updates)")
            RoleField(title: $draft.title, role: $draft.text)
        }.padding().frame(width: 470, height: 250)
    }
}

@MainActor private final class InputCheck: NSObject, NSApplicationDelegate {
    let draft = Draft()
    let store = Workspace()
    var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do { try await run(); print("PASS native composition, responder, selection, commit, multiline and replacement") }
            catch { FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8)); exit(1) }
            NSApp.terminate(nil)
        }
    }

    func textEditor(in view: NSView) -> NSTextView? {
        if let editor = view as? NSTextView, !editor.isFieldEditor { return editor }
        return view.subviews.lazy.compactMap { self.textEditor(in: $0) }.first
    }

    func run() async throws {
        let host = NSHostingView(rootView: FormUnderTest(draft: draft).environmentObject(store))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 250), styleMask: [.titled,.closable], backing: .buffered, defer: false)
        window.contentView = host
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(350))
        guard let editor = textEditor(in: host), window.makeFirstResponder(editor) else { throw APIError(message:"editor did not receive focus") }
        let automatic = NSRange(location: NSNotFound, length: 0)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        for fragment in ["s", "sh", "shu", "shuj", "shuju"] {
            editor.setMarkedText(fragment, selectedRange: NSRange(location: fragment.utf16.count, length: 0), replacementRange: automatic)
            let marked = editor.markedRange(), selection = editor.selectedRange()
            for _ in 0..<2 {
                draft.updates += 1
                store.data = Snapshot()
                try await Task.sleep(for: .milliseconds(180))
                guard textEditor(in:host) === editor, window.firstResponder === editor, editor.hasMarkedText(),
                      editor.markedRange() == marked, editor.selectedRange() == selection,
                      (editor.string as NSString).substring(with: marked) == fragment else { throw APIError(message:"marked range or focus lost during \(fragment)") }
            }
            guard draft.text == "负责复核\n交付记录" else { throw APIError(message:"uncommitted marked text entered the draft") }
        }
        editor.insertText("数据", replacementRange: automatic)
        try await Task.sleep(for: .milliseconds(80))
        guard draft.text == "负责数据复核\n交付记录", editor.selectedRange() == NSRange(location:4,length:0), !editor.hasMarkedText() else {throw APIError(message:"commit or caret mismatch")}
        editor.setSelectedRange(NSRange(location:4,length:2))
        editor.setMarkedText("koujing", selectedRange:NSRange(location:7,length:0), replacementRange:automatic)
        editor.insertText("口径",replacementRange:automatic)
        try await Task.sleep(for:.milliseconds(80))
        guard draft.text == "负责数据口径\n交付记录", editor.selectedRange().location == 6 else {throw APIError(message:"selection replacement mismatch")}
        editor.setSelectedRange(NSRange(location:4,length:2))
        editor.setMarkedText("kou",selectedRange:NSRange(location:3,length:0),replacementRange:automatic)
        editor.setMarkedText("",selectedRange:NSRange(location:0,length:0),replacementRange:automatic)
        if editor.hasMarkedText() { editor.unmarkText() }
        let cancelled=editor.string
        draft.updates+=1
        try await Task.sleep(for:.milliseconds(80))
        guard draft.text==cancelled,editor.string==cancelled else {throw APIError(message:"cancelled composition was restored after refresh")}
        draft.text=""
        try await Task.sleep(for:.milliseconds(80))
        if let clip=editor.enclosingScrollView?.contentView {
            guard editor.frame.height+1>=clip.bounds.height else {throw APIError(message:"empty editor does not cover input surface")}
        }
        draft.text = "校对文件\n记录口径。"
        try await Task.sleep(for:.milliseconds(80))
        guard editor.string == draft.text, window.firstResponder === editor else {throw APIError(message:"generated draft replacement lost focus")}
        #if WORKROOM_PAGES
        editor.setMarkedText("pin",selectedRange:NSRange(location:3,length:0),replacementRange:automatic)
        guard !RoleTextView.canSubmit else{throw APIError(message:"shortcut could submit a partial composition")}
        draft.text="明确采用的新草稿"
        try await Task.sleep(for:.milliseconds(100))
        guard !editor.hasMarkedText(),editor.string==draft.text,draft.text=="明确采用的新草稿" else{throw APIError(message:"accepted draft lost during composition")}
        #endif
    }
}

@main struct RoleInputCheck {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = InputCheck()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
