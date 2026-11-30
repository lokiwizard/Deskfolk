import AppKit
import SwiftUI

@MainActor final class ChatInput: ObservableObject {
    weak var editor: RoleTextView?
    @Published private(set) var focused = false
    @Published private(set) var query: String?
    @Published private(set) var highlightedID: Member.ID?
    private var buttonCaret: NSRange?
    private struct Fragment: Equatable {
        let range: NSRange
        let query: String
    }
    private var fragment: Fragment?
    private var dismissed = false
    private static let mention = try! NSRegularExpression(pattern: #"(?<![a-zA-Z0-9_.@＠])[@＠]([^@＠\s]*)\z"#)

    private func token(in editor: NSTextView) -> NSTextCheckingResult? {
        let selection = editor.selectedRange()
        let text = editor.string as NSString
        guard !editor.hasMarkedText(), selection.length == 0, selection.location <= text.length else { return nil }
        let line = text.lineRange(for: selection)
        return Self.mention.firstMatch(in: editor.string, range: NSRange(location: line.location,
            length: selection.location - line.location))
    }

    func refresh() {
        guard let editor else { return }
        let hasFocus = editor.window?.firstResponder === editor
        if focused != hasFocus { focused = hasFocus }
        let current = token(in: editor).map {
            Fragment(range: $0.range, query: (editor.string as NSString).substring(with: $0.range(at: 1)))
        }
        if fragment != current || !hasFocus {
            fragment = current
            dismissed = false
            if highlightedID != nil { highlightedID = nil }
        }
        if !hasFocus || editor.hasMarkedText() || buttonCaret != editor.selectedRange() { buttonCaret = nil }
        let newQuery = hasFocus && !dismissed ? (buttonCaret == nil ? current?.query : "") : nil
        if query != newQuery { query = newQuery }
    }

    func focus() { if let editor { editor.window?.makeFirstResponder(editor) } }

    func toggleMembers() {
        guard let editor else { return }
        focus()
        refresh()
        guard !editor.hasMarkedText() else { return }
        if buttonCaret != nil { dismissMembers(); return }
        buttonCaret = editor.selectedRange()
        dismissed = false
        highlightedID = nil
        refresh()
    }

    private func dismissMembers() {
        buttonCaret = nil
        dismissed = true
        query = nil
        highlightedID = nil
    }

    func matches(in members: [Member]) -> [Member] {
        guard let query else { return [] }
        return query.isEmpty ? members : members.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func highlighted(in members: [Member]) -> Member? {
        members.first { $0.id == highlightedID } ?? members.first
    }

    func handleMemberKey(_ event: NSEvent, members: [Member]) -> Bool {
        guard [125, 126, 36, 76, 53].contains(event.keyCode) else { return false }
        refresh()
        let choices = matches(in: members)
        guard let active = highlighted(in: choices) else { return false }
        switch event.keyCode {
        case 125, 126:
            let index = choices.firstIndex { $0.id == active.id } ?? 0
            let next = min(max(index + (event.keyCode == 125 ? 1 : -1), 0), choices.count - 1)
            highlightedID = choices[next].id
        case 53:
            dismissMembers()
        default:
            if !event.isARepeat { insertMention(active.name) }
        }
        return true
    }

    func insertMention(_ name: String) {
        guard let editor else { return }
        focus()
        if editor.hasMarkedText() { editor.unmarkText() }
        let text = editor.string as NSString
        let fragment = token(in: editor)
        var range = fragment?.range ?? editor.selectedRange()
        guard range.location != NSNotFound, NSMaxRange(range) <= text.length else { return }
        let needsSpace = fragment == nil && range.location > 0 &&
            text.substring(with: text.rangeOfComposedCharacterSequence(at: range.location - 1)).last?.isWhitespace == false
        let end = NSMaxRange(range)
        if end < text.length, text.character(at: end) == 32 { range.length += 1 }
        buttonCaret = nil
        editor.insertText((needsSpace ? " " : "") + "@" + name + " ", replacementRange: range)
        refresh()
    }
}

struct ChatMentionList: View {
    @Environment(\.interfaceTypography) private var typography
    let members: [Member]
    let highlighted: Member.ID?
    let choose: (Member) -> Void
    @State private var hovered: Member.ID?
    private var rowHeight: CGFloat {
        36 + 3 * CGFloat(max(0, typography.size - InterfaceTypography.defaultSize))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(members) { member in
                        Button { choose(member) } label: {
                            HStack(spacing: 8) {
                                MemberIcon(provider: member.provider, avatar: member.avatar, size: 29)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(member.name).officeFont(.callout, weight: .medium)
                                    Text(member.displayRole + " · " + member.displayModel)
                                        .officeFont(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                if highlighted == member.id {
                                    Image(systemName: "return").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                                }
                            }
                            .lineLimit(1).padding(.horizontal, 8).frame(height: rowHeight)
                            .background(highlighted == member.id ? Office.accent.opacity(0.16) :
                                        hovered == member.id ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(member.nameAndModel)
                        .accessibilityLabel(member.nameAndModel)
                        .accessibilityAddTraits(highlighted == member.id ? .isSelected : [])
                        .id(member.id)
                        .onHover { inside in if inside { hovered = member.id } else if hovered == member.id { hovered = nil } }
                    }
                }
            }
            .frame(height: CGFloat(min(members.count, 4)) * rowHeight)
            .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }
}

/// A live reply can remove a selectable row under a stationary pointer. Rebuild the
/// window's cursor map after layout and give the composer controls their own arrow region.
struct ChatActionCursor: NSViewRepresentable {
    var lastMessage: Int? = nil
    var busy = false

    final class Region: NSView {
        var lastMessage: Int?
        var busy = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func resetCursorRects() {
            super.resetCursorRects()
            let rect = bounds.intersection(visibleRect)
            if !rect.isEmpty { addCursorRect(rect, cursor: .arrow) }
        }

        func refreshAfterReply() {
            guard let window, window.isKeyWindow else { return }
            window.contentView?.layoutSubtreeIfNeeded()
            window.resetCursorRects()
            restoreActionCursor(at: window.mouseLocationOutsideOfEventStream)
        }

        func restoreActionCursor(at point: NSPoint) {
            guard let window, window.isKeyWindow,
                  bounds.intersection(visibleRect).contains(convert(point, from: nil)),
                  NSWindow.windowNumber(at: window.convertPoint(toScreen: point), belowWindowWithWindowNumber: 0) == window.windowNumber,
                  NSCursor.current != .arrow else { return }
            NSCursor.arrow.set()
        }
    }

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) {
        guard view.lastMessage != lastMessage || view.busy != busy else { return }
        view.lastMessage = lastMessage
        view.busy = busy
        DispatchQueue.main.async { [weak view] in view?.refreshAfterReply() }
    }
}
