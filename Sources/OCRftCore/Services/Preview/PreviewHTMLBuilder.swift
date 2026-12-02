import Foundation

/// Markdown および HTML のテキストからオフラインプレビュー用の安全な HTML ドキュメントを生成するビルダー
public struct PreviewHTMLBuilder: Sendable {
    /// 外部通信・スクリプト実行を禁止するための Content-Security-Policy ヘッダー値
    public static let contentSecurityPolicy = "default-src 'none'; style-src 'unsafe-inline'; img-src data:;"

    /// PreviewHTMLBuilder を初期化する
    /// - Returns: 初期化された PreviewHTMLBuilder インスタンス
    public init() {}

    /// 指定された出力フォーマットの文字列から、CSS と CSP を備えたプレビュー用 HTML ドキュメント全体を生成する
    /// - Parameter content: プレビュー対象の出力テキスト（手編集済みテキストを含む）
    /// - Parameter format: 対象の出力フォーマット
    /// - Parameter editable: リッチテキスト編集モード（`contenteditable`）として生成する場合は true
    /// - Returns: オフライン WKWebView で安全に描画できる HTML ドキュメント文字列
    public func buildDocument(
        content: String,
        format: OutputFormat,
        editable: Bool = false
    ) -> String {
        let bodyHTML = buildBodyFragment(content: content, format: format)
        return wrapInDocument(bodyHTML: bodyHTML, editable: editable)
    }

    /// 指定された出力フォーマットの文字列から、プレビュー本文用の安全な HTML 断片を生成する
    /// - Parameter content: 変換対象の出力テキスト
    /// - Parameter format: 対象の出力フォーマット
    /// - Returns: サニタイズおよびテーブルラッパー適用済みの HTML 断片文字列
    public func buildBodyFragment(content: String, format: OutputFormat) -> String {
        switch format {
        case .markdown:
            return convertMarkdownToHTML(content)
        case .html:
            return wrapTablesForHorizontalScroll(in: sanitizeHTMLForPreview(content))
        case .plainText:
            return "<pre><code>\(LayoutAnalyzer.escapeHTML(content))</code></pre>"
        }
    }

    /// Markdown 文字列をプレビュー用の安全な HTML 断片へ変換する
    /// - Parameter markdown: 変換対象の Markdown 文字列
    /// - Returns: 変換された HTML ボディ文字列
    public func convertMarkdownToHTML(_ markdown: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        return parseBlocks(lines)
    }

    /// HTML 文字列からスクリプトや危険な属性・外部参照タグを除去し、プレビュー用にサニタイズする
    /// - Parameter html: サニタイズ対象の HTML 文字列
    /// - Returns: 安全化された HTML ボディ文字列
    public func sanitizeHTMLForPreview(_ html: String) -> String {
        var sanitized = html

        // script / iframe / object / embed / applet / style 以外の危険な実行・埋め込みタグをペアごと除去する
        let pairedDangerousTagPatterns = [
            #"(?is)<\s*script\b[^>]*>.*?<\s*/\s*script\s*>"#,
            #"(?is)<\s*iframe\b[^>]*>.*?<\s*/\s*iframe\s*>"#,
            #"(?is)<\s*object\b[^>]*>.*?<\s*/\s*object\s*>"#,
            #"(?is)<\s*applet\b[^>]*>.*?<\s*/\s*applet\s*>"#,
            #"(?is)<\s*noscript\b[^>]*>.*?<\s*/\s*noscript\s*>"#
        ]
        for pattern in pairedDangerousTagPatterns {
            sanitized = replacingRegex(in: sanitized, pattern: pattern, with: "")
        }

        // 閉じタグのない単独の危険タグ・外部リソース読み込みタグを除去する
        let standaloneDangerousTagPatterns = [
            #"(?is)<\s*/?\s*script\b[^>]*>"#,
            #"(?is)<\s*/?\s*iframe\b[^>]*>"#,
            #"(?is)<\s*/?\s*object\b[^>]*>"#,
            #"(?is)<\s*/?\s*embed\b[^>]*>"#,
            #"(?is)<\s*/?\s*applet\b[^>]*>"#,
            #"(?is)<\s*meta\b[^>]*>"#,
            #"(?is)<\s*base\b[^>]*>"#,
            #"(?is)<\s*link\b[^>]*>"#
        ]
        for pattern in standaloneDangerousTagPatterns {
            sanitized = replacingRegex(in: sanitized, pattern: pattern, with: "")
        }

        // onclick 等のインラインイベントハンドラ属性を除去する
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?is)\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            with: ""
        )

        // javascript: / vbscript: スキームの href / src 属性値を無害化する
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?is)(\b(?:href|src)\s*=\s*)(?:"\s*(?:javascript|vbscript):[^"]*"|'\s*(?:javascript|vbscript):[^']*'|(?:javascript|vbscript):[^\s>]+)"#,
            with: ##"$1"#""##
        )

        return sanitized
    }

    // MARK: - Markdown ブロック解析

    /// 行配列から Markdown のブロック構造（見出し・表・リスト・コードブロック・引用・水平線・段落）を HTML へ変換する
    /// - Parameter lines: 改行で分割された行配列
    /// - Returns: 結合された HTML 断片
    private func parseBlocks(_ lines: [String]) -> String {
        var htmlParts: [String] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 空行はスキップする
            if trimmed.isEmpty {
                index += 1
                continue
            }

            // 1. フェンスコードブロック（``` または ~~~）
            if let fence = detectCodeFence(in: trimmed) {
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let current = lines[index]
                    if isClosingCodeFence(current.trimmingCharacters(in: .whitespaces), matching: fence) {
                        index += 1
                        break
                    }
                    codeLines.append(current)
                    index += 1
                }
                let escapedCode = LayoutAnalyzer.escapeHTML(codeLines.joined(separator: "\n"))
                htmlParts.append("<pre><code>\(escapedCode)</code></pre>")
                continue
            }

            // 2. GFM テーブル（現在行に | があり、次行が区切り行の場合）
            if index + 1 < lines.count,
               line.contains("|"),
               let alignments = parseTableSeparatorLine(lines[index + 1]) {
                let headerCells = splitTableRow(line)
                var bodyRows: [[String]] = []
                index += 2
                while index < lines.count {
                    let rowLine = lines[index]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowLine.contains("|") {
                        break
                    }
                    // 新たなブロック要素（見出し・コードフェンス等）が始まった場合は表を終了する
                    if parseHeading(rowTrimmed) != nil || detectCodeFence(in: rowTrimmed) != nil {
                        break
                    }
                    bodyRows.append(splitTableRow(rowLine))
                    index += 1
                }
                htmlParts.append(renderTableHTML(header: headerCells, alignments: alignments, bodyRows: bodyRows))
                continue
            }

            // 3. ATX 見出し（# 〜 ######）
            if let heading = parseHeading(trimmed) {
                let rendered = renderInlineMarkdown(heading.text)
                htmlParts.append("<h\(heading.level)>\(rendered)</h\(heading.level)>")
                index += 1
                continue
            }

            // 4. 水平線（---, ***, ___）
            if isHorizontalRule(trimmed) {
                htmlParts.append("<hr>")
                index += 1
                continue
            }

            // 5. 引用（>）
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let currentTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard currentTrimmed.hasPrefix(">") else { break }
                    var stripped = String(currentTrimmed.dropFirst())
                    if stripped.hasPrefix(" ") {
                        stripped = String(stripped.dropFirst())
                    }
                    quoteLines.append(stripped)
                    index += 1
                }
                let innerHTML = parseBlocks(quoteLines)
                htmlParts.append("<blockquote>\(innerHTML)</blockquote>")
                continue
            }

            // 6. リスト（箇条書き / 番号付き・ネスト対応）
            if parseListLine(line) != nil {
                var listEntries: [ParsedListEntry] = []
                while index < lines.count {
                    guard let entry = parseListLine(lines[index]) else { break }
                    listEntries.append(entry)
                    index += 1
                }
                htmlParts.append(renderListHTML(entries: listEntries))
                continue
            }

            // 7. 段落（他のブロック要素が始まるまで収集し、改行は <br> で接続する）
            var paragraphLines: [String] = []
            while index < lines.count {
                let currentLine = lines[index]
                let currentTrimmed = currentLine.trimmingCharacters(in: .whitespaces)
                if currentTrimmed.isEmpty {
                    break
                }
                if !paragraphLines.isEmpty {
                    if detectCodeFence(in: currentTrimmed) != nil
                        || parseHeading(currentTrimmed) != nil
                        || isHorizontalRule(currentTrimmed)
                        || currentTrimmed.hasPrefix(">")
                        || parseListLine(currentLine) != nil {
                        break
                    }
                    if index + 1 < lines.count,
                       currentLine.contains("|"),
                       parseTableSeparatorLine(lines[index + 1]) != nil {
                        break
                    }
                }
                paragraphLines.append(renderInlineMarkdown(currentTrimmed))
                index += 1
            }
            if !paragraphLines.isEmpty {
                htmlParts.append("<p>\(paragraphLines.joined(separator: "<br>"))</p>")
            }
        }

        return htmlParts.joined(separator: "\n")
    }

    // MARK: - フェンスコード・見出し・水平線ヘルパー

    /// フェンスコードブロックの開始記号情報を保持する内部構造体
    private struct CodeFence {
        /// フェンス文字（` または ~）
        let character: Character
        /// 開始フェンスの連続文字数（3 以上）
        let length: Int
    }

    /// 行頭がフェンスコードブロック開始行かどうかを判定する
    /// - Parameter trimmedLine: 前後空白を除去した行文字列
    /// - Returns: 開始行であれば CodeFence、そうでなければ nil
    private func detectCodeFence(in trimmedLine: String) -> CodeFence? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else {
            return nil
        }
        let count = trimmedLine.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        return CodeFence(character: first, length: count)
    }

    /// 行が指定されたフェンスコードブロックの終了行かどうかを判定する
    /// - Parameter trimmedLine: 前後空白を除去した行文字列
    /// - Parameter fence: 開始時の CodeFence 情報
    /// - Returns: 閉じフェンスであれば true
    private func isClosingCodeFence(_ trimmedLine: String, matching fence: CodeFence) -> Bool {
        guard trimmedLine.count >= fence.length else { return false }
        return trimmedLine.allSatisfy { $0 == fence.character }
    }

    /// ATX 形式の見出し行（# 〜 ######）を解析する
    /// - Parameter trimmedLine: 前後空白を除去した行文字列
    /// - Returns: 見出しレベル（1〜6）と見出しテキストのタプル（該当しなければ nil）
    private func parseHeading(_ trimmedLine: String) -> (level: Int, text: String)? {
        let hashes = trimmedLine.prefix { $0 == "#" }
        let level = hashes.count
        guard (1...6).contains(level) else { return nil }
        let remainder = trimmedLine.dropFirst(level)
        guard let firstChar = remainder.first, firstChar == " " || firstChar == "\t" else {
            return nil
        }
        let content = remainder.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return (level, content)
    }

    /// 行が Markdown の水平線（---, ***, ___）かどうかを判定する
    /// - Parameter trimmedLine: 前後空白を除去した行文字列
    /// - Returns: 水平線であれば true
    private func isHorizontalRule(_ trimmedLine: String) -> Bool {
        let compact = trimmedLine.filter { !$0.isWhitespace }
        guard compact.count >= 3, let marker = compact.first else { return false }
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        return compact.allSatisfy { $0 == marker }
    }

    // MARK: - GFM テーブル解析・レンダリング

    /// テーブル列の水平揃えを表す列挙型
    private enum TableAlignment {
        /// 指定なし（デフォルト）
        case none
        /// 左揃え
        case left
        /// 中央揃え
        case center
        /// 右揃え
        case right

        /// HTML セルに付与する style 属性文字列を返す
        /// - Returns: style 属性（指定なしの場合は空文字）
        var styleAttribute: String {
            switch self {
            case .none:
                return ""
            case .left:
                return " style=\"text-align: left;\""
            case .center:
                return " style=\"text-align: center;\""
            case .right:
                return " style=\"text-align: right;\""
            }
        }
    }

    /// GFM テーブルの区切り行（例: `| --- | :---: | ---: |`）を解析して列揃え配列を返す
    /// - Parameter line: 判定対象の行文字列
    /// - Returns: 有効なテーブル区切り行であれば列揃え配列、そうでなければ nil
    private func parseTableSeparatorLine(_ line: String) -> [TableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.contains("-") else { return nil }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return nil }
        // 1 列のみの単なる "---"（水平線）をテーブル区切り行と誤認しないよう、パイプ必須とする
        guard trimmed.contains("|") else { return nil }

        var alignments: [TableAlignment] = []
        for cell in cells {
            let token = cell.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { return nil }
            let startsColon = token.hasPrefix(":")
            let endsColon = token.hasSuffix(":")
            let middle = token.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !middle.isEmpty, middle.allSatisfy({ $0 == "-" }) else {
                return nil
            }
            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.right)
            } else if startsColon {
                alignments.append(.left)
            } else {
                alignments.append(.none)
            }
        }
        return alignments
    }

    /// GFM テーブルの 1 行をエスケープ済みパイプ `\|` を保護しながらセル配列へ分割する
    /// - Parameter line: テーブル行文字列
    /// - Returns: 各セルのトリム済み文字列配列
    private func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") {
            trimmed.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var isEscaped = false

        for ch in trimmed {
            if isEscaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                isEscaped = false
            } else if ch == "\\" {
                isEscaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if isEscaped {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// 解析済みのヘッダ・列揃え・本体行から横スクロール対応の HTML テーブル文字列を構築する
    /// - Parameter header: ヘッダ行セル配列
    /// - Parameter alignments: 列ごとの揃え指定配列
    /// - Parameter bodyRows: 本体行の 2 次元セル配列
    /// - Returns: `<div class="table-wrapper"><table>...</table></div>` 文字列
    private func renderTableHTML(
        header: [String],
        alignments: [TableAlignment],
        bodyRows: [[String]]
    ) -> String {
        let columnCount = max(header.count, alignments.count, bodyRows.map(\.count).max() ?? 0)
        guard columnCount > 0 else { return "" }

        var lines: [String] = ["<div class=\"table-wrapper\"><table>", "<thead><tr>"]
        for col in 0..<columnCount {
            let cellText = col < header.count ? header[col] : ""
            let alignAttr = col < alignments.count ? alignments[col].styleAttribute : ""
            lines.append("<th\(alignAttr)>\(renderInlineMarkdown(cellText))</th>")
        }
        lines.append("</tr></thead>")

        if !bodyRows.isEmpty {
            lines.append("<tbody>")
            for row in bodyRows {
                lines.append("<tr>")
                for col in 0..<columnCount {
                    let cellText = col < row.count ? row[col] : ""
                    let alignAttr = col < alignments.count ? alignments[col].styleAttribute : ""
                    lines.append("<td\(alignAttr)>\(renderInlineMarkdown(cellText))</td>")
                }
                lines.append("</tr>")
            }
            lines.append("</tbody>")
        }
        lines.append("</table></div>")
        return lines.joined(separator: "\n")
    }

    // MARK: - リスト解析・レンダリング

    /// リスト種別（箇条書き / 番号付き）を表す列挙型
    private enum ListKind: Equatable {
        /// 箇条書きリスト（ul）
        case unordered
        /// 番号付きリスト（ol）
        case ordered

        /// 対応する HTML タグ名
        /// - Returns: `"ul"` または `"ol"`
        var tagName: String {
            switch self {
            case .unordered: return "ul"
            case .ordered: return "ol"
            }
        }
    }

    /// 解析済みの 1 リスト項目を表す内部構造体
    private struct ParsedListEntry {
        /// 先頭インデント幅（スペース換算）
        let indent: Int
        /// リスト種別
        let kind: ListKind
        /// マーカー除去後の本文テキスト
        let text: String
    }

    /// 1 行が Markdown の箇条書きまたは番号付きリスト項目かどうかを解析する
    /// - Parameter line: 判定対象の行文字列
    /// - Returns: リスト項目であれば ParsedListEntry、そうでなければ nil
    private func parseListLine(_ line: String) -> ParsedListEntry? {
        var indent = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == " " {
                indent += 1
                idx = line.index(after: idx)
            } else if ch == "\t" {
                indent += 2
                idx = line.index(after: idx)
            } else {
                break
            }
        }

        let rest = String(line[idx...])
        // 水平線（---, ***）をリストと誤認しないように除外する
        if isHorizontalRule(rest.trimmingCharacters(in: .whitespaces)) {
            return nil
        }

        // 箇条書き: "- ", "* ", "+ "
        if let first = rest.first, first == "-" || first == "*" || first == "+" {
            let afterMarker = rest.dropFirst()
            if let space = afterMarker.first, space == " " || space == "\t" {
                let text = afterMarker.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    return ParsedListEntry(indent: indent, kind: .unordered, text: text)
                }
            }
        }

        // 番号付き: "1. ", "2) "
        if let regex = try? NSRegularExpression(pattern: #"^\d+[.)]\s+(.+)$"#),
           let match = regex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
           match.numberOfRanges >= 2,
           let range = Range(match.range(at: 1), in: rest) {
            let text = String(rest[range]).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                return ParsedListEntry(indent: indent, kind: .ordered, text: text)
            }
        }

        return nil
    }

    /// インデント階層を考慮してネストされた `<ul>` / `<ol>` HTML を構築する
    /// - Parameter entries: 連続するリスト項目配列
    /// - Returns: ネスト構造を反映した HTML リスト文字列
    private func renderListHTML(entries: [ParsedListEntry]) -> String {
        guard !entries.isEmpty else { return "" }

        var output = ""
        // 開いているリスト階層のスタック（基準インデントと種別）
        var stack: [(indent: Int, kind: ListKind)] = []

        for entry in entries {
            if stack.isEmpty {
                stack.append((entry.indent, entry.kind))
                output += "<\(entry.kind.tagName)><li>\(renderInlineMarkdown(entry.text))"
                continue
            }

            guard let currentTop = stack.last else { continue }

            if entry.indent > currentTop.indent {
                // より深いインデントは直前の <li> の子リストとして開く
                stack.append((entry.indent, entry.kind))
                output += "<\(entry.kind.tagName)><li>\(renderInlineMarkdown(entry.text))"
            } else if entry.indent == currentTop.indent && entry.kind == currentTop.kind {
                // 同階層・同種別の次項目
                output += "</li><li>\(renderInlineMarkdown(entry.text))"
            } else {
                // 浅い階層へ戻る、または同階層で種別が切り替わる場合
                while let top = stack.last, entry.indent < top.indent {
                    output += "</li></\(top.kind.tagName)>"
                    stack.removeLast()
                }
                if let top = stack.last, top.kind != entry.kind {
                    output += "</li></\(top.kind.tagName)>"
                    stack.removeLast()
                    stack.append((entry.indent, entry.kind))
                    output += "<\(entry.kind.tagName)><li>\(renderInlineMarkdown(entry.text))"
                } else if stack.isEmpty {
                    stack.append((entry.indent, entry.kind))
                    output += "<\(entry.kind.tagName)><li>\(renderInlineMarkdown(entry.text))"
                } else {
                    output += "</li><li>\(renderInlineMarkdown(entry.text))"
                }
            }
        }

        while let top = stack.popLast() {
            output += "</li></\(top.kind.tagName)>"
        }

        return output
    }

    // MARK: - インライン Markdown 解析

    /// 1 行内のインライン装飾（インラインコード・リンク・太字・斜体・取り消し線・`<br>`）を安全な HTML へ変換する
    /// - Parameter text: 変換対象のインラインテキスト
    /// - Returns: HTML エスケープおよびインライン装飾済みの文字列
    internal func renderInlineMarkdown(_ text: String) -> String {
        var placeholders: [String: String] = [:]
        var placeholderIndex = 0

        /// 保護したい HTML 断片を一意のトークンへ退避するローカルヘルパー
        /// - Parameter htmlFragment: 後で復元する安全な HTML 断片
        /// - Returns: 一時プレースホルダートークン
        func stash(_ htmlFragment: String) -> String {
            let token = "\u{0000}OCRFTPH\(placeholderIndex)\u{0000}"
            placeholderIndex += 1
            placeholders[token] = htmlFragment
            return token
        }

        // 1. インラインコード（`code`）を退避し、内部の特殊文字をエスケープする
        var working = replacingRegexMatches(in: text, pattern: #"`([^`]+)`"#) { match, source in
            guard match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: source) else {
                return nil
            }
            let escaped = LayoutAnalyzer.escapeHTML(String(source[range]))
            return stash("<code>\(escaped)</code>")
        }

        // 2. Markdown テーブルセル内の改行用 <br> タグを保護する
        working = replacingRegexMatches(in: working, pattern: #"(?i)<br\s*/?>"#) { _, _ in
            stash("<br>")
        }

        // 3. リンク [label](url) を解析し、安全な URL スキームのみ <a> タグ化する
        working = replacingRegexMatches(in: working, pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#) { match, source in
            guard match.numberOfRanges >= 3,
                  let labelRange = Range(match.range(at: 1), in: source),
                  let urlRange = Range(match.range(at: 2), in: source) else {
                return nil
            }
            let rawLabel = String(source[labelRange])
            let rawURL = String(source[urlRange])
            let escapedLabel = applyTextEmphasis(to: LayoutAnalyzer.escapeHTML(rawLabel))
            if isSafeLinkURL(rawURL) {
                let escapedURL = LayoutAnalyzer.escapeHTML(rawURL)
                return stash("<a href=\"\(escapedURL)\">\(escapedLabel)</a>")
            }
            return stash(escapedLabel)
        }

        // 4. 残りの生 HTML 文字をすべてエスケープする
        working = LayoutAnalyzer.escapeHTML(working)

        // 5. 太字・斜体・取り消し線を適用する
        working = applyTextEmphasis(to: working)

        // 6. 退避したインラインコード・<br>・リンクを復元する
        for (token, htmlFragment) in placeholders {
            working = working.replacingOccurrences(of: token, with: htmlFragment)
        }

        return working
    }

    /// エスケープ済みテキストに太字・斜体・取り消し線の HTML タグを適用する
    /// - Parameter escapedText: HTML エスケープ済みのテキスト
    /// - Returns: 装飾タグ適用後の文字列
    private func applyTextEmphasis(to escapedText: String) -> String {
        var result = escapedText
        // 太字 + 斜体（***text***）
        result = replacingRegex(in: result, pattern: #"\*\*\*([^\*]+)\*\*\*"#, with: "<strong><em>$1</em></strong>")
        // 太字（**text** / __text__）
        result = replacingRegex(in: result, pattern: #"\*\*([^\*]+)\*\*"#, with: "<strong>$1</strong>")
        result = replacingRegex(in: result, pattern: #"(?<!\w)__([^_]+)__(?!\w)"#, with: "<strong>$1</strong>")
        // 取り消し線（~~text~~）
        result = replacingRegex(in: result, pattern: #"~~([^~]+)~~"#, with: "<del>$1</del>")
        // 斜体（*text* / 単語境界の _text_）
        result = replacingRegex(in: result, pattern: #"(?<!\*)\*([^\*\n]+)\*(?!\*)"#, with: "<em>$1</em>")
        result = replacingRegex(in: result, pattern: #"(?<!\w)_([^_\n]+)_(?!\w)"#, with: "<em>$1</em>")
        return result
    }

    /// リンク URL がプレビュー用 `href` に出力して安全なスキームかどうかを判定する
    /// - Parameter urlString: 判定対象の URL 文字列
    /// - Returns: 安全なスキーム（http/https/mailto/アンカー/相対パス）であれば true
    public static func isSafeLinkURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("mailto:") || trimmed.hasPrefix("#") || trimmed.hasPrefix("/") {
            return true
        }
        // スキーム（コロン）を含まない相対パスのみ許容し、javascript: や data: 等を拒否する
        return !trimmed.contains(":")
    }

    /// リンク URL がプレビュー用 `href` に出力して安全なスキームかどうかを判定する（インスタンス用委譲ヘルパー）
    /// - Parameter urlString: 判定対象の URL 文字列
    /// - Returns: 安全なスキーム（http/https/mailto/アンカー/相対パス）であれば true
    private func isSafeLinkURL(_ urlString: String) -> Bool {
        Self.isSafeLinkURL(urlString)
    }

    // MARK: - HTML テンプレート・テーブルラッパー

    /// HTML 形式内の `<table>...</table>` を横スクロール可能な `.table-wrapper` で包む
    /// - Parameter html: サニタイズ済み HTML 文字列
    /// - Returns: テーブルにラッパーを付与した HTML 文字列
    private func wrapTablesForHorizontalScroll(in html: String) -> String {
        var result = replacingRegex(
            in: html,
            pattern: #"(?is)<table\b"#,
            with: "<div class=\"table-wrapper\"><table"
        )
        result = replacingRegex(
            in: result,
            pattern: #"(?is)</table>"#,
            with: "</table></div>"
        )
        return result
    }

    /// 本文 HTML を CSP・ライト／ダークモード対応 CSS 付きの完全な HTML5 ドキュメントへ包む
    /// - Parameter bodyHTML: `<body>` 内に埋め込む HTML 断片
    /// - Parameter editable: リッチテキスト編集モード（`contenteditable`）を有効にする場合は true
    /// - Returns: 完全な HTML ドキュメント文字列
    private func wrapInDocument(bodyHTML: String, editable: Bool = false) -> String {
        let editableCSS = editable ? """
        body {
            min-height: 100vh;
            display: flex;
            flex-direction: column;
        }
        .ocrft-editor {
            flex: 1 0 auto;
            min-height: 100%;
            outline: none;
            cursor: text;
        }
        .ocrft-editor > *:first-child {
            margin-top: 0;
        }
        .ocrft-editor > *:last-child {
            margin-bottom: 0;
        }
        .ocrft-editor a {
            cursor: text;
        }
        .ocrft-editor th, .ocrft-editor td {
            min-width: 24px;
            min-height: 1.4em;
        }
        """ : ""

        let renderedBody = editable
            ? "<div id=\"ocrft-editor\" class=\"ocrft-editor\" contenteditable=\"true\" spellcheck=\"false\">\n\(bodyHTML)\n</div>"
            : bodyHTML

        return """
        <!DOCTYPE html>
        <html lang="ja">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(Self.contentSecurityPolicy)">
        <style>
        :root {
            color-scheme: light dark;
            --text-primary: #1d1d1f;
            --text-secondary: #5e5e62;
            --border-color: rgba(0, 0, 0, 0.16);
            --table-header-bg: rgba(0, 0, 0, 0.05);
            --table-stripe-bg: rgba(0, 0, 0, 0.02);
            --code-bg: rgba(0, 0, 0, 0.06);
            --quote-border: rgba(0, 0, 0, 0.24);
            --link-color: #0066cc;
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --text-primary: #f5f5f7;
                --text-secondary: #a1a1a6;
                --border-color: rgba(255, 255, 255, 0.18);
                --table-header-bg: rgba(255, 255, 255, 0.08);
                --table-stripe-bg: rgba(255, 255, 255, 0.03);
                --code-bg: rgba(255, 255, 255, 0.10);
                --quote-border: rgba(255, 255, 255, 0.28);
                --link-color: #4da3ff;
            }
        }
        * {
            box-sizing: border-box;
        }
        html, body {
            margin: 0;
            padding: 0;
            background: transparent;
            color: var(--text-primary);
            font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Yu Gothic", sans-serif;
            font-size: 13px;
            line-height: 1.55;
            word-wrap: break-word;
            overflow-wrap: anywhere;
        }
        body {
            padding: 10px 12px;
        }
        body > *:first-child {
            margin-top: 0;
        }
        body > *:last-child {
            margin-bottom: 0;
        }
        h1, h2, h3, h4, h5, h6 {
            margin: 0.9em 0 0.45em;
            line-height: 1.3;
            font-weight: 600;
        }
        h1 { font-size: 1.45em; }
        h2 { font-size: 1.25em; }
        h3 { font-size: 1.12em; }
        h4, h5, h6 { font-size: 1.0em; }
        p {
            margin: 0.55em 0;
        }
        ul, ol {
            margin: 0.5em 0;
            padding-left: 1.5em;
        }
        li {
            margin: 0.2em 0;
        }
        a {
            color: var(--link-color);
            text-decoration: underline;
            cursor: default;
        }
        hr {
            border: none;
            border-top: 1px solid var(--border-color);
            margin: 0.9em 0;
        }
        blockquote {
            margin: 0.6em 0;
            padding: 0.2em 0 0.2em 0.9em;
            border-left: 3px solid var(--quote-border);
            color: var(--text-secondary);
        }
        code {
            font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
            font-size: 0.9em;
            background: var(--code-bg);
            padding: 0.12em 0.35em;
            border-radius: 4px;
        }
        pre {
            margin: 0.65em 0;
            padding: 8px 10px;
            background: var(--code-bg);
            border-radius: 6px;
            overflow-x: auto;
        }
        pre code {
            background: transparent;
            padding: 0;
            border-radius: 0;
            font-size: 12px;
            white-space: pre;
        }
        .table-wrapper {
            width: 100%;
            overflow-x: auto;
            margin: 0.6em 0;
        }
        table {
            border-collapse: collapse;
            width: max-content;
            min-width: 100%;
            font-size: 12.5px;
        }
        th, td {
            border: 1px solid var(--border-color);
            padding: 5px 8px;
            text-align: left;
            vertical-align: top;
            white-space: normal;
        }
        th {
            background: var(--table-header-bg);
            font-weight: 600;
        }
        tbody tr:nth-child(even) td {
            background: var(--table-stripe-bg);
        }
        \(editableCSS)
        </style>
        </head>
        <body>
        \(renderedBody)
        </body>
        </html>
        """
    }

    // MARK: - 正規表現ユーティリティ

    /// 正規表現で一致した箇所をテンプレート文字列で置換する
    /// - Parameter text: 置換対象の文字列
    /// - Parameter pattern: 正規表現パターン
    /// - Parameter template: 置換テンプレート文字列
    /// - Returns: 置換後の文字列
    private func replacingRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let fullRange = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: template)
    }

    /// 正規表現の一致ごとにクロージャで動的置換を行う
    /// - Parameter text: 置換対象の文字列
    /// - Parameter pattern: 正規表現パターン
    /// - Parameter transform: マッチ結果から置換文字列を生成するクロージャ（nil を返すと置換しない）
    /// - Returns: 置換後の文字列
    private func replacingRegexMatches(
        in text: String,
        pattern: String,
        transform: (NSTextCheckingResult, String) -> String?
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let fullRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return text }

        var output = ""
        var lastLocation = text.startIndex

        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            output += text[lastLocation..<range.lowerBound]
            if let replacement = transform(match, text) {
                output += replacement
            } else {
                output += text[range]
            }
            lastLocation = range.upperBound
        }
        output += text[lastLocation...]
        return output
    }
}
