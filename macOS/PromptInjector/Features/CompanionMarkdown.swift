import AppKit

/// Message text stays verbatim in the model. A partial fence is usable while its tail streams in.
enum CompanionMarkdown {
    enum Block: Equatable {
        case text(String)
        case code(language: String, body: String)
        case table([[String]])
    }

    static let tableRowHeight: CGFloat = 42

    static func blocks(_ markdown: String, streaming: Bool = false) -> [Block] {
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
                    // A closing fence can arrive one character at a time.
                    if streaming, i == lines.count - 1, !candidate.isEmpty, fence.hasPrefix(candidate) { break }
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
                    var next = cells(lines[i])
                    if streaming, i == lines.count - 1, next.count < table.count {
                        next += Array(repeating: "", count: table.count - next.count)
                    }
                    guard next.count == table.count else { break }
                    rows.append(next)
                    i += 1
                }
                result.append(.table(rows))
            } else if streaming, stripped.hasPrefix("|"), stripped.count > 1,
                      i + 1 == lines.count || (i + 2 == lines.count && lines[i+1].allSatisfy({ "|:- ".contains($0) })) {
                // A provisional header remains in place until the separator and cells arrive.
                flush()
                result.append(.table([cells(line)]))
                break
            } else {
                if !paragraph.isEmpty || !stripped.isEmpty {
                    paragraph.append(streaming && i == lines.count - 1 ? preview(line) : line)
                }
                i += 1
            }
        }
        flush()
        return result
    }

    // A provisional close lets the active line keep its emphasis while streaming.
    // Final and stopped answers are always rendered again from the exact source.
    private static func preview(_ line: String) -> String {
        guard !line.contains("\\"), !line.contains("$") else { return line }
        if line.contains("`") {
            if line.filter({ $0 == "`" }).count % 2 == 1, !line.hasSuffix("`") { return line + "`" }
            return line
        }
        guard line.contains("**") else { return line }
        let parts = line.components(separatedBy: "**")
        guard parts.count.isMultiple(of: 2), let last = parts.last else { return line }
        if last.isEmpty { return String(line.dropLast(2)) }
        if last.first?.isWhitespace == false { return line + (last.hasSuffix("*") ? "*" : "**") }
        return line
    }

    static func startsWithHeading(_ text: String) -> Bool {
        guard let first = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first else { return false }
        return first.hasPrefix("# ") || first.hasPrefix("## ") || first.hasPrefix("### ")
            || (first.count > 4 && first.hasPrefix("**") && first.hasSuffix("**"))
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
            style.minimumLineHeight = tableRowHeight
            style.maximumLineHeight = tableRowHeight
            style.tabStops = []
            var x: CGFloat = 0
            for column in (cells.first ?? []).indices {
                let natural = 24 + ceil(cells.map { $0[column].size().width }.max() ?? 0)
                x += max(column == 0 && cells[0].count == 2 ? 106 : 0, natural)
                style.addTabStop(NSTextTab(textAlignment: .left, location: x))
            }
            for (i, row) in cells.enumerated() {
                if i > 0 { result.append(NSAttributedString(string: "\n")) }
                for (column, value) in row.enumerated() {
                    if column > 0 { result.append(NSAttributedString(string: "\t")) }
                    result.append(value)
                }
            }
            result.addAttributes([.paragraphStyle: style, .baselineOffset: 11], range: NSRange(location: 0, length: result.length))
            return result
        case let .text(body):
            let result = NSMutableAttributedString()
            // Markdown uses blank lines as paragraph separators. TextKit would charge
            // a full line for each one, then add another gap next to a code/table block.
            let normal = NSMutableParagraphStyle()
            normal.minimumLineHeight = 23
            normal.lineBreakMode = .byWordWrapping
            let paragraph = normal.mutableCopy() as! NSMutableParagraphStyle
            paragraph.paragraphSpacingBefore = 15
            var separated = false
            var afterTitle = false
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
                let bullet = line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ")
                let number = line.prefix(while: { $0.isNumber })
                let ordered = !number.isEmpty && line.dropFirst(number.count).hasPrefix(". ")
                var style = separated ? paragraph : normal
                if afterTitle && separated {
                    style = normal.mutableCopy() as! NSMutableParagraphStyle
                    style.paragraphSpacingBefore = 31
                }
                afterTitle = result.length == 0 && (isHeading || startsWithHeading(source))
                if bullet || ordered {
                    let item = normal.mutableCopy() as! NSMutableParagraphStyle
                    let offset = CGFloat(min(8, spaces.count)) * 5
                    item.firstLineHeadIndent = (bullet ? 9 : 6) + offset
                    item.headIndent = 27 + offset
                    item.paragraphSpacing = 4
                    if separated { item.paragraphSpacingBefore = 7 }
                    style = item
                    text = bullet ? "• " + line.dropFirst(2) : String(line)
                }
                let run = inline(text, size: isHeading ? (level <= 2 ? 17 : 15) : 14, prominent: isHeading)
                let start = result.length
                result.append(run)
                if bullet && run.length >= 2 {
                    let left = run.attributedSubstring(from: NSRange(location: 0, length: 2)).size().width
                    result.addAttribute(.kern, value: max(0, 18 - left), range: NSRange(location: start + 1, length: 1))
                }
                result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: run.length))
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
        // CommonMark treats the closing stars after a full-width bracket adjacent
        // to Chinese as literal punctuation. Preserve bold labels in mixed scripts.
        if line.contains("**"), !line.contains("`"), !line.contains("***") {
            let parts = line.components(separatedBy: "**")
            if parts.count > 2 && !parts.count.isMultiple(of: 2) {
                for (index, part) in parts.enumerated() where !part.isEmpty {
                    result.append(inline(part, size: size, prominent: prominent || !index.isMultiple(of: 2)))
                }
                return result
            }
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
