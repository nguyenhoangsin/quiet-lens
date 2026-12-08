import AppKit
import SwiftUI

/// Small Markdown renderer for model output: block layout is handled by SwiftUI,
/// while Foundation parses inline emphasis, code, and links inside each block.
struct MarkdownTextView: View {
    let markdown: String
    var fontSize: CGFloat = 14

    var body: some View {
        let blocks = Self.parse(markdown)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(blocks.indices, id: \.self) { index in
                blockView(blocks[index])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(.system(size: headingSize(level), weight: .semibold))
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 5 : 2)
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: fontSize))
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .padding(.leading, CGFloat(depth) * 15)
        case .numbered(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker).foregroundStyle(.secondary).monospacedDigit()
                Text(inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .padding(.leading, CGFloat(depth) * 15)
        case .quote(let text):
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5).fill(.teal.opacity(0.65)).frame(width: 3)
                Text(inline(text))
                    .font(.system(size: fontSize))
                    .italic()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textSelection(.enabled)
            .padding(.leading, 3)
        case .code(let text):
            Text(text)
                .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.55),
                            in: RoundedRectangle(cornerRadius: 8))
        case .divider:
            Rectangle().fill(.quaternary).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        max(fontSize, fontSize + CGFloat(3 - min(level, 3)) * 2)
    }

    private func inline(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source)) ?? AttributedString(source)
    }

    private enum Block {
        case heading(Int, String)
        case paragraph(String)
        case bullet(Int, String)
        case numbered(Int, String, String)
        case quote(String)
        case code(String)
        case divider
    }

    private static func parse(_ source: String) -> [Block] {
        var blocks: [Block] = []
        var paragraphLines: [String] = []
        var codeLines: [String] = []
        var insideCodeFence = false

        func flushParagraph() {
            let text = paragraphLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraphLines = []
        }

        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") {
                flushParagraph()
                if insideCodeFence {
                    blocks.append(.code(codeLines.joined(separator: "\n")))
                    codeLines = []
                    insideCodeFence = false
                } else {
                    insideCodeFence = true
                }
                continue
            }
            if insideCodeFence {
                codeLines.append(rawLine)
                continue
            }
            if line.isEmpty {
                flushParagraph()
                continue
            }

            let headingMarks = line.prefix(while: { $0 == "#" }).count
            if (1...6).contains(headingMarks), line.dropFirst(headingMarks).first == " " {
                flushParagraph()
                blocks.append(.heading(headingMarks, String(line.dropFirst(headingMarks + 1))))
                continue
            }
            if ["---", "***", "___"].contains(line.replacingOccurrences(of: " ", with: "")) {
                flushParagraph()
                blocks.append(.divider)
                continue
            }

            let leadingSpaces = rawLine.prefix(while: { $0 == " " }).count
            let depth = min(6, leadingSpaces / 2)
            if let content = bulletContent(in: line) {
                flushParagraph()
                blocks.append(.bullet(depth, content))
                continue
            }
            if let item = numberedContent(in: line) {
                flushParagraph()
                blocks.append(.numbered(depth, item.marker, item.content))
                continue
            }
            if line.hasPrefix(">") {
                flushParagraph()
                let content = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                blocks.append(.quote(content))
                continue
            }

            if paragraphLines.isEmpty, appendContinuation(line, to: &blocks) { continue }
            paragraphLines.append(line)
        }

        flushParagraph()
        if insideCodeFence { blocks.append(.code(codeLines.joined(separator: "\n"))) }
        return blocks
    }

    private static func bulletContent(in line: String) -> String? {
        guard let first = line.first, ["-", "*", "+"].contains(first),
              line.dropFirst().first?.isWhitespace == true else { return nil }
        return String(line.dropFirst(2))
    }

    private static func numberedContent(in line: String) -> (marker: String, content: String)? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let separator = rest.first, separator == "." || separator == ")",
              rest.dropFirst().first?.isWhitespace == true else { return nil }
        return (String(digits) + String(separator), String(rest.dropFirst(2)))
    }

    private static func appendContinuation(_ line: String, to blocks: inout [Block]) -> Bool {
        guard let last = blocks.last else { return false }
        switch last {
        case .bullet(let depth, let text):
            blocks[blocks.count - 1] = .bullet(depth, text + " " + line)
            return true
        case .numbered(let depth, let marker, let text):
            blocks[blocks.count - 1] = .numbered(depth, marker, text + " " + line)
            return true
        case .quote(let text):
            blocks[blocks.count - 1] = .quote(text + " " + line)
            return true
        default:
            return false
        }
    }
}
