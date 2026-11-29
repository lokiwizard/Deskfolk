import Foundation
import SwiftUI

/// Interpret presentation only. The stored conversation, file bytes and CLI context keep their source text.
enum ChatMessageText {
    private static let punctuationBeforeClosingBold = try! NSRegularExpression(
        pattern: #"\\.|(?<!`)(`+)(?!`).*?(?<!`)\1(?!`)|(?<![\\*])\*\*([^*`\n]+?)([：。，、！？；]+)\*\*(?=[\p{L}\p{N}])"#
    )

    static func render(_ source: String) -> AttributedString {
        guard source.contains(where: { "*_`~#&[-".contains($0) }) else { return AttributedString(source) }
        let lines = source.components(separatedBy: "\n")
        var result = AttributedString()
        var fence: Substring?
        var firstLine = true
        for line in lines {
            let trimmed = line.drop(while: { $0 == " " })
            let marker = trimmed.prefix { $0 == trimmed.first }
            let isFence = (marker.first == "`" || marker.first == "~") && marker.count >= 3 &&
                line.count - trimmed.count <= 3
            if let open = fence {
                if isFence, marker.first == open.first, marker.count >= open.count,
                   trimmed.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
                    fence = nil
                    continue
                }
            } else if isFence, marker.first == "~" || !trimmed.dropFirst(marker.count).contains("`") {
                fence = marker
                continue
            }
            if !firstLine { result += AttributedString("\n") }
            firstLine = false
            if fence != nil {
                var code = AttributedString(line)
                code.inlinePresentationIntent = .code
                result += code
            } else {
                result += prose(line)
            }
        }
        return result
    }

    private static func prose(_ line: String) -> AttributedString {
        var source = line
        let trimmed = line.drop(while: { $0 == " " })
        let heading = trimmed.prefix(while: { $0 == "#" })
        let isHeading = (1...6).contains(heading.count) && trimmed.dropFirst(heading.count).first == " "
        if isHeading {
            source = String(trimmed.dropFirst(heading.count + 1))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            source = String(line.prefix(while: { $0 == " " })) + "• " + trimmed.dropFirst(2)
        }
        // CommonMark leaves **更新：**已完成 literal because punctuation precedes the closing
        // delimiter. Move that punctuation outside the emphasis without changing the visible text.
        if source.contains("**") {
            let original = source as NSString
            let matches = punctuationBeforeClosingBold.matches(in: source, range:NSRange(location:0, length:original.length))
            let adjusted = NSMutableString(string:source)
            for match in matches.reversed() where match.range(at: 2).location != NSNotFound {
                let words = original.substring(with:match.range(at: 2))
                let punctuation = original.substring(with:match.range(at: 3))
                adjusted.replaceCharacters(in:match.range, with:"**" + words + "**" + punctuation)
            }
            source = adjusted as String
        }
        var value = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(source)
        for run in value.runs {
            if let link = run.link, !["http","https","mailto"].contains(link.scheme?.lowercased() ?? "") {
                value[run.range].link = nil
            }
            if isHeading {
                value[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            }
        }
        return value
    }

    static func plain(_ source: String) -> String { String(render(source).characters) }
}
