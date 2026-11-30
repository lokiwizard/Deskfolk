import AppKit
import PDFKit
import Quartz
import SwiftUI
import WebKit

/// Run the native test app with --data-dir pointing to a disposable, seeded workspace.
@main struct AttachmentCheck: App {
    @StateObject private var store = Workspace()

    var body: some Scene {
        Window("Deskfolk", id: "attachment-check") {
            RootView().environmentObject(store).task {
                do { try await check(); store.shutdown(); NSApp.terminate(nil) }
                catch { FileHandle.standardError.write(Data("FAIL \(error)\n".utf8)); store.shutdown(); exit(1) }
            }
        }
    }

    @MainActor private func check() async throws {
        guard CommandLine.arguments.contains("--data-dir"), ProcessInfo.processInfo.environment["DESKFOLK_OFFLINE_TEST"] == "1" else {
            throw APIError(message: "Use an isolated data directory and DESKFOLK_OFFLINE_TEST=1")
        }
        await store.start()
        guard let room = store.data.rooms.first else { throw APIError(message: store.serviceIssue) }
        store.selection = .room(room.id)
        try await store.refresh()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let image = NSImage(size: NSSize(width: 128, height: 64), flipped: false) { rect in
            NSColor.systemBlue.setFill(); NSBezierPath(rect: rect).fill()
            return true
        }
        let bitmap = try checked(NSBitmapImageRep(data: try checked(image.tiffRepresentation)))
        let pdf = PDFDocument()
        pdf.insert(try checked(PDFPage(image: image)), at: 0)
        let word = NSAttributedString(string: "Deskfolk attachment")
        let docx = try word.data(from: NSRange(location: 0, length: word.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        let xlsx = try spreadsheet(in: directory)
        let files: [(name: String, bytes: Data)] = [
            ("计划 + A&B.md", Data("# 本周计划\n\n- 检查附件\n".utf8)),
            ("Design brief.docx", docx), ("Budget.xlsx", xlsx),
            ("Review.pdf", try checked(pdf.dataRepresentation())),
            ("Photo.PNG", try checked(bitmap.representation(using: .png, properties: [:]))),
            ("Empty.txt", Data()),
            ("Opaque.bin", Data([0, 255, 0, 128])),
        ]
        for file in files {
            let input = directory.appendingPathComponent(file.name)
            try file.bytes.write(to: input)
            try await store.uploadAttachment(input, to: room.id)
        }
        try await store.refresh()
        for file in files {
            let document = try checked(store.documents.last { $0.name == file.name })
            guard document.room == room.id, store.index.compactPosts.contains(where: { $0.refs.contains(document.id) }) else {
                throw APIError(message: "Missing upload message: " + file.name)
            }
            let rawPath = "/api/rooms/\(room.id)/files/\(document.id)"
            let exported = directory.appendingPathComponent("export-" + file.name)
            try await exportAttachment(load: { try await store.request(rawPath) }, to: exported)
            guard try Data(contentsOf: exported) == file.bytes else { throw APIError(message: "Export changed " + file.name) }
            store.preview(document)
            let window = try checked(NSApp.windows.first { $0.identifier?.rawValue == "file-preview-\(room.id)-\(document.id)" })
            var rendered = false
            for _ in 0..<50 {
                if file.name.hasSuffix(".md") {
                    if let web = find(WKWebView.self, in: window.contentView),
                       (try? await web.evaluateJavaScript("document.querySelector('h1')?.textContent")) as? String == "本周计划" { rendered = true }
                } else if file.name == "Empty.txt" {
                    rendered = find(NSTextView.self, in: window.contentView)?.string == ""
                } else if let quickLook = find(QLPreviewView.self, in: window.contentView) {
                    rendered = quickLook.previewItem?.previewItemURL?.path == document.path
                }
                if rendered { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard rendered else { throw APIError(message: "Preview unavailable for " + file.name) }
            window.performClose(nil)
        }
        print("PASS raw upload, group attachment refs, native previews and byte-exact export for \(files.count) files.")
    }

    private func checked<T>(_ value: T?) throws -> T {
        guard let value else { throw APIError(message: "Missing attachment test resource") }
        return value
    }

    @MainActor private func find<T:NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        return view as? T ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    private func spreadsheet(in directory: URL) throws -> Data {
        let folder = directory.appendingPathComponent("spreadsheet")
        let schemas = "http://schemas.openxmlformats.org"
        let relationships = schemas + "/officeDocument/2006/relationships"
        let sheets = schemas + "/spreadsheetml/2006/main"
        let files = [
            "[Content_Types].xml": """
                <Types xmlns="\(schemas)/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>
                """,
            "_rels/.rels": """
                <Relationships xmlns="\(schemas)/package/2006/relationships"><Relationship Id="rId1" Type="\(relationships)/officeDocument" Target="xl/workbook.xml"/></Relationships>
                """,
            "xl/workbook.xml": """
                <workbook xmlns="\(sheets)" xmlns:r="\(relationships)"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/></sheets></workbook>
                """,
            "xl/_rels/workbook.xml.rels": """
                <Relationships xmlns="\(schemas)/package/2006/relationships"><Relationship Id="rId1" Type="\(relationships)/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
                """,
            "xl/worksheets/sheet1.xml": """
                <worksheet xmlns="\(sheets)"><sheetData><row r="1"><c r="A1"><v>125</v></c></row></sheetData></worksheet>
                """
        ]
        for (name, xml) in files {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(xml.utf8).write(to: url)
        }
        let zip = Process()
        let archive = directory.appendingPathComponent("fixture.xlsx")
        zip.currentDirectoryURL = folder
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", archive.path] + files.keys.sorted()
        try zip.run(); zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw APIError(message: "Could not create spreadsheet fixture") }
        return try Data(contentsOf: archive)
    }
}
