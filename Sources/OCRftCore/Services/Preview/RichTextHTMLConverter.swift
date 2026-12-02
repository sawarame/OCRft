import Foundation

/// リッチテキスト編集後の HTML 断片を Markdown へ逆変換、またはクリーンな HTML 断片へ整形するコンバータ
public struct RichTextHTMLConverter: Sendable {
    /// HTML サニタイズと安全 URL 検証に利用するプレビュービルダー
    private let previewHTMLBuilder = PreviewHTMLBuilder()

    /// RichTextHTMLConverter を初期化する
    /// - Returns: 初期化された RichTextHTMLConverter インスタンス
    public init() {}

    /// 出力フォーマットに応じてリッチテキスト編集後の HTML 断片を対応するソース文字列へ変換する
    /// - Parameter html: エディタから取得した HTML 断片文字列
    /// - Parameter format: 変換先の出力フォーマット
    /// - Returns: フォーマットに応じた変換済みソース文字列
    public func convertRichTextHTML(_ html: String, to format: OutputFormat) -> String {
        switch format {
        case .markdown:
            return convertHTMLToMarkdown(html)
        case .html:
            return cleanHTMLFragment(html)
        case .plainText:
            return extractPlainText(from: html)
        }
    }

    /// リッチテキスト編集後の HTML 断片を Markdown 文字列へ逆変換する
    /// - Parameter html: 変換対象の HTML 断片文字列
    /// - Returns: 逆変換された Markdown 文字列
    public func convertHTMLToMarkdown(_ html: String) -> String {
        let sanitized = removeZeroWidthSpaces(previewHTMLBuilder.sanitizeHTMLForPreview(html))
        let rootNodes = HTMLFragmentParser.parse(sanitized)
        let blocks = renderBlockNodes(rootNodes, listDepth: 0)
        return normalizeMarkdownOutput(blocks.joined(separator: "\n\n"))
    }

    /// リッチテキスト編集後の HTML 断片からプレビュー専用ラッパー・エディタ補助属性・危険要素を除去して整形する
    /// - Parameter html: 整形対象の HTML 断片文字列
    /// - Returns: 安全でクリーンな HTML 断片文字列
    public func cleanHTMLFragment(_ html: String) -> String {
        let sanitized = removeZeroWidthSpaces(previewHTMLBuilder.sanitizeHTMLForPreview(html))
        let rootNodes = HTMLFragmentParser.parse(sanitized)
        let cleanedNodes = cleanNodes(rootNodes)
        let serialized = serializeNodesToHTML(cleanedNodes)
        return serialized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// HTML 断片から装飾を除いたプレーンテキストを抽出する
    /// - Parameter html: 抽出対象の HTML 断片文字列
    /// - Returns: 抽出されたプレーンテキスト文字列
    public func extractPlainText(from html: String) -> String {
        let sanitized = removeZeroWidthSpaces(previewHTMLBuilder.sanitizeHTMLForPreview(html))
        let rootNodes = HTMLFragmentParser.parse(sanitized)
        return collectPlainText(from: rootNodes).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Markdown ブロック変換

    /// ノード配列を Markdown のブロック文字列配列へ変換する
    /// - Parameter nodes: 変換対象の HTML ノード配列
    /// - Parameter listDepth: 現在のリストネスト深さ（0 始まり）
    /// - Returns: ブロック単位の Markdown 文字列配列
    private func renderBlockNodes(_ nodes: [HTMLNode], listDepth: Int) -> [String] {
        var blocks: [String] = []
        var inlineBuffer: [HTMLNode] = []

        /// 蓄積されたインラインノードを 1 つの段落ブロックとして確定する
        func flushInlineBuffer() {
            guard !inlineBuffer.isEmpty else { return }
            let rendered = renderInlineNodes(inlineBuffer, preserveLineBreaks: true)
            let trimmed = trimBlankEdges(rendered)
            if !trimmed.isEmpty {
                blocks.append(trimmed)
            }
            inlineBuffer.removeAll()
        }

        for node in nodes {
            switch node {
            case .text(let text):
                // ブロック間の単なるインデント改行・空白のみテキストはスキップする
                if inlineBuffer.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                inlineBuffer.append(node)

            case .element(let element):
                let tag = element.tagName
                if Self.isEditorOrTableWrapper(element) {
                    flushInlineBuffer()
                    blocks.append(contentsOf: renderBlockNodes(element.children, listDepth: listDepth))
                } else if Self.isHeadingTag(tag), let level = Int(String(tag.dropFirst())) {
                    flushInlineBuffer()
                    let headingText = renderInlineNodes(element.children, preserveLineBreaks: false)
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !headingText.isEmpty {
                        let hashes = String(repeating: "#", count: max(1, min(6, level)))
                        blocks.append("\(hashes) \(headingText)")
                    }
                } else if tag == "hr" {
                    flushInlineBuffer()
                    blocks.append("---")
                } else if tag == "pre" {
                    flushInlineBuffer()
                    blocks.append(renderCodeBlock(element))
                } else if tag == "blockquote" {
                    flushInlineBuffer()
                    let innerBlocks = renderBlockNodes(element.children, listDepth: 0)
                    let innerMarkdown = innerBlocks.joined(separator: "\n\n")
                    if !innerMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let quoted = innerMarkdown
                            .components(separatedBy: "\n")
                            .map { line -> String in
                                line.isEmpty ? ">" : "> \(line)"
                            }
                            .joined(separator: "\n")
                        blocks.append(quoted)
                    }
                } else if tag == "ul" || tag == "ol" {
                    flushInlineBuffer()
                    let listMarkdown = renderList(element, depth: listDepth)
                    if !listMarkdown.isEmpty {
                        blocks.append(listMarkdown)
                    }
                } else if tag == "table" {
                    flushInlineBuffer()
                    let tableMarkdown = renderTable(element)
                    if !tableMarkdown.isEmpty {
                        blocks.append(tableMarkdown)
                    }
                } else if tag == "p" || tag == "div" || tag == "section" || tag == "article" || tag == "header" || tag == "footer" || tag == "main" {
                    flushInlineBuffer()
                    if containsBlockLevelChild(element.children) {
                        blocks.append(contentsOf: renderBlockNodes(element.children, listDepth: listDepth))
                    } else {
                        let rendered = renderInlineNodes(element.children, preserveLineBreaks: true)
                        let trimmed = trimBlankEdges(rendered)
                        if !trimmed.isEmpty {
                            blocks.append(trimmed)
                        }
                    }
                } else if tag == "br" {
                    // インライン途中なら改行として蓄積し、先頭・単独の <br> は無視する
                    if !inlineBuffer.isEmpty {
                        inlineBuffer.append(node)
                    }
                } else {
                    inlineBuffer.append(node)
                }
            }
        }

        flushInlineBuffer()
        return blocks
    }

    /// `<pre>` 要素を Markdown フェンスコードブロックへ変換する
    /// - Parameter element: `<pre>` 要素ノード
    /// - Returns: フェンスコードブロック文字列
    private func renderCodeBlock(_ element: HTMLElement) -> String {
        let rawCode: String
        if let codeElement = firstDirectChild(named: "code", in: element.children) {
            rawCode = collectPreformattedText(from: codeElement.children)
        } else {
            rawCode = collectPreformattedText(from: element.children)
        }

        var normalizedCode = rawCode
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if normalizedCode.hasSuffix("\n") {
            normalizedCode.removeLast()
        }

        // コード内に連続バッククォートが含まれる場合はフェンス文字数を増やして衝突を避ける
        let maxRun = longestBacktickRun(in: normalizedCode)
        let fence = String(repeating: "`", count: max(3, maxRun + 1))
        return "\(fence)\n\(normalizedCode)\n\(fence)"
    }

    /// `<ul>` または `<ol>` 要素をネスト対応の Markdown リスト文字列へ変換する
    /// - Parameter listElement: `<ul>` または `<ol>` 要素
    /// - Parameter depth: 現在のインデント深さ（0 始まり）
    /// - Returns: Markdown リスト文字列
    private func renderList(_ listElement: HTMLElement, depth: Int) -> String {
        let isOrdered = listElement.tagName == "ol"
        let indent = String(repeating: "  ", count: depth)
        var lines: [String] = []
        var orderNumber = 1

        for child in listElement.children {
            guard case .element(let childElement) = child else { continue }
            if childElement.tagName == "li" {
                let marker = isOrdered ? "\(orderNumber). " : "- "
                orderNumber += 1

                var itemInlineNodes: [HTMLNode] = []
                var nestedLists: [HTMLElement] = []
                var extraBlocks: [HTMLNode] = []

                for liChild in childElement.children {
                    if case .element(let sub) = liChild {
                        if sub.tagName == "ul" || sub.tagName == "ol" {
                            nestedLists.append(sub)
                        } else if sub.tagName == "p" || sub.tagName == "div" {
                            if containsBlockLevelChild(sub.children) {
                                extraBlocks.append(liChild)
                            } else {
                                if !itemInlineNodes.isEmpty {
                                    itemInlineNodes.append(.element(HTMLElement(tagName: "br", attributes: [:], children: [])))
                                }
                                itemInlineNodes.append(contentsOf: sub.children)
                            }
                        } else if Self.blockLevelTags.contains(sub.tagName) {
                            extraBlocks.append(liChild)
                        } else {
                            itemInlineNodes.append(liChild)
                        }
                    } else {
                        itemInlineNodes.append(liChild)
                    }
                }

                let itemText = trimBlankEdges(renderInlineNodes(itemInlineNodes, preserveLineBreaks: true))
                let textLines = itemText.components(separatedBy: "\n")
                let firstLine = textLines.first ?? ""
                lines.append("\(indent)\(marker)\(firstLine)")

                let continuationIndent = indent + String(repeating: " ", count: marker.count)
                for extraLine in textLines.dropFirst() where !extraLine.isEmpty {
                    lines.append("\(continuationIndent)\(extraLine)")
                }

                if !extraBlocks.isEmpty {
                    let renderedExtra = renderBlockNodes(extraBlocks, listDepth: depth + 1)
                    for block in renderedExtra {
                        for blockLine in block.components(separatedBy: "\n") {
                            lines.append("\(continuationIndent)\(blockLine)")
                        }
                    }
                }

                for nested in nestedLists {
                    let nestedText = renderList(nested, depth: depth + 1)
                    if !nestedText.isEmpty {
                        lines.append(nestedText)
                    }
                }
            } else if childElement.tagName == "ul" || childElement.tagName == "ol" {
                // 不正に直下配置されたネストリストも安全に処理する
                let nestedText = renderList(childElement, depth: depth + 1)
                if !nestedText.isEmpty {
                    lines.append(nestedText)
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    /// `<table>` 要素を列揃え・セル内 `<br>`・パイプエスケープ対応の GFM テーブル文字列へ変換する
    /// - Parameter tableElement: `<table>` 要素
    /// - Returns: GFM テーブル Markdown 文字列
    private func renderTable(_ tableElement: HTMLElement) -> String {
        var rows: [[HTMLElement]] = []
        collectTableRows(from: tableElement.children, into: &rows)
        let nonEmptyRows = rows.filter { !$0.isEmpty }
        guard !nonEmptyRows.isEmpty else { return "" }

        let columnCount = nonEmptyRows.map(\.count).max() ?? 0
        guard columnCount > 0 else { return "" }

        // 各列の揃え指定をヘッダ行優先（未指定時は本体行から補完）で抽出する
        var alignments = Array(repeating: ColumnAlignment.none, count: columnCount)
        for row in nonEmptyRows {
            for col in 0..<min(row.count, columnCount) {
                if alignments[col] == .none {
                    let detected = extractColumnAlignment(from: row[col])
                    if detected != .none {
                        alignments[col] = detected
                    }
                }
            }
        }

        let headerCells = nonEmptyRows[0]
        let bodyRows = Array(nonEmptyRows.dropFirst())

        var mdLines: [String] = []
        mdLines.append(formatTableRow(headerCells, columnCount: columnCount))
        let separatorCells = alignments.map(\.markdownSeparator)
        mdLines.append("| \(separatorCells.joined(separator: " | ")) |")

        for row in bodyRows {
            mdLines.append(formatTableRow(row, columnCount: columnCount))
        }

        return mdLines.joined(separator: "\n")
    }

    /// テーブル内の `<tr>` 要素からセル（`<th>`/`<td>`）配列を再帰的に収集する
    /// - Parameter nodes: 走査対象のノード配列
    /// - Parameter rows: 収集先の行配列
    private func collectTableRows(from nodes: [HTMLNode], into rows: inout [[HTMLElement]]) {
        for node in nodes {
            guard case .element(let element) = node else { continue }
            switch element.tagName {
            case "thead", "tbody", "tfoot":
                collectTableRows(from: element.children, into: &rows)
            case "tr":
                let cells = element.children.compactMap { child -> HTMLElement? in
                    guard case .element(let cell) = child,
                          cell.tagName == "th" || cell.tagName == "td" else {
                        return nil
                    }
                    return cell
                }
                rows.append(cells)
            default:
                break
            }
        }
    }

    /// 1 行分のセル配列を GFM テーブル行文字列へフォーマットする
    /// - Parameter cells: セル要素配列
    /// - Parameter columnCount: テーブル全体の列数
    /// - Returns: `| cell1 | cell2 |` 形式の行文字列
    private func formatTableRow(_ cells: [HTMLElement], columnCount: Int) -> String {
        var renderedCells: [String] = []
        for col in 0..<columnCount {
            if col < cells.count {
                renderedCells.append(renderTableCellContent(cells[col]))
            } else {
                renderedCells.append("")
            }
        }
        return "| \(renderedCells.joined(separator: " | ")) |"
    }

    /// テーブルセル（`<th>`/`<td>`）の中身を GFM セル用テキストへ変換する（改行は `<br>`、パイプは `\|`）
    /// - Parameter cell: 変換対象のセル要素
    /// - Returns: セル用 Markdown 文字列
    private func renderTableCellContent(_ cell: HTMLElement) -> String {
        let parts = renderTableCellLines(cell.children)
        let joined = parts.joined(separator: "<br>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return escapeTablePipes(in: joined)
    }

    /// テーブルセル内の子ノードから改行区切りの行配列を抽出する
    /// - Parameter nodes: セル内の子ノード配列
    /// - Returns: 改行ごとのインライン Markdown 文字列配列
    private func renderTableCellLines(_ nodes: [HTMLNode]) -> [String] {
        var lines: [String] = []
        var currentInline: [HTMLNode] = []

        /// 現在蓄積中のインラインノードを 1 行分として確定する
        func flushCurrent() {
            guard !currentInline.isEmpty else { return }
            let rendered = renderInlineNodes(currentInline, preserveLineBreaks: true)
            for piece in rendered.components(separatedBy: "\n") {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    lines.append(trimmed)
                }
            }
            currentInline.removeAll()
        }

        for node in nodes {
            if case .element(let element) = node,
               element.tagName == "p" || element.tagName == "div" {
                flushCurrent()
                lines.append(contentsOf: renderTableCellLines(element.children))
            } else {
                currentInline.append(node)
            }
        }
        flushCurrent()
        return lines
    }

    /// テーブルセル文字列内の未エスケープなパイプ文字 `|` を `\|` へエスケープする
    /// - Parameter text: セル文字列
    /// - Returns: パイプエスケープ済みのセル文字列
    private func escapeTablePipes(in text: String) -> String {
        var result = ""
        var previousWasBackslash = false
        for ch in text {
            if ch == "|" && !previousWasBackslash {
                result.append("\\|")
                previousWasBackslash = false
            } else {
                result.append(ch)
                previousWasBackslash = (ch == "\\")
            }
        }
        return result
    }

    /// テーブルセルの列揃え種別を表す内部列挙型
    private enum ColumnAlignment: Equatable {
        /// 指定なし
        case none
        /// 左揃え
        case left
        /// 中央揃え
        case center
        /// 右揃え
        case right

        /// GFM テーブル区切り行用の記法文字列を返す
        /// - Returns: `---` / `:---` / `:---:` / `---:` のいずれか
        var markdownSeparator: String {
            switch self {
            case .none: return "---"
            case .left: return ":---"
            case .center: return ":---:"
            case .right: return "---:"
            }
        }
    }

    /// セル要素の `style` / `align` 属性から列揃えを判定する
    /// - Parameter cell: 判定対象のセル要素
    /// - Returns: 検出された列揃え種別
    private func extractColumnAlignment(from cell: HTMLElement) -> ColumnAlignment {
        if let style = cell.attributes["style"]?.lowercased() {
            let declarations = style.components(separatedBy: ";")
            for declaration in declarations {
                let pair = declaration.components(separatedBy: ":")
                guard pair.count == 2 else { continue }
                let key = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if key == "text-align" {
                    switch value {
                    case "left", "start": return .left
                    case "center": return .center
                    case "right", "end": return .right
                    default: break
                    }
                }
            }
        }
        if let align = cell.attributes["align"]?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            switch align {
            case "left": return .left
            case "center": return .center
            case "right": return .right
            default: break
            }
        }
        return .none
    }

    // MARK: - Markdown インライン変換

    /// インラインノード配列を Markdown 文字列へ変換する
    /// - Parameter nodes: 変換対象のインラインノード配列
    /// - Parameter preserveLineBreaks: `<br>` を `\n` として保持する場合は true
    /// - Returns: 変換されたインライン Markdown 文字列
    private func renderInlineNodes(_ nodes: [HTMLNode], preserveLineBreaks: Bool) -> String {
        var parts: [String] = []

        for node in nodes {
            switch node {
            case .text(let rawText):
                parts.append(normalizeInlineText(rawText))

            case .element(let element):
                switch element.tagName {
                case "br":
                    parts.append(preserveLineBreaks ? "\n" : " ")

                case "strong", "b":
                    let inner = renderInlineNodes(element.children, preserveLineBreaks: preserveLineBreaks)
                    parts.append(wrapInlineMarker(inner, marker: "**"))

                case "em", "i":
                    let inner = renderInlineNodes(element.children, preserveLineBreaks: preserveLineBreaks)
                    parts.append(wrapInlineMarker(inner, marker: "*"))

                case "del", "s", "strike":
                    let inner = renderInlineNodes(element.children, preserveLineBreaks: preserveLineBreaks)
                    parts.append(wrapInlineMarker(inner, marker: "~~"))

                case "code":
                    let codeText = collectPreformattedText(from: element.children)
                        .replacingOccurrences(of: "\r\n", with: " ")
                        .replacingOccurrences(of: "\n", with: " ")
                    parts.append(wrapInlineCode(codeText))

                case "a":
                    let label = renderInlineNodes(element.children, preserveLineBreaks: false)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let href = element.attributes["href"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !href.isEmpty && PreviewHTMLBuilder.isSafeLinkURL(href) {
                        let resolvedLabel = label.isEmpty ? href : label
                        parts.append("[\(resolvedLabel)](\(href))")
                    } else {
                        parts.append(label)
                    }

                case "span":
                    var inner = renderInlineNodes(element.children, preserveLineBreaks: preserveLineBreaks)
                    if let style = element.attributes["style"]?.lowercased() {
                        if style.contains("line-through") {
                            inner = wrapInlineMarker(inner, marker: "~~")
                        }
                        if style.contains("font-style") && style.contains("italic") {
                            inner = wrapInlineMarker(inner, marker: "*")
                        }
                        if style.contains("font-weight") && (style.contains("bold") || style.contains("700") || style.contains("600")) {
                            inner = wrapInlineMarker(inner, marker: "**")
                        }
                    }
                    parts.append(inner)

                default:
                    parts.append(renderInlineNodes(element.children, preserveLineBreaks: preserveLineBreaks))
                }
            }
        }

        // 各行の余計な前後スペースを整えつつ改行構造を保つ
        let combined = parts.joined()
        if preserveLineBreaks {
            return combined
                .components(separatedBy: "\n")
                .map { line in
                    line.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
                }
                .joined(separator: "\n")
        }
        return combined
    }

    /// インライン装飾マーカー（`**`, `*`, `~~`）でテキストを前後空白を外側に出して安全に囲む
    /// - Parameter text: 装飾対象のテキスト
    /// - Parameter marker: 開始・終了マーカー文字列
    /// - Returns: マーカーで囲まれた文字列（空白のみの場合は元の文字列）
    private func wrapInlineMarker(_ text: String, marker: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }
        let leadingSpaces = String(text.prefix { $0 == " " || $0 == "\t" })
        let trailingSpaces = String(text.reversed().prefix { $0 == " " || $0 == "\t" }.reversed())
        let core = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        return "\(leadingSpaces)\(marker)\(core)\(marker)\(trailingSpaces)"
    }

    /// インラインコード文字列を衝突しないバッククォート数で囲む
    /// - Parameter codeText: コード内容文字列
    /// - Returns: バッククォートで囲まれたインラインコード文字列
    private func wrapInlineCode(_ codeText: String) -> String {
        guard !codeText.isEmpty else { return "" }
        let maxRun = longestBacktickRun(in: codeText)
        let delimiter = String(repeating: "`", count: maxRun + 1)
        let needsPadding = codeText.hasPrefix("`") || codeText.hasSuffix("`")
        if needsPadding {
            return "\(delimiter) \(codeText) \(delimiter)"
        }
        return "\(delimiter)\(codeText)\(delimiter)"
    }

    /// テキスト中の連続改行・タブ・連続空白を単一スペースへ正規化する
    /// - Parameter text: 生のテキストノード文字列
    /// - Returns: 正規化済みのインラインテキスト
    private func normalizeInlineText(_ text: String) -> String {
        var result = ""
        var previousWasWhitespace = false
        for ch in text {
            if ch == "\n" || ch == "\r" || ch == "\t" || ch == " " || ch == "\u{00A0}" {
                if !previousWasWhitespace {
                    result.append(" ")
                    previousWasWhitespace = true
                }
            } else {
                result.append(ch)
                previousWasWhitespace = false
            }
        }
        return result
    }

    // MARK: - HTML クリーンアップ・シリアライズ

    /// DOM ノード配列からプレビュー専用ラッパー・エディタ補助属性・危険要素を除去してクリーン化する
    /// - Parameter nodes: 元の HTML ノード配列
    /// - Returns: クリーン化済みの HTML ノード配列
    private func cleanNodes(_ nodes: [HTMLNode]) -> [HTMLNode] {
        var result: [HTMLNode] = []

        for node in nodes {
            switch node {
            case .text(let text):
                let cleanedText = removeZeroWidthSpaces(text)
                if !cleanedText.isEmpty {
                    result.append(.text(cleanedText))
                }

            case .element(let element):
                let tag = element.tagName
                // 念のため危険タグをここでも完全に除外する
                if Self.forbiddenTags.contains(tag) {
                    continue
                }
                // エディタ本体ラッパーおよび横スクロール用テーブルラッパーをアンラップする
                if Self.isEditorOrTableWrapper(element) {
                    result.append(contentsOf: cleanNodes(element.children))
                    continue
                }

                let cleanedChildren = cleanNodes(element.children)
                let normalizedTag = normalizeSemanticHTMLTag(tag)
                let cleanedAttributes = cleanAttributes(element.attributes, forTag: normalizedTag)

                // 安全でないリンクは <a> タグを外してテキストのみ残す
                if normalizedTag == "a" {
                    let href = cleanedAttributes["href"] ?? ""
                    if href.isEmpty || !PreviewHTMLBuilder.isSafeLinkURL(href) {
                        result.append(contentsOf: cleanedChildren)
                        continue
                    }
                }

                // 属性を失った無意味な <span> はアンラップする
                if normalizedTag == "span" && cleanedAttributes.isEmpty {
                    result.append(contentsOf: cleanedChildren)
                    continue
                }

                result.append(.element(HTMLElement(
                    tagName: normalizedTag,
                    attributes: cleanedAttributes,
                    children: cleanedChildren
                )))
            }
        }

        return result
    }

    /// クリーン化済みノード配列を HTML 文字列へシリアライズする
    /// - Parameter nodes: シリアライズ対象のノード配列
    /// - Returns: HTML 断片文字列
    private func serializeNodesToHTML(_ nodes: [HTMLNode]) -> String {
        var output = ""
        for node in nodes {
            switch node {
            case .text(let text):
                output += LayoutAnalyzer.escapeHTML(text)
            case .element(let element):
                let attrString = serializeAttributes(element.attributes)
                if Self.voidTags.contains(element.tagName) {
                    output += "<\(element.tagName)\(attrString)>"
                } else {
                    let inner = serializeNodesToHTML(element.children)
                    output += "<\(element.tagName)\(attrString)>\(inner)</\(element.tagName)>"
                }
            }
        }
        return output
    }

    /// レガシー装飾タグをセマンティックな HTML タグ名へ正規化する
    /// - Parameter tag: 元の小文字タグ名
    /// - Returns: 正規化後のタグ名
    private func normalizeSemanticHTMLTag(_ tag: String) -> String {
        switch tag {
        case "b": return "strong"
        case "i": return "em"
        case "strike", "s": return "del"
        default: return tag
        }
    }

    /// 要素属性からエディタ補助属性・イベントハンドラ・危険 URL を除去して安全な属性辞書を返す
    /// - Parameter attributes: 元の属性辞書
    /// - Parameter tag: 対象タグ名
    /// - Returns: クリーン化済みの属性辞書
    private func cleanAttributes(_ attributes: [String: String], forTag tag: String) -> [String: String] {
        var cleaned: [String: String] = [:]
        for (rawKey, rawValue) in attributes {
            let key = rawKey.lowercased()
            // イベントハンドラ・エディタ補助属性を除去する
            if key.hasPrefix("on")
                || key == "contenteditable"
                || key == "spellcheck"
                || key.hasPrefix("data-ocrft-") {
                continue
            }
            if key == "id" && rawValue == "ocrft-editor" {
                continue
            }
            if key == "class" {
                let remainingClasses = rawValue
                    .components(separatedBy: .whitespacesAndNewlines)
                    .filter { !$0.isEmpty && $0 != "ocrft-editor" && $0 != "table-wrapper" }
                if !remainingClasses.isEmpty {
                    cleaned[key] = remainingClasses.joined(separator: " ")
                }
                continue
            }
            if key == "href" || key == "src" {
                let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if PreviewHTMLBuilder.isSafeLinkURL(trimmed) {
                    cleaned[key] = trimmed
                }
                continue
            }
            if key == "style" && tag == "span" {
                // contenteditable 編集時に WebKit が付与するインラインフォント指定のみの場合は除去する
                let trimmedStyle = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedStyle.isEmpty {
                    cleaned[key] = trimmedStyle
                }
                continue
            }
            cleaned[key] = rawValue
        }
        return cleaned
    }

    /// 属性辞書を決定論的なキー順で HTML 属性文字列へシリアライズする
    /// - Parameter attributes: シリアライズ対象の属性辞書
    /// - Returns: 先頭スペース付きの属性文字列（空の場合は空文字）
    private func serializeAttributes(_ attributes: [String: String]) -> String {
        guard !attributes.isEmpty else { return "" }
        return attributes.keys.sorted().map { key in
            let escapedValue = LayoutAnalyzer.escapeHTML(attributes[key] ?? "")
            return " \(key)=\"\(escapedValue)\""
        }.joined()
    }

    // MARK: - ヘルパー

    /// ゼロ幅スペース（WebKit 編集時の補助文字）を除去する
    /// - Parameter text: 対象文字列
    /// - Returns: ゼロ幅スペース除去後の文字列
    private func removeZeroWidthSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{200B}", with: "")
    }

    /// `<pre>` や `<code>` 内部のテキストを空白・改行を保持したまま収集する
    /// - Parameter nodes: 走査対象のノード配列
    /// - Returns: 結合された生テキスト文字列
    private func collectPreformattedText(from nodes: [HTMLNode]) -> String {
        var result = ""
        for node in nodes {
            switch node {
            case .text(let text):
                result += text
            case .element(let element):
                if element.tagName == "br" {
                    result += "\n"
                } else {
                    result += collectPreformattedText(from: element.children)
                }
            }
        }
        return result
    }

    /// ノード配列からプレーンテキストを抽出する
    /// - Parameter nodes: 走査対象のノード配列
    /// - Returns: 抽出されたテキスト文字列
    private func collectPlainText(from nodes: [HTMLNode]) -> String {
        var result = ""
        for node in nodes {
            switch node {
            case .text(let text):
                result += text
            case .element(let element):
                if element.tagName == "br" {
                    result += "\n"
                } else {
                    let inner = collectPlainText(from: element.children)
                    result += inner
                    if Self.blockLevelTags.contains(element.tagName) && !inner.hasSuffix("\n") {
                        result += "\n"
                    }
                }
            }
        }
        return result
    }

    /// ノード配列にブロックレベル要素が含まれているかどうかを判定する
    /// - Parameter nodes: 判定対象のノード配列
    /// - Returns: ブロック要素が含まれていれば true
    private func containsBlockLevelChild(_ nodes: [HTMLNode]) -> Bool {
        for node in nodes {
            if case .element(let element) = node {
                if Self.blockLevelTags.contains(element.tagName) || Self.isEditorOrTableWrapper(element) {
                    return true
                }
            }
        }
        return false
    }

    /// 直下の子要素から指定タグ名の最初の要素を検索する
    /// - Parameter tagName: 検索する小文字タグ名
    /// - Parameter nodes: 探索対象の子ノード配列
    /// - Returns: 見つかった要素（存在しなければ nil）
    private func firstDirectChild(named tagName: String, in nodes: [HTMLNode]) -> HTMLElement? {
        for node in nodes {
            if case .element(let element) = node, element.tagName == tagName {
                return element
            }
        }
        return nil
    }

    /// 文字列中に含まれる連続バッククォート `` ` `` の最大長を返す
    /// - Parameter text: 検索対象の文字列
    /// - Returns: 最大連続数
    private func longestBacktickRun(in text: String) -> Int {
        var maxRun = 0
        var currentRun = 0
        for ch in text {
            if ch == "`" {
                currentRun += 1
                if currentRun > maxRun {
                    maxRun = currentRun
                }
            } else {
                currentRun = 0
            }
        }
        return maxRun
    }

    /// 文字列先頭・末尾の空行および余分な空白を除去する
    /// - Parameter text: 対象文字列
    /// - Returns: トリム済み文字列
    private func trimBlankEdges(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    /// 最終的な Markdown 出力の過剰な連続空行や末尾空白を整える
    /// - Parameter markdown: 整形前の Markdown 文字列
    /// - Returns: 正規化済みの Markdown 文字列
    private func normalizeMarkdownOutput(_ markdown: String) -> String {
        var normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        while normalized.contains("\n\n\n") {
            normalized = normalized.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 要素がエディタ本体ラッパー（`#ocrft-editor`）またはテーブル横スクロール用ラッパー（`.table-wrapper`）かを判定する
    /// - Parameter element: 判定対象の要素
    /// - Returns: 補助ラッパー要素であれば true
    private static func isEditorOrTableWrapper(_ element: HTMLElement) -> Bool {
        guard element.tagName == "div" else { return false }
        if element.attributes["id"] == "ocrft-editor" {
            return true
        }
        if let classAttr = element.attributes["class"] {
            let classes = Set(classAttr.components(separatedBy: .whitespacesAndNewlines))
            if classes.contains("table-wrapper") || classes.contains("ocrft-editor") {
                return true
            }
        }
        return false
    }

    /// タグ名が見出しタグ（`h1`〜`h6`）かどうかを判定する
    /// - Parameter tag: 小文字タグ名
    /// - Returns: `h1`〜`h6` であれば true
    private static func isHeadingTag(_ tag: String) -> Bool {
        tag.count == 2 && tag.hasPrefix("h") && ("1"..."6").contains(String(tag.dropFirst()))
    }

    /// ブロックレベル要素とみなすタグ名集合
    private static let blockLevelTags: Set<String> = [
        "h1", "h2", "h3", "h4", "h5", "h6",
        "p", "div", "blockquote", "pre", "ul", "ol", "li",
        "table", "thead", "tbody", "tfoot", "tr", "hr",
        "section", "article", "header", "footer", "main"
    ]

    /// 終了タグを持たない HTML5 void タグ集合
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img",
        "input", "link", "meta", "param", "source", "track", "wbr"
    ]

    /// HTML 出力から常に除外する危険・非許可タグ集合
    private static let forbiddenTags: Set<String> = [
        "script", "iframe", "object", "embed", "applet", "noscript", "meta", "base", "link", "style"
    ]
}

// MARK: - 軽量 HTML フラグメントパーサ

/// 軽量 DOM ツリーを構成する HTML ノード列挙型
private enum HTMLNode {
    /// テキストノード（HTML エンティティデコード済み）
    case text(String)
    /// 要素ノード
    case element(HTMLElement)
}

/// HTML 要素を表す内部構造体
private struct HTMLElement {
    /// 小文字化されたタグ名
    let tagName: String
    /// 小文字キーの属性辞書（値はデコード済み）
    let attributes: [String: String]
    /// 子ノード配列
    var children: [HTMLNode]
}

/// HTML 断片を決定論的に軽量 DOM ツリーへ解析する純 Swift パーサ
private enum HTMLFragmentParser {
    /// 終了タグを持たない void 要素集合
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img",
        "input", "link", "meta", "param", "source", "track", "wbr"
    ]

    /// HTML 文字列をノード配列へ解析する
    /// - Parameter html: 解析対象の HTML 断片文字列
    /// - Returns: ルートレベルの HTMLNode 配列
    static func parse(_ html: String) -> [HTMLNode] {
        var stack: [HTMLElement] = [HTMLElement(tagName: "__root__", attributes: [:], children: [])]
        var index = html.startIndex

        while index < html.endIndex {
            if html[index] == "<" {
                // HTML コメント <!-- ... -->
                if html[index...].hasPrefix("<!--") {
                    if let endRange = html.range(of: "-->", range: index..<html.endIndex) {
                        index = endRange.upperBound
                        continue
                    } else {
                        break
                    }
                }

                // DOCTYPE や XML 宣言 <!...> / <?...>
                let nextIndex = html.index(after: index)
                if nextIndex < html.endIndex && (html[nextIndex] == "!" || html[nextIndex] == "?") {
                    if let gtIndex = html[index...].firstIndex(of: ">") {
                        index = html.index(after: gtIndex)
                        continue
                    } else {
                        break
                    }
                }

                // タグ終端 `>` を引用符内の `>` を避けつつ探索する
                if let tagEnd = findTagEnd(in: html, from: index) {
                    let rawTag = String(html[html.index(after: index)..<tagEnd])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    index = html.index(after: tagEnd)

                    if rawTag.isEmpty {
                        continue
                    }

                    if rawTag.hasPrefix("/") {
                        // 閉じタグ: スタック内に一致する開始タグがあればそこまで閉じる
                        let closingName = rawTag
                            .dropFirst()
                            .prefix { !$0.isWhitespace && $0 != "/" }
                            .lowercased()
                        closeElement(named: closingName, stack: &stack)
                    } else {
                        let isSelfClosing = rawTag.hasSuffix("/")
                        let cleanTagContent = isSelfClosing
                            ? String(rawTag.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                            : rawTag

                        if let parsed = parseOpeningTag(cleanTagContent) {
                            let element = HTMLElement(
                                tagName: parsed.name,
                                attributes: parsed.attributes,
                                children: []
                            )
                            if isSelfClosing || voidTags.contains(parsed.name) {
                                appendNode(.element(element), to: &stack)
                            } else {
                                stack.append(element)
                            }
                        }
                    }
                    continue
                }
            }

            // 次の `<` までをテキストノードとして取り込む
            let nextTagStart = html[html.index(after: index)...].firstIndex(of: "<") ?? html.endIndex
            let rawText = String(html[index..<nextTagStart])
            let decodedText = decodeHTMLEntities(rawText)
            if !decodedText.isEmpty {
                appendNode(.text(decodedText), to: &stack)
            }
            index = nextTagStart
        }

        // 未閉じ要素をすべてルートへ畳み込む
        while stack.count > 1 {
            let completed = stack.removeLast()
            appendNode(.element(completed), to: &stack)
        }

        return stack.first?.children ?? []
    }

    /// 現在のスタック末尾要素の子ノードへノードを追加する
    /// - Parameter node: 追加するノード
    /// - Parameter stack: 解析中の要素スタック
    private static func appendNode(_ node: HTMLNode, to stack: inout [HTMLElement]) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].children.append(node)
    }

    /// 指定タグ名に対応する開始要素までスタックを巻き戻して閉じる
    /// - Parameter tagName: 閉じる対象の小文字タグ名
    /// - Parameter stack: 解析中の要素スタック
    private static func closeElement(named tagName: String, stack: inout [HTMLElement]) {
        guard !tagName.isEmpty else { return }
        guard let matchIndex = stack.lastIndex(where: { $0.tagName == tagName }), matchIndex > 0 else {
            return
        }
        while stack.count - 1 >= matchIndex {
            let completed = stack.removeLast()
            appendNode(.element(completed), to: &stack)
        }
    }

    /// 引用符内部をスキップしながらタグの終端 `>` インデックスを探索する
    /// - Parameter html: HTML 文字列
    /// - Parameter start: `<` の位置
    /// - Returns: 対応する `>` のインデックス（見つからなければ nil）
    private static func findTagEnd(in html: String, from start: String.Index) -> String.Index? {
        var idx = html.index(after: start)
        var quote: Character? = nil
        while idx < html.endIndex {
            let ch = html[idx]
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                }
            } else {
                if ch == "\"" || ch == "'" {
                    quote = ch
                } else if ch == ">" {
                    return idx
                }
            }
            idx = html.index(after: idx)
        }
        return nil
    }

    /// 開始タグの中身文字列からタグ名と属性辞書を解析する
    /// - Parameter content: `<` と `>` を除いた開始タグ文字列
    /// - Returns: 小文字タグ名と属性辞書のタプル（タグ名が不正な場合は nil）
    private static func parseOpeningTag(_ content: String) -> (name: String, attributes: [String: String])? {
        var idx = content.startIndex
        let nameStart = idx
        while idx < content.endIndex, !content[idx].isWhitespace, content[idx] != "/" {
            idx = content.index(after: idx)
        }
        let rawName = String(content[nameStart..<idx]).lowercased()
        guard !rawName.isEmpty, let firstScalar = rawName.unicodeScalars.first,
              CharacterSet.letters.contains(firstScalar) else {
            return nil
        }

        var attributes: [String: String] = [:]
        while idx < content.endIndex {
            while idx < content.endIndex, content[idx].isWhitespace {
                idx = content.index(after: idx)
            }
            if idx >= content.endIndex { break }

            let keyStart = idx
            while idx < content.endIndex, !content[idx].isWhitespace, content[idx] != "=" {
                idx = content.index(after: idx)
            }
            let key = String(content[keyStart..<idx]).lowercased()
            guard !key.isEmpty else { break }

            while idx < content.endIndex, content[idx].isWhitespace {
                idx = content.index(after: idx)
            }

            if idx < content.endIndex && content[idx] == "=" {
                idx = content.index(after: idx)
                while idx < content.endIndex, content[idx].isWhitespace {
                    idx = content.index(after: idx)
                }
                guard idx < content.endIndex else {
                    attributes[key] = ""
                    break
                }

                let value: String
                if content[idx] == "\"" || content[idx] == "'" {
                    let quote = content[idx]
                    idx = content.index(after: idx)
                    let valStart = idx
                    while idx < content.endIndex && content[idx] != quote {
                        idx = content.index(after: idx)
                    }
                    value = decodeHTMLEntities(String(content[valStart..<idx]))
                    if idx < content.endIndex {
                        idx = content.index(after: idx)
                    }
                } else {
                    let valStart = idx
                    while idx < content.endIndex, !content[idx].isWhitespace {
                        idx = content.index(after: idx)
                    }
                    value = decodeHTMLEntities(String(content[valStart..<idx]))
                }
                attributes[key] = value
            } else {
                attributes[key] = ""
            }
        }

        return (rawName, attributes)
    }

    /// 名前付き文字参照および数値文字参照（10進・16進）を通常文字へデコードする
    /// - Parameter text: デコード対象の文字列
    /// - Returns: デコード後の文字列
    static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        var result = ""
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "&",
               let semicolon = text[idx...].firstIndex(of: ";") {
                let entity = String(text[text.index(after: idx)..<semicolon])
                if let decoded = decodeSingleEntity(entity) {
                    result += decoded
                    idx = text.index(after: semicolon)
                    continue
                }
            }
            result.append(text[idx])
            idx = text.index(after: idx)
        }
        return result
    }

    /// 単一の HTML エンティティ名（`&` と `;` を除いた部分）を文字へ変換する
    /// - Parameter entity: エンティティ名または数値参照文字列
    /// - Returns: デコードされた文字文字列（未対応の場合は nil）
    private static func decodeSingleEntity(_ entity: String) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "nbsp": return " "
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                let hex = String(entity.dropFirst(2))
                if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                    return String(scalar)
                }
            } else if entity.hasPrefix("#") {
                let dec = String(entity.dropFirst())
                if let code = UInt32(dec, radix: 10), let scalar = UnicodeScalar(code) {
                    return String(scalar)
                }
            }
            return nil
        }
    }
}
