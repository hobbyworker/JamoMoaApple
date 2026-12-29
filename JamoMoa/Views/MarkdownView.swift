import SwiftUI

/// Minimal SwiftUI markdown renderer — block-level structure handled by a
/// hand-rolled line parser, inline markdown (bold, italic, links) delegated to
/// `AttributedString(markdown:)`.
///
/// **Why hand-roll instead of using `AttributedString(markdown:options:.full)`
/// alone?** The system parser does recognize block-level constructs (headings,
/// code blocks, lists) and tags the runs with `presentationIntent`, but
/// `Text(AttributedString)` does *not* style those tags visually — headings
/// render as plain paragraph text. To get a proper typographic hierarchy
/// (large h2, body paragraph, monospaced code-block-on-tinted-background) we
/// need to map block types to SwiftUI views and lay them out ourselves. A
/// dependency-free ~100-line parser does the job for the small markdown
/// dialect JamoMoa actually authors (currently only `Licenses-*.md`).
///
/// Supported block constructs:
/// - `## ` / `### ` headings
/// - Fenced code blocks (` ``` `…` ``` `)
/// - `---` horizontal rules
/// - Paragraphs (consecutive non-blank lines joined with a space, then
///   parsed for inline markdown via `AttributedString(markdown:)`)
///
/// Deliberately *unsupported*: lists, blockquotes, tables, images, h1.
/// Adding any of these is a 5-10 line addition to ``Block`` + ``parse()`` +
/// ``view(for:)``, but they're not needed yet — and a half-baked feature is
/// worse than a missing one.
struct MarkdownView: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(parse().enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Block model

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(AttributedString)
        case codeBlock(String)
        case rule
    }

    // MARK: - Parsing

    private func parse() -> [Block] {
        let lines = markdown.components(separatedBy: "\n")
        var result: [Block] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]

            // Fenced code block — consume everything up to the closing fence.
            // Trailing language hint (``` swift) is ignored; we don't syntax
            // highlight.
            if line.hasPrefix("```") {
                index += 1
                var code: [String] = []
                while index < lines.count, !lines[index].hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1 // skip the closing fence (or end of file)
                result.append(.codeBlock(code.joined(separator: "\n")))
                continue
            }

            // Headings.
            if line.hasPrefix("### ") {
                result.append(.heading(level: 3, text: String(line.dropFirst(4))))
                index += 1
                continue
            }
            if line.hasPrefix("## ") {
                result.append(.heading(level: 2, text: String(line.dropFirst(3))))
                index += 1
                continue
            }

            // Horizontal rule (a line of three or more dashes, nothing else).
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.count >= 3, trimmed.allSatisfy({ $0 == "-" }) {
                result.append(.rule)
                index += 1
                continue
            }

            // Blank — paragraph separator.
            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Paragraph: gather consecutive non-blank, non-block-prefix lines,
            // join with space (markdown's soft-wrap behavior), then hand to
            // AttributedString for inline parsing (bold / italic / links).
            var paragraph: [String] = [line]
            index += 1
            while index < lines.count {
                let next = lines[index]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                let isBlockStart = next.hasPrefix("## ") || next.hasPrefix("### ")
                    || next.hasPrefix("```") || (nextTrimmed.count >= 3
                                                 && nextTrimmed.allSatisfy { $0 == "-" })
                if nextTrimmed.isEmpty || isBlockStart { break }
                paragraph.append(next)
                index += 1
            }
            let joined = paragraph.joined(separator: " ")
            let attributed = (try? AttributedString(markdown: joined))
                ?? AttributedString(joined)
            result.append(.paragraph(attributed))
        }

        return result
    }

    // MARK: - Rendering

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            heading(level: level, text: text)
        case .paragraph(let attributed):
            Text(attributed)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .codeBlock(let code):
            Text(verbatim: code)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                // A fill that tints over whatever is behind it: the text background's own colour is the sheet's in
                // light mode, and the block had no edge there.
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(nsColor: .quaternarySystemFill))
                )
        case .rule:
            Divider()
        }
    }

    @ViewBuilder
    private func heading(level: Int, text: String) -> some View {
        switch level {
        case 2:
            Text(verbatim: text)
                .font(.title2.weight(.semibold))
                .padding(.top, 6)
        case 3:
            Text(verbatim: text)
                .font(.title3.weight(.semibold))
                .padding(.top, 4)
        default:
            Text(verbatim: text)
                .font(.headline)
        }
    }
}
