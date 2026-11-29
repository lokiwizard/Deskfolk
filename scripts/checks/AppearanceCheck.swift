import AppKit
import SwiftUI
import WebKit

@main struct AppearanceCheck: App {
    @StateObject private var store = Workspace()

    var body: some Scene {
        Window("Appearance check", id: "appearance-check") {
            RootView().environmentObject(store).task {
                do { try await run(); store.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8)); store.shutdown(); exit(1) }
            }
        }.defaultSize(width: 1100, height: 700)
    }

    @MainActor private func run() async throws {
        guard CommandLine.arguments.contains("--data-dir"), ProcessInfo.processInfo.environment["DESKFOLK_OFFLINE_TEST"] == "1" else {
            throw APIError(message:"disposable workspace required")
        }
        await store.start()
        guard let window = NSApp.windows.first(where: { $0.isVisible }), let room = store.data.rooms.first else { throw APIError(message:"missing workspace") }
        NSApp.activate()
        store.selection = .room(room.id)
        try await store.refresh()
        try await Task.sleep(for:.milliseconds(220))
        let system = NSApp.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])!
        let testLight = system == .darkAqua
        let manual: NSAppearance.Name = testLight ? .aqua : .darkAqua
        let first = testLight ? "Light" : "Dark"
        guard let file = store.documents.first(where: { $0.name.hasSuffix(".md") }) else { throw APIError(message:"missing example report") }
        store.preview(file)
        guard let preview = NSApp.windows.first(where:{ $0.isVisible && $0.title == file.name }) else { throw APIError(message:"missing preview") }
        defer { preview.performClose(nil) }
        var web: WKWebView?
        for _ in 0..<150 {
            web = descendants(preview.contentView, WKWebView.self).first
            if let web, (try? await script("document.querySelector('article')!==null", in:web) as? Bool) == true { break }
            try await Task.sleep(for:.milliseconds(30))
        }
        guard let web else { throw APIError(message:"missing report web view") }
        _ = try await script("window.appearanceCheck = 41", in:web)
        window.makeKeyAndOrderFront(nil)
        for (label, expected, inherits) in [(first, manual, false), ("System default", system, true),
                                             ("Dark", NSAppearance.Name.darkAqua, false), ("Light", .aqua, false), ("System default", system, true)] {
            let duration = try activate(label, in:window)
            let changed = ProcessInfo.processInfo.systemUptime
            var painted = false
            for _ in 0..<70 {
                let css = try? await script("getComputedStyle(document.body).backgroundColor", in:web) as? String
                painted = css == (expected == .darkAqua ? "rgb(34, 36, 40)" : "rgb(255, 255, 255)")
                if painted { break }
                try await Task.sleep(for:.milliseconds(12))
            }
            let intact = (try? await script("window.appearanceCheck === 41", in:web) as? Bool) == true
            guard painted, intact, (NSApp.appearance == nil) == inherits,
                  [window, preview].allSatisfy({ $0.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == expected }) else {
                throw APIError(message:"\(label) painted=\(painted) reportPreserved=\(intact) app=\(String(describing:NSApp.appearance?.name)) window=\(window.effectiveAppearance.name)")
            }
            print("PASS \(label) action \(Int(duration * 1000)) ms; report and main window matched without a follow-up click; report check after \(Int((ProcessInfo.processInfo.systemUptime-changed)*1000)) ms.")
        }
    }

    @MainActor private func script(_ source: String, in web: WKWebView) async throws -> Any {
        try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(source, in:nil, in:.defaultClient) { continuation.resume(with:$0) }
        }
    }

    @MainActor private func descendants<T:NSView>(_ view:NSView?, _ type:T.Type) -> [T] {
        guard let view else {return []}
        if let value = view as? T { return [value] }
        return view.subviews.flatMap { descendants($0, type) }
    }

    @MainActor private func activate(_ title:String, in window:NSWindow) throws -> TimeInterval {
        let buttons = descendants(window.contentView, NSPopUpButton.self)
        guard let gear = buttons.filter({ $0.convert($0.bounds,to:nil).midX < 320 }).min(by:{
            $0.convert($0.bounds,to:nil).midY < $1.convert($1.bounds,to:nil).midY
        }) else {throw APIError(message:"missing sidebar menu")}
        var duration: TimeInterval?
        let observer = NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification, object:nil, queue:.main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else {return}
                let timer = Timer(timeInterval:0.02, repeats:false) { _ in
                    MainActor.assumeIsolated {
                        guard let options = menu.item(withTitle:"Appearance")?.submenu else {
                            menu.cancelTrackingWithoutAnimation(); return
                        }
                        options.delegate?.menuNeedsUpdate?(options)
                        let index = options.indexOfItem(withTitle:title)
                        // End native menu tracking as a selected item would, without activating either window.
                        menu.cancelTrackingWithoutAnimation()
                        if index >= 0 {
                            let start = ProcessInfo.processInfo.systemUptime
                            options.performActionForItem(at:index)
                            duration = ProcessInfo.processInfo.systemUptime - start
                        }
                    }
                }
                RunLoop.main.add(timer, forMode:.common)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        gear.performClick(nil)
        guard let duration else { throw APIError(message:"could not select \(title)") }
        return duration
    }
}
