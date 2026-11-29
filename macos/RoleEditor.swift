import AppKit
import SwiftUI

private final class EditorPlaceholder: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The input method owns marked text and its selection until it commits or cancels.
final class RoleTextView: NSTextView, NSTextViewDelegate {
    var commit: (String) -> Void = { _ in }
    private let placeholder = EditorPlaceholder(labelWithString: "")
    var placeholderVisible: Bool { placeholder.superview != nil && !placeholder.isHidden }
    var hint = "" {
        didSet {
            guard hint != oldValue else { return }
            if placeholder.superview == nil {
                placeholder.textColor = .placeholderTextColor
                placeholder.setAccessibilityElement(false)
                placeholder.lineBreakMode = .byTruncatingTail
                addSubview(placeholder)
            }
            placeholder.stringValue = hint
            updatePlaceholder()
        }
    }
    func updatePlaceholder() {
        placeholder.isHidden = hint.isEmpty || !string.isEmpty || hasMarkedText()
        if !placeholder.isHidden { needsLayout = true }
    }
    override func layout() {
        super.layout()
        guard placeholderVisible else { return }
        let left = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0)
        placeholder.frame = NSRect(x: left, y: textContainerInset.height,
                                   width: max(0, bounds.width - 2 * left), height: placeholder.intrinsicContentSize.height)
    }
    weak var chatInput: ChatInput?
    var mentionMembers: [Member] = []
    var submit: (() -> Void)?
    private var chatRefreshPending = false
    private var changingMarkedText = false
    private var desiredFont: NSFont?

    func useFont(_ font: NSFont) {
        desiredFont = font
        applyPendingFont()
    }

    private func applyPendingFont() {
        guard let desiredFont, !changingMarkedText, !hasMarkedText() else { return }
        self.desiredFont = nil
        if font != desiredFont { font = desiredFont }
        if placeholder.font != desiredFont { placeholder.font = desiredFont; needsLayout = true }
    }
    static var canSubmit: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    func textDidChange(_ notification: Notification) { publishCommittedText() }

    private func publishCommittedText() {
        applyPendingFont()
        updatePlaceholder()
        needsDisplay = true
        if !changingMarkedText && !hasMarkedText() { commit(string) }
        scheduleChatRefresh()
    }

    func textViewDidChangeSelection(_ notification: Notification) { scheduleChatRefresh() }
    private func scheduleChatRefresh() {
        guard chatInput != nil, !chatRefreshPending else { return }
        chatRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            self?.chatRefreshPending = false
            self?.chatInput?.refresh()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scheduleChatRefresh() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { scheduleChatRefresh() }
        return accepted
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, !hasMarkedText(), chatInput?.handleMemberKey(event, members: mentionMembers) == true {
            return
        }
        guard let submit, event.keyCode == 36 || event.keyCode == 76, !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        if modifiers.isEmpty || modifiers == .command {
            if !event.isARepeat { submit() }
        } else if modifiers == .shift {
            insertNewline(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
        changingMarkedText = true
        super.setMarkedText(value, selectedRange: selectedRange, replacementRange: replacementRange)
        changingMarkedText = false
        publishCommittedText()
    }

    override func unmarkText() {
        super.unmarkText()
        publishCommittedText()
    }

    override func insertText(_ value: Any, replacementRange: NSRange) {
        super.insertText(value, replacementRange: replacementRange)
        publishCommittedText()
    }


}

private final class RoleScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let editor=documentView as? RoleTextView else { return }
        let viewportHeight=contentSize.height
        if editor.minSize.height != viewportHeight { editor.minSize=NSSize(width:0,height:viewportHeight) }
        if editor.frame.height < viewportHeight {
            editor.setFrameSize(NSSize(width:contentSize.width,height:viewportHeight))
        }
    }
}

struct RoleEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let hint: String
    var chatInput: ChatInput? = nil
    var mentionMembers: [Member] = []
    var submit: (() -> Void)? = nil
    final class Coordinator {
        var committed: String
        var replacing = false
        init(_ text: String) { committed = text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = RoleScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = RoleTextView(frame: scroll.contentView.bounds)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.useFont(context.environment.interfaceTypography.native(chatInput == nil ? NSFont.systemFontSize : 14))
        editor.textColor = .labelColor
        editor.textContainerInset = NSSize(width: 6, height: 7)
        if chatInput != nil {
            editor.textContainerInset = .zero
        }
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = editor
        editor.string = text
        editor.updatePlaceholder()
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? RoleTextView else { return }
        editor.useFont(context.environment.interfaceTypography.native(chatInput == nil ? NSFont.systemFontSize : 14))
        let binding = $text
        let coordinator = context.coordinator
        editor.chatInput = chatInput
        editor.mentionMembers = mentionMembers
        chatInput?.editor = editor
        editor.submit = submit
        editor.commit = { value in
            guard !coordinator.replacing else { return }
            coordinator.committed = value
            if binding.wrappedValue != value { binding.wrappedValue = value }
        }
        editor.setAccessibilityLabel(label)
        if editor.hint != hint { editor.hint = hint; editor.needsDisplay = true }
        guard text != coordinator.committed else { return }
        // Only an explicit external replacement may interrupt composition (e.g. accepting a draft).
        coordinator.replacing = true
        defer { coordinator.committed = text; coordinator.replacing = false }
        if editor.hasMarkedText() {
            editor.inputContext?.discardMarkedText()
            if editor.hasMarkedText() { editor.unmarkText() }
        }
        guard editor.string != text else { return }
        let range = editor.selectedRange()
        let replacement = NSRange(location: 0, length: (editor.string as NSString).length)
        if editor.shouldChangeText(in: replacement, replacementString: text) {
            editor.replaceCharacters(in: replacement, with: text)
            editor.didChangeText()
            let length = (text as NSString).length
            let start = min(range.location, length)
            editor.setSelectedRange(NSRange(location: start, length: min(range.length, length - start)))
        }
    }
}
