import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

enum AttachmentKind {
    case text, office, spreadsheet, image, pdf, media

    init(_ filename: String) {
        let ext = (filename as NSString).pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        if type?.conforms(to: .image) == true { self = .image }
        else if type?.conforms(to: .pdf) == true { self = .pdf }
        else if type?.conforms(to: .spreadsheet) == true || ["csv", "tsv", "xls", "xlsx", "ods"].contains(ext) { self = .spreadsheet }
        else if type?.conforms(to: .presentation) == true || ["doc", "docx", "docm", "odt", "rtf", "pages", "ppt", "pptx"].contains(ext) { self = .office }
        else if type?.conforms(to: .audiovisualContent) == true { self = .media }
        else { self = .text }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.text"
        case .office, .pdf: return "doc.richtext"
        case .spreadsheet: return "tablecells"
        case .image: return "photo"
        case .media: return "play.rectangle"
        }
    }
}

enum AttachmentPreview {
    case text(source: String, markup: String?)
    case quickLook

    init(name: String, bytes: Data) {
        // Hand large files to the system renderer instead of constructing a large NSTextView/Markdown tree.
        guard AttachmentKind(name) == .text, bytes.count <= 2 * 1024 * 1024,
              !bytes.contains(0), let source = String(data: bytes, encoding: .utf8) else {
            self = .quickLook
            return
        }
        self = .text(source: source, markup: MarkdownReport.supports(name) ? try? MarkdownReport.body(source) : nil)
    }
}

@MainActor final class FilePreviewWindows: NSObject, NSWindowDelegate {
    private final class ReaderWindow: NSWindow {
        var inFullScreenTransition = false
        var discarded = false
    }
    private var openFiles: [Int: (room: Int, window: ReaderWindow)] = [:]

    func open(_ document: Document, roomTitle: String, author: String, store: Workspace) {
        if let entry = openFiles[document.id], entry.room == document.room {
            if entry.window.isMiniaturized { entry.window.deminiaturize(nil) }
            entry.window.makeKeyAndOrderFront(nil)
            return
        }
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let window = ReaderWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false, screen: screen)
        window.title = document.name
        window.subtitle = roomTitle
        window.identifier = NSUserInterfaceItemIdentifier("file-preview-\(document.room)-\(document.id)")
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.delegate = self
        let view = FilePreview(document: document, author: author, load: { [weak store] in
            guard let store else { throw APIError(message: L("调度器未连接")) }
            return try await store.request("/api/rooms/\(document.room)/files/\(document.id)")
        }, close: { [weak window] in window?.performClose(nil) })
        let hosting = NSHostingView(rootView: view.modifier(WorkspaceTypography()).tint(Office.accent))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.contentMinSize = NSSize(width: 440, height: 300)
        window.setContentSize(NSSize(width: min(1040, area.width * 0.9), height: min(760, area.height * 0.82)))
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))
        openFiles[document.id] = (document.room, window)
        window.makeKeyAndOrderFront(nil)
    }

    func closeDeleted(in snapshot: Snapshot, files: [Int: Document]) {
        for (id, entry) in openFiles {
            if (snapshot.room?.id == entry.room && files[id] == nil) || !snapshot.rooms.contains(where: { $0.id == entry.room }) {
                let window = entry.window
                window.discarded = true
                window.contentView?.isHidden = true
                finishDiscard(window)
            }
        }
    }

    func closeAll() {
        for entry in openFiles.values { entry.window.close() }
    }

    // AppKit can order a window back in when a full-screen animation completes.
    // Hide deleted content immediately and finish closing it once that transition has settled.
    private func finishDiscard(_ window: ReaderWindow) {
        guard window.discarded, !window.inFullScreenTransition else { return }
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        else { window.close() }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        (notification.object as? ReaderWindow)?.inFullScreenTransition = true
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        (notification.object as? ReaderWindow)?.inFullScreenTransition = true
    }
    func windowDidEnterFullScreen(_ notification: Notification) { didTransition(notification) }
    func windowDidExitFullScreen(_ notification: Notification) { didTransition(notification) }

    private func didTransition(_ notification: Notification) {
        guard let window = notification.object as? ReaderWindow else { return }
        window.inFullScreenTransition = false
        DispatchQueue.main.async { [weak self, weak window] in
            if let window { self?.finishDiscard(window) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = openFiles.first(where: { $0.value.window === window })?.key else { return }
        openFiles.removeValue(forKey: id)
    }
}

private struct FilePreview: View {
    let document: Document
    let author: String
    let load: () async throws -> Data
    let close: () -> Void
    @State private var content: AttachmentPreview?
    @State private var showSource = false
    @State private var loadError: String?
    @State private var exportError: String?

    var body: some View {
        VStack(spacing: 0) {
            if case .text(_, .some) = content {
                HStack {
                    Spacer()
                    Picker(L("显示方式"), selection: $showSource) {
                        Text(L("预览")).tag(false)
                        Text(L("源码")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 158)
                    Spacer()
                }.padding(.vertical, 8)
                Divider()
            }
            Group {
                if case .text(let text, let markup) = content {
                    if !showSource, let markup { ReportReader(markup:markup) }
                    else { DocumentText(text:text, name:document.name) }
                } else if case .quickLook = content {
                    SystemFilePreview(url: URL(fileURLWithPath: document.path))
                } else if let loadError {
                    Text(loadError).foregroundStyle(.secondary).textSelection(.enabled).padding()
                } else {
                    ProgressView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                Text(author + " · " + fileSize(document.size) + " · SHA-256 " + document.sha.prefix(12))
                    .officeFont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: document.path)]) }
                Button(L("导出…"), action: export).disabled(content == nil)
                Button(L("关闭"), action: close).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .task {
            do {
                let bytes = try await load()
                try Task.checkCancellation()
                let name = document.name
                let prepared = await Task.detached(priority: .userInitiated) {
                    AttachmentPreview(name: name, bytes: bytes)
                }.value
                try Task.checkCancellation()
                content = prepared
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
        .alert(L("操作未完成"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button(L("好")) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func export() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = document.name
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            Task {
                do { try await exportAttachment(load: load, to: url) }
                catch { exportError = error.localizedDescription }
            }
        }
    }
}

func exportAttachment(load: () async throws -> Data, to url: URL) async throws {
    let bytes = try await load()
    try await Task.detached(priority: .userInitiated) { try bytes.write(to: url, options: .atomic) }.value
}

private struct SystemFilePreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

private struct DocumentText: NSViewRepresentable {
    @Environment(\.interfaceTypography) private var typography
    let text: String
    let name: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 24, height: 20)
        view.setAccessibilityLabel(name)
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let font = typography.native(14, monospaced: true)
        if view.font != font { view.font = font }
    }
}
