import SwiftUI
import WebKit

/// Foundation parses Markdown into nested block and inline intents, including GFM tables.
enum MarkdownReport {
    static func supports(_ name: String) -> Bool {
        ["md", "markdown", "mdown", "mkd"].contains((name as NSString).pathExtension.lowercased())
    }

    private final class Block {
        let intent: PresentationIntent.IntentType?
        var children = [Block]()
        var inline = ""

        init(_ intent: PresentationIntent.IntentType? = nil) { self.intent = intent }

        func html() -> String {
            if case .table(let columns) = intent?.kind {
                var rows = ""
                for row in children {
                    let header = row.intent?.kind == .tableHeaderRow
                    let tag = header ? "th" : "td"
                    var cells = Array(repeating: "", count: columns.count)
                    for cell in row.children {
                        if case .tableCell(let index) = cell.intent?.kind, cells.indices.contains(index) {
                            cells[index] = cell.inline
                        }
                    }
                    rows += "<tr>"
                    for (cell, column) in zip(cells, columns) {
                        let alignment = column.alignment == .right ? "right" : column.alignment == .center ? "center" : "left"
                        rows += "<\(tag) align=\"\(alignment)\"\(header ? " scope=\"col\"" : "")>\(cell)</\(tag)>"
                    }
                    rows += "</tr>"
                }
                return "<div class=\"table-scroll\"><table>\(rows)</table></div>"
            }
            let body = inline + children.map { $0.html() }.joined()
            switch intent?.kind {
            case .header(let level): return "<h\(level)>\(body)</h\(level)>"
            case .paragraph: return "<p>\(body)</p>"
            case .orderedList: return "<ol>\(body)</ol>"
            case .unorderedList: return "<ul>\(body)</ul>"
            case .listItem(let ordinal): return "<li value=\"\(ordinal)\">\(body)</li>"
            case .codeBlock: return "<pre><code>\(body)</code></pre>"
            case .blockQuote: return "<blockquote>\(body)</blockquote>"
            case .thematicBreak: return "<hr>"
            default: return body
            }
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of:"&", with:"&amp;").replacingOccurrences(of:"<", with:"&lt;")
            .replacingOccurrences(of:">", with:"&gt;").replacingOccurrences(of:"\"", with:"&quot;")
    }

    static func body(_ source: String) throws -> String {
        let parsed = try AttributedString(markdown: source)
        let root = Block()
        var path = [Block]()
        for run in parsed.runs {
            let chain = Array((run.presentationIntent?.components ?? []).reversed())
            let common = zip(path, chain).prefix { $0.0.intent?.identity == $0.1.identity }.count
            path.removeLast(path.count - common)
            for intent in chain.dropFirst(common) {
                let block = Block(intent)
                (path.last ?? root).children.append(block)
                path.append(block)
            }
            let flags = run.inlinePresentationIntent ?? []
            var text = escape(String(parsed[run.range].characters))
            if flags.contains(.lineBreak) { text = "<br>" }
            if flags.contains(.code) { text = "<code>\(text)</code>" }
            if flags.contains(.emphasized) { text = "<em>\(text)</em>" }
            if flags.contains(.stronglyEmphasized) { text = "<strong>\(text)</strong>" }
            if flags.contains(.strikethrough) { text = "<del>\(text)</del>" }
            if let url = run.link, ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") {
                text = "<a href=\"\(escape(url.absoluteString))\">\(text)</a>"
            }
            (path.last ?? root).inline += text
        }
        return root.html()
    }
}

struct ReportReader: NSViewRepresentable {
    let markup: String
    @Environment(\.interfaceTypography) private var typography

    final class Coordinator: NSObject, WKNavigationDelegate {
        var typography: InterfaceTypography?
        var markup: String?
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if action.navigationType == .linkActivated, let url, ["http","https","mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(action.navigationType == .other && url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame:.zero, configuration:config)
        view.navigationDelegate = context.coordinator
        view.setAccessibilityLabel(L("报告预览"))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.typography != typography || context.coordinator.markup != markup else { return }
        context.coordinator.typography = typography
        context.coordinator.markup = markup
        let family = typography.family.unicodeScalars.map { "\\" + String($0.value, radix:16) + " " }.joined()
        let custom = family.isEmpty ? "" : "'\(family)',"
        view.underPageBackgroundColor = .textBackgroundColor
        view.loadHTMLString("""
        <!doctype html><html lang="\(InterfaceLanguage.isEnglish ? "en" : "zh-Hans")"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">
        <style>
        :root{color-scheme:light dark;--paper:#fff;--ink:#262a30;--line:#dce0e3;--shade:#f4f5f6;--link:#365d89}
        @media(prefers-color-scheme:dark){:root{--paper:#222428;--ink:#eceef0;--line:#484c52;--shade:#2c3035;--link:#9bbdea}}
        *{box-sizing:border-box}body{margin:0;background:var(--paper);color:var(--ink);font:\(typography.size + 3)px/1.65 \(custom)-apple-system,BlinkMacSystemFont,sans-serif}
        article{max-width:54rem;margin:auto;padding:clamp(20px,5vw,58px);overflow-wrap:anywhere}article>:first-child{margin-top:0}
        h1,h2,h3,h4,h5,h6{line-height:1.3;letter-spacing:-.02em;margin:1.5em 0 .5em}h1{font-size:1.95em}h2{font-size:1.45em}h3{font-size:1.2em}
        p{margin:.6em 0}ul,ol{padding-left:1.7em}li>p{margin:.18em 0}li>ul,li>ol{margin:.2em 0}
        .table-scroll{max-width:100%;overflow-x:auto;margin:1em 0}table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
        th,td{padding:.5em .75em;border:1px solid var(--line);vertical-align:top;min-width:5em}th{background:var(--shade);font-weight:600}
        code{font: .9em ui-monospace,Menlo,monospace;background:var(--shade);padding:.1em .25em;border-radius:3px}pre{padding:1em;background:var(--shade);overflow:auto;border-radius:6px}pre code{padding:0}
        blockquote{margin:1em 0;border-inline-start:3px solid var(--line);padding-inline-start:1em}hr{border:0;border-top:1px solid var(--line)}a{color:var(--link)}
        </style></head><body><article>\(markup)</article></body></html>
        """, baseURL:nil)
    }
}
