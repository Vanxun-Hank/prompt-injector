import AppKit

/// Message text stays verbatim in the model. A partial fence is usable while its tail streams in.
enum CompanionMarkdown {
    enum Block: Equatable {
        case text(String)
        case code(language: String, body: String)
        case table([[String]])
    }

    static func blocks(_ markdown: String) -> [Block] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Block] = [], paragraph: [String] = []
        func flush() {
            while let last = paragraph.last, last.allSatisfy(\.isWhitespace) { paragraph.removeLast() }
            if !paragraph.isEmpty {
                result.append(.text(paragraph.joined(separator: "\n")))
                paragraph.removeAll(keepingCapacity: true)
            }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i], stripped = line.trimmingCharacters(in: .whitespaces)
            if let marker = stripped.first, marker == "`" || marker == "~",
               stripped.prefix(while: { $0 == marker }).count >= 3 {
                flush()
                let fence = stripped.prefix(while: { $0 == marker })
                let language = stripped.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
                i += 1
                let start = i
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence), candidate.allSatisfy({ $0 == marker }) { break }
                    i += 1
                }
                result.append(.code(language: language, body: lines[start..<i].joined(separator: "\n")))
                if i < lines.count { i += 1 }
            } else if i + 1 < lines.count, line.contains("|"), lines[i + 1].contains("|"),
                      let table = tableHeader(line, separator: lines[i + 1]) {
                flush()
                var rows = [table]
                i += 2
                while i < lines.count, lines[i].contains("|") {
                    let next = cells(lines[i])
                    guard next.count == table.count else { break }
                    rows.append(next)
                    i += 1
                }
                result.append(.table(rows))
            } else {
                if !paragraph.isEmpty || !stripped.isEmpty { paragraph.append(line) }
                i += 1
            }
        }
        flush()
        return result
    }

    private static func tableHeader(_ line: String, separator: String) -> [String]? {
        let header = cells(line), dividers = cells(separator)
        guard !header.isEmpty, header.count == dividers.count, dividers.allSatisfy({ cell in
            let dash = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !dash.isEmpty && dash.allSatisfy { $0 == "-" }
        }) else { return nil }
        return header
    }

    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)[...]
        if row.first == "|" { row.removeFirst() }
        if row.last == "|", !row.hasSuffix("\\|") { row.removeLast() }
        var parts = [String](), value = ""
        for character in row {
            if character == "|" {
                if value.last == "\\" { value.removeLast(); value.append(character) }
                else { parts.append(value.trimmingCharacters(in: .whitespaces)); value = "" }
            } else { value.append(character) }
        }
        parts.append(value.trimmingCharacters(in: .whitespaces))
        return parts
    }

    @MainActor static func render(_ block: Block) -> NSAttributedString {
        switch block {
        case let .code(_, body):
            return NSAttributedString(string: body, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), .foregroundColor: Theme.text
            ])
        case let .table(rows):
            let result = NSMutableAttributedString()
            let cells = rows.enumerated().map { index, row in
                row.map { inline($0, size: 14, prominent: index == 0) }
            }
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = 26
            style.tabStops = []
            var x: CGFloat = 0
            for column in (cells.first ?? []).indices {
                x += 24 + ceil(cells.map { $0[column].size().width }.max() ?? 0)
                style.addTabStop(NSTextTab(textAlignment: .left, location: x))
            }
            for (i, row) in cells.enumerated() {
                if i > 0 { result.append(NSAttributedString(string: "\n")) }
                for (column, value) in row.enumerated() {
                    if column > 0 { result.append(NSAttributedString(string: "\t")) }
                    result.append(value)
                }
            }
            result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
            return result
        case let .text(body):
            let result = NSMutableAttributedString()
            // Markdown uses blank lines as paragraph separators. TextKit would charge
            // a full line for each one, then add another gap next to a code/table block.
            let normal = NSMutableParagraphStyle()
            normal.minimumLineHeight = 24
            normal.lineBreakMode = .byWordWrapping
            let paragraph = normal.mutableCopy() as! NSMutableParagraphStyle
            paragraph.paragraphSpacingBefore = 9
            var separated = false
            for source in body.components(separatedBy: "\n") {
                if source.allSatisfy(\.isWhitespace) {
                    separated = result.length > 0
                    continue
                }
                if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
                var text = source
                let level = text.prefix(while: { $0 == "#" }).count
                let isHeading = (1...6).contains(level) && text.dropFirst(level).first == " "
                if isHeading { text.removeFirst(level + 1) }
                let spaces = text.prefix(while: { $0 == " " })
                let line = text.dropFirst(spaces.count)
                if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                    text = spaces + "• " + line.dropFirst(2)
                }
                let run = inline(text, size: isHeading ? (level <= 2 ? 18 : 16) : 15, prominent: isHeading)
                let start = result.length
                result.append(run)
                result.addAttribute(.paragraphStyle, value: separated ? paragraph : normal,
                                    range: NSRange(location: start, length: run.length))
                separated = false
            }
            return result
        }
    }

    // Apply only text styles. A model-provided link or image never starts a network request.
    @MainActor private static func inline(_ line: String, size: CGFloat, prominent: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        // Foundation's Markdown escapes remove LaTeX delimiters such as \( and \[.
        // Keep formula and plain lines literal, including partially received expressions.
        if line.contains("\\") || line.contains("$") || !line.contains(where: { "*_`~[".contains($0) }) {
            return NSAttributedString(string: line, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: prominent ? .semibold : .regular),
                .foregroundColor: Theme.text
            ])
        }
        let parsed = (try? AttributedString(markdown: line,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            let weight: NSFont.Weight = prominent || intent.contains(.stronglyEmphasized) ? .semibold : .regular
            let code = intent.contains(.code)
            var font: NSFont = code ? .monospacedSystemFont(ofSize: 13, weight: weight)
                                    : .systemFont(ofSize: size, weight: weight)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.text]
            if code { attrs[.backgroundColor] = Theme.selection }
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
        }
        return result
    }
}
