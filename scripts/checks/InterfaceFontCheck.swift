import AppKit
import SwiftUI
import ScreenCaptureKit

@main struct InterfaceFontCheck: App {
    @StateObject private var store = Workspace()

    var body: some Scene {
        Window("Typography check", id: "font-check") {
            RootView().environmentObject(store).task {
                do { try await check(); store.shutdown(); NSApp.terminate(nil) }
                catch {
                    FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8))
                    store.shutdown(); exit(1)
                }
            }
        }.defaultSize(width: 930, height: 590).windowToolbarStyle(.unified(showsTitle: false))
    }

    @MainActor private func check() async throws {
        guard CommandLine.arguments.contains("--data-dir"), Bundle.main.bundleIdentifier?.contains("font-check") == true else {
            throw APIError(message: "isolated test app and data directory required")
        }
        let defaults = UserDefaults.standard
        let family = InterfaceLanguage.code(InterfaceLanguage.selected) == "en" ? "Georgia" : "PingFang SC"
        let relaunch = CommandLine.arguments.contains("--relaunch")
        if !relaunch {
            defaults.removeObject(forKey: InterfaceTypography.familyKey)
            defaults.removeObject(forKey: InterfaceTypography.sizeKey)
        }
        await store.start()
        guard let window = NSApp.windows.first(where: { $0.isVisible }), let room = store.data.rooms.first else {
            throw APIError(message: "workspace unavailable")
        }
        window.setContentSize(NSSize(width: 930, height: 590))
        window.makeKeyAndOrderFront(nil)
        store.selection = .room(room.id)
        try await store.refresh()
        try await Task.sleep(for: .milliseconds(350))
        func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
            guard let view else { return nil }
            if let result = view as? T { return result }
            return view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        guard let editor = find(RoleTextView.self, in: window.contentView) else { throw APIError(message: "missing chat input") }
        if !relaunch {
            store.sheet = .typography
            try await Task.sleep(for: .milliseconds(250))
            guard let sheet = window.attachedSheet, let table = find(NSTableView.self, in: sheet.contentView), table.numberOfRows > 10 else {
                throw APIError(message: "font chooser did not list installed font families")
            }
            func editable(in view:NSView?) -> NSTextField? {
                guard let view else {return nil}
                if let field=view as? NSTextField,field.isEditable {return field}
                return view.subviews.lazy.compactMap { editable(in:$0) }.first
            }
            guard let search=editable(in:sheet.contentView),sheet.makeFirstResponder(search),let input=search.currentEditor() as? NSTextView else {
                throw APIError(message:"font search field unavailable")
            }
            input.insertText(family,replacementRange:NSRange(location:NSNotFound,length:0))
            for _ in 0..<40 where table.numberOfRows != 2 {try await Task.sleep(for:.milliseconds(20))}
            guard table.numberOfRows==2 else {throw APIError(message:"installed font search failed, rows=\(table.numberOfRows)")}
            table.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
            for _ in 0..<40 where defaults.string(forKey:InterfaceTypography.familyKey) != family {try await Task.sleep(for:.milliseconds(20))}
            guard defaults.string(forKey:InterfaceTypography.familyKey)==family else {throw APIError(message:"font row selection did not update settings")}
            defaults.set(18, forKey: InterfaceTypography.sizeKey)
            try await Task.sleep(for: .milliseconds(200))
            store.sheet = nil
            try await Task.sleep(for: .milliseconds(180))
        }
        let settings = InterfaceTypography(family: family, size: 18)
        guard editor.font?.familyName == family, editor.font?.pointSize == 19,
              defaults.string(forKey: InterfaceTypography.familyKey) == family,
              defaults.integer(forKey: InterfaceTypography.sizeKey) == 18,
              settings.native(13, monospaced: true).isFixedPitch else {
            throw APIError(message: "custom family/size/monospaced fallback mismatch, input=\(String(describing: editor.font))")
        }
        for tab in 0..<4 {
            store.tab = tab
            try await Task.sleep(for: .milliseconds(150))
            window.contentView?.layoutSubtreeIfNeeded()
            guard let toolbar=window.toolbar, let host=toolbar.items.first(where:{ toolbar.centeredItemIdentifiers.contains($0.itemIdentifier) })?.view,
                  let tabs=find(NSStackView.self,in:host),
                  let selected=tabs.arrangedSubviews.compactMap({ $0 as? NSButton }).first(where: { $0.tag == tab }),
                  selected.font?.familyName == family, (selected.accessibilityValue() as? NSNumber)?.boolValue == true else {
                throw APIError(message:"group page \(tab) did not adopt \(family)")
            }
            let rect=host.convert(host.bounds,to:nil)
            guard rect.width < window.frame.width-300, abs(rect.midX-window.frame.width/2)<4 else {
                throw APIError(message:"large group tabs clipped or shifted on narrow window")
            }
            if let directory=ProcessInfo.processInfo.environment["WRENHALL_FONT_CAPTURES"], #available(macOS 14.4, *),
               let target=try await SCShareableContent.currentProcess.windows.first(where:{$0.windowID==CGWindowID(window.windowNumber)}) {
                let filter=SCContentFilter(desktopIndependentWindow:target)
                let config=SCStreamConfiguration()
                config.showsCursor=false;config.ignoreShadowsSingleWindow=true
                config.width=Int(target.frame.width*window.backingScaleFactor)
                config.height=Int(target.frame.height*window.backingScaleFactor)
                let bitmap=NSBitmapImageRep(cgImage:try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config))
                let name="\(InterfaceLanguage.code(InterfaceLanguage.selected))-\(tab).png"
                try bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:directory).appendingPathComponent(name))
            }
        }
        guard let member=store.members.first else {throw APIError(message:"missing group member")}
        store.sheet = .roomMember(member)
        try await Task.sleep(for:.milliseconds(300))
        guard let form=window.attachedSheet, let prompt=find(RoleTextView.self,in:form.contentView),
              prompt.font?.familyName==family, prompt.font?.pointSize==settings.native(NSFont.systemFontSize).pointSize else {
            throw APIError(message:"member form did not adopt the chosen font")
        }
        store.sheet=nil
        try await Task.sleep(for:.milliseconds(180))
        if relaunch {
            store.tab=0
            try await Task.sleep(for:.milliseconds(200))
            guard let current=find(RoleTextView.self,in:window.contentView) else {throw APIError(message:"editor missing on re-entry")}
            window.makeFirstResponder(current)
            current.setMarkedText("shuru",selectedRange:NSRange(location:5,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            defaults.set("",forKey:InterfaceTypography.familyKey)
            defaults.set(13,forKey:InterfaceTypography.sizeKey)
            try await Task.sleep(for:.milliseconds(160))
            guard current.hasMarkedText(),current.font?.familyName==family else {throw APIError(message:"font change interrupted input composition")}
            current.unmarkText()
            try await Task.sleep(for:.milliseconds(120))
            guard !current.hasMarkedText(),current.font?.pointSize==14,current.font?.familyName != family else {
                throw APIError(message:"default font did not return after composition")
            }
        }
        print("PASS \(family), 18 pt, four tabs at 930 pt, \(relaunch ? "relaunch + restore during composition" : "live font settings").")
    }
}
