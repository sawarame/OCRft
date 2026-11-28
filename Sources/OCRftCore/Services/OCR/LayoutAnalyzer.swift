import CoreGraphics
import Foundation

/// 認識済みテキストブロックの幾何学情報から表・見出し・リスト・段落構造を復元する純粋 Swift 解析エンジン
public struct LayoutAnalyzer: Sendable {
    /// 同一行クラスタリングの垂直方向許容比率（ボックス高さに対する centerY 差の割合）
    public let rowClusteringThresholdRatio: CGFloat
    /// 見出しと判定するための本文サイズ（最頻値）に対する倍率閾値
    public let headingScaleThreshold: CGFloat

    /// LayoutAnalyzer を初期化する
    /// - Parameter rowClusteringThresholdRatio: 行クラスタリングの centerY 許容比率（デフォルト 0.45）
    /// - Parameter headingScaleThreshold: 見出し判定の本文サイズ倍率（デフォルト 1.25）
    /// - Returns: 初期化された LayoutAnalyzer インスタンス
    public init(
        rowClusteringThresholdRatio: CGFloat = 0.45,
        headingScaleThreshold: CGFloat = 1.25
    ) {
        self.rowClusteringThresholdRatio = rowClusteringThresholdRatio
        self.headingScaleThreshold = headingScaleThreshold
    }

    /// 認識済みブロック配列を解析し、Markdown / HTML / Plain Text を含む StructuredDocument を生成する
    /// - Parameter blocks: 左上原点に正規化された RecognizedBlock の配列
    /// - Returns: 構造解析済みの StructuredDocument
    public func analyze(_ blocks: [RecognizedBlock]) -> StructuredDocument {
        // 空白のみのブロックは事前に除外する
        let validBlocks = blocks.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !validBlocks.isEmpty else {
            return .empty
        }

        // 1. 行クラスタリングを実行し、各ブロックに行番号を割り当てる
        let lineClusters = clusterIntoLines(validBlocks)
        let indexedBlocks = lineClusters.flatMap(\.blocks)

        // 2. 表領域と非テーブルテキスト領域を Y 座標順のセクション列へ分割する
        let rawSections = partitionSections(from: lineClusters)

        // 3. 本文フォントサイズ（最頻値）と非テーブル基準左端を算出する
        let nonTableBlocks = rawSections.flatMap { section -> [RecognizedBlock] in
            switch section {
            case .table:
                return []
            case .textLines(let lines):
                return lines.flatMap(\.blocks)
            }
        }
        let bodyFontHeight = calculateModalFontHeight(
            from: nonTableBlocks.isEmpty ? indexedBlocks : nonTableBlocks
        )
        let nonTableBaseMinX = nonTableBlocks.map(\.minX).min() ?? 0.0
        let documentRightEdge = indexedBlocks.map(\.maxX).max() ?? 1.0
        let nonTableBlockCount = nonTableBlocks.count

        // 4. 各セクションを構造化要素へ変換し、メタ情報を集計する
        var structuredSections: [StructuredSection] = []
        var tableCount = 0
        var primaryTableRows: Int?
        var primaryTableColumns: Int?
        var headingCount = 0
        var listItemCount = 0

        for rawSection in rawSections {
            switch rawSection {
            case .table(let rows):
                tableCount += 1
                if primaryTableRows == nil {
                    primaryTableRows = rows.count
                    primaryTableColumns = rows.first?.count
                }
                structuredSections.append(.table(rows: rows))

            case .textLines(let lines):
                let textSections = classifyTextLines(
                    lines,
                    bodyFontHeight: bodyFontHeight,
                    baseMinX: nonTableBaseMinX,
                    documentRightEdge: documentRightEdge,
                    totalNonTableBlockCount: nonTableBlockCount
                )
                for textSection in textSections {
                    switch textSection {
                    case .heading:
                        headingCount += 1
                    case .list(let items):
                        listItemCount += items.count
                    case .paragraph, .table:
                        break
                    }
                    structuredSections.append(textSection)
                }
            }
        }

        // 5. ドキュメント全体の構造タイプを判定する
        let structureType: DocumentStructureType
        if tableCount > 0 {
            structureType = .table
        } else if headingCount > 0 || listItemCount > 0 {
            structureType = .document
        } else {
            structureType = .plain
        }

        // 6. 各出力フォーマットを生成する
        let markdown = renderMarkdown(structuredSections)
        let html = renderHTML(structuredSections)
        let plainText = renderPlainText(structuredSections)

        let metadata = DetectionMetadata(
            blockCount: indexedBlocks.count,
            lineCount: lineClusters.count,
            tableCount: tableCount,
            primaryTableRowCount: primaryTableRows,
            primaryTableColumnCount: primaryTableColumns,
            headingCount: headingCount,
            listItemCount: listItemCount
        )

        return StructuredDocument(
            structureType: structureType,
            markdown: markdown,
            html: html,
            plainText: plainText,
            blocks: indexedBlocks,
            metadata: metadata
        )
    }

    // MARK: - 1. 行クラスタリング

    /// centerY がボックス高さの許容比率（45%）以内に収まるブロック同士を同一行にグルーピングする
    /// - Parameter blocks: 正規化済みの認識ブロック配列
    /// - Returns: Y 座標昇順に整列され、行番号が付与された LineCluster 配列
    internal func clusterIntoLines(_ blocks: [RecognizedBlock]) -> [LineCluster] {
        let sortedByY = blocks.sorted { lhs, rhs in
            if abs(lhs.centerY - rhs.centerY) > 0.0001 {
                return lhs.centerY < rhs.centerY
            }
            return lhs.minX < rhs.minX
        }

        var workingGroups: [[RecognizedBlock]] = []

        for block in sortedByY {
            var matchedIndex: Int?
            var smallestDiff = CGFloat.greatestFiniteMagnitude

            for (index, group) in workingGroups.enumerated() {
                let groupCenterY = group.map(\.centerY).reduce(0, +) / CGFloat(group.count)
                let groupAvgHeight = group.map(\.boundingBox.height).reduce(0, +) / CGFloat(group.count)
                let referenceHeight = max(groupAvgHeight, block.boundingBox.height)
                let threshold = referenceHeight * rowClusteringThresholdRatio
                let diff = abs(block.centerY - groupCenterY)

                if diff <= threshold && diff < smallestDiff {
                    smallestDiff = diff
                    matchedIndex = index
                }
            }

            if let matchedIndex {
                workingGroups[matchedIndex].append(block)
            } else {
                workingGroups.append([block])
            }
        }

        // 行自体を上端 Y 座標昇順に並べ、行内を X 座標昇順に並べて lineIndex を付与する
        let orderedGroups = workingGroups.sorted { lhs, rhs in
            let lhsTop = lhs.map(\.minY).min() ?? 0
            let rhsTop = rhs.map(\.minY).min() ?? 0
            return lhsTop < rhsTop
        }

        return orderedGroups.enumerated().map { lineIndex, group in
            let sortedBlocks = group.sorted { $0.minX < $1.minX }.map { block -> RecognizedBlock in
                var updated = block
                updated.lineIndex = lineIndex
                return updated
            }
            let segments = buildHorizontalSegments(for: sortedBlocks)
            return LineCluster(lineIndex: lineIndex, blocks: sortedBlocks, segments: segments)
        }
    }

    /// 同一行内のブロックを水平ギャップに基づいてセル候補（セグメント）に統合する
    /// - Parameter blocks: X 座標昇順にソートされた同一行ブロック配列
    /// - Returns: 水平セグメント配列
    private func buildHorizontalSegments(for blocks: [RecognizedBlock]) -> [HorizontalSegment] {
        guard !blocks.isEmpty else { return [] }
        let averageHeight = blocks.map(\.boundingBox.height).reduce(0, +) / CGFloat(blocks.count)
        // 通常の単語スペースは同一セグメントに結合し、明確な空白ギャップを列区切りとみなす
        let mergeGapThreshold = max(averageHeight * 0.65, 0.015)

        var segments: [HorizontalSegment] = []
        var currentBlocks: [RecognizedBlock] = [blocks[0]]

        for block in blocks.dropFirst() {
            let previousMaxX = currentBlocks.map(\.maxX).max() ?? 0
            let gap = block.minX - previousMaxX
            if gap <= mergeGapThreshold {
                currentBlocks.append(block)
            } else {
                segments.append(makeSegment(from: currentBlocks))
                currentBlocks = [block]
            }
        }
        segments.append(makeSegment(from: currentBlocks))
        return segments
    }

    /// 同一セグメント内のブロック群から結合済みテキストと外接矩形を持つ HorizontalSegment を生成する
    /// - Parameter blocks: 結合対象のブロック配列
    /// - Returns: 生成された HorizontalSegment
    private func makeSegment(from blocks: [RecognizedBlock]) -> HorizontalSegment {
        let combinedText = joinAdjacentTexts(blocks.map(\.text))
        let minX = blocks.map(\.minX).min() ?? 0
        let maxX = blocks.map(\.maxX).max() ?? 0
        let minY = blocks.map(\.minY).min() ?? 0
        let maxY = blocks.map(\.maxY).max() ?? 0
        return HorizontalSegment(
            text: combinedText,
            minX: minX,
            maxX: maxX,
            minY: minY,
            maxY: maxY
        )
    }

    // MARK: - 2. 表構造の検出とセクション分割

    /// 行クラスタ配列から連続する表領域と非テーブル領域を検出し、Y 座標順のセクション配列を返す
    /// - Parameter lines: 行クラスタ配列
    /// - Returns: 表セクションとテキスト行群セクションが Y 順に並んだ配列
    private func partitionSections(from lines: [LineCluster]) -> [RawSection] {
        var sections: [RawSection] = []
        var pendingTextLines: [LineCluster] = []
        var index = 0

        while index < lines.count {
            // 複数列候補（2 セグメント以上）を持つ行から連続表領域の探索を開始する
            if lines[index].segments.count >= 2 {
                var endIndex = index
                while endIndex + 1 < lines.count {
                    let currentLine = lines[endIndex]
                    let nextLine = lines[endIndex + 1]
                    let verticalGap = nextLine.minY - currentLine.maxY
                    let maxAllowedGap = max(currentLine.averageHeight, nextLine.averageHeight) * 3.5

                    // 垂直間隔が極端に離れている場合は別セクションとして区切る
                    if verticalGap > maxAllowedGap {
                        break
                    }

                    if nextLine.segments.count >= 2 {
                        endIndex += 1
                    } else if endIndex + 2 < lines.count && lines[endIndex + 2].segments.count >= 2 {
                        // 表途中で空セルが多く 1 セグメントのみになった行は、幅が表全体幅の 65% 未満なら表内行として許容する
                        let candidateSpan = nextLine.maxX - nextLine.minX
                        let tableSpan = max(currentLine.maxX, lines[endIndex + 2].maxX)
                            - min(currentLine.minX, lines[endIndex + 2].minX)
                        let nextGap = lines[endIndex + 2].minY - nextLine.maxY
                        if tableSpan > 0 && candidateSpan < tableSpan * 0.65 && nextGap <= maxAllowedGap {
                            endIndex += 1
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }

                let candidateLines = Array(lines[index...endIndex])
                if let tableGrid = extractTableGrid(from: candidateLines) {
                    if !pendingTextLines.isEmpty {
                        sections.append(.textLines(pendingTextLines))
                        pendingTextLines.removeAll()
                    }
                    sections.append(.table(rows: tableGrid))
                    index = endIndex + 1
                    continue
                }
            }

            pendingTextLines.append(lines[index])
            index += 1
        }

        if !pendingTextLines.isEmpty {
            sections.append(.textLines(pendingTextLines))
        }

        return sections
    }

    /// 連続する複数列候補行から列トラックを推定し、2 列以上 × 2 行以上の表グリッドを構築する
    /// - Parameter candidateLines: 表候補の連続行配列
    /// - Returns: 表条件を満たす場合は 2 次元文字列配列（先頭行がヘッダ）、満たさない場合は nil
    private func extractTableGrid(from candidateLines: [LineCluster]) -> [[String]]? {
        guard candidateLines.count >= 2 else { return nil }

        // 全セグメントの X 座標区間から水平重なりベースの列トラックを構築する
        struct IndexedSegment {
            let rowIndex: Int
            let segment: HorizontalSegment
        }

        let allSegments: [IndexedSegment] = candidateLines.enumerated().flatMap { rowIndex, line in
            line.segments.map { IndexedSegment(rowIndex: rowIndex, segment: $0) }
        }.sorted { lhs, rhs in
            if abs(lhs.segment.minX - rhs.segment.minX) > 0.0001 {
                return lhs.segment.minX < rhs.segment.minX
            }
            return lhs.segment.maxX < rhs.segment.maxX
        }

        struct ColumnTrack {
            var minX: CGFloat
            var maxX: CGFloat
            var occupiedRows: Set<Int>

            var centerX: CGFloat { (minX + maxX) / 2.0 }
        }

        var tracks: [ColumnTrack] = []
        let horizontalTolerance: CGFloat = 0.01

        for item in allSegments {
            let seg = item.segment
            var bestTrackIndex: Int?
            var bestOverlap: CGFloat = -1

            for (trackIndex, track) in tracks.enumerated() {
                // 同一行の別セグメントは必ず別列とする
                if track.occupiedRows.contains(item.rowIndex) {
                    continue
                }
                let overlap = min(seg.maxX, track.maxX) - max(seg.minX, track.minX)
                if overlap >= -horizontalTolerance && overlap > bestOverlap {
                    bestOverlap = overlap
                    bestTrackIndex = trackIndex
                }
            }

            if let trackIndex = bestTrackIndex {
                tracks[trackIndex].minX = min(tracks[trackIndex].minX, seg.minX)
                tracks[trackIndex].maxX = max(tracks[trackIndex].maxX, seg.maxX)
                tracks[trackIndex].occupiedRows.insert(item.rowIndex)
            } else {
                tracks.append(
                    ColumnTrack(minX: seg.minX, maxX: seg.maxX, occupiedRows: [item.rowIndex])
                )
            }
        }

        // 列トラックを左から右へ整列する
        let sortedTracks = tracks.sorted { $0.minX < $1.minX }
        guard sortedTracks.count >= 2 else { return nil }

        // 各行のセグメントを対応する列トラックへ配置する
        var grid: [[String]] = Array(
            repeating: Array(repeating: "", count: sortedTracks.count),
            count: candidateLines.count
        )

        for (rowIndex, line) in candidateLines.enumerated() {
            for segment in line.segments {
                let targetColumn = bestColumnIndex(for: segment, in: sortedTracks.map { ($0.minX, $0.maxX) })
                if grid[rowIndex][targetColumn].isEmpty {
                    grid[rowIndex][targetColumn] = segment.text
                } else {
                    grid[rowIndex][targetColumn] = joinAdjacentTexts([grid[rowIndex][targetColumn], segment.text])
                }
            }
        }

        // 完全に空の列があれば除去し、2 列以上 × 2 行以上であることを最終検証する
        let nonEmptyColumnIndices = (0..<sortedTracks.count).filter { colIndex in
            grid.contains { !$0[colIndex].isEmpty }
        }
        guard nonEmptyColumnIndices.count >= 2 else { return nil }

        let compactedGrid = grid.map { row in
            nonEmptyColumnIndices.map { row[$0] }
        }

        let multiColumnRowCount = compactedGrid.filter { row in
            row.filter { !$0.isEmpty }.count >= 2
        }.count

        guard compactedGrid.count >= 2, multiColumnRowCount >= 2 else {
            return nil
        }

        return compactedGrid
    }

    /// セグメントに最も適合する列トラックのインデックスを求める
    /// - Parameter segment: 割り当て対象の水平セグメント
    /// - Parameter trackRanges: 各列トラックの (minX, maxX) 配列
    /// - Returns: 最適な列インデックス
    private func bestColumnIndex(
        for segment: HorizontalSegment,
        in trackRanges: [(minX: CGFloat, maxX: CGFloat)]
    ) -> Int {
        var bestIndex = 0
        var bestOverlap: CGFloat = -CGFloat.greatestFiniteMagnitude

        for (index, range) in trackRanges.enumerated() {
            let overlap = min(segment.maxX, range.maxX) - max(segment.minX, range.minX)
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestIndex = index
            }
        }

        if bestOverlap > 0 {
            return bestIndex
        }

        // 重なりがない場合は中心 X 距離が最小の列を選ぶ
        let segCenter = (segment.minX + segment.maxX) / 2.0
        var nearestIndex = 0
        var minDistance = CGFloat.greatestFiniteMagnitude
        for (index, range) in trackRanges.enumerated() {
            let trackCenter = (range.minX + range.maxX) / 2.0
            let distance = abs(segCenter - trackCenter)
            if distance < minDistance {
                minDistance = distance
                nearestIndex = index
            }
        }
        return nearestIndex
    }

    // MARK: - 3. テキスト階層の検出（非テーブル領域）

    /// フォント高さ配列から最頻値（本文サイズ）を算出する
    /// - Parameter blocks: 対象の認識ブロック配列
    /// - Returns: 最頻値として推定された本文フォント高さ
    internal func calculateModalFontHeight(from blocks: [RecognizedBlock]) -> CGFloat {
        guard !blocks.isEmpty else { return 0.02 }

        // 0.005 単位で量子化してバケットごとの頻度を数える
        let bucketStep: CGFloat = 0.005
        var bucketCounts: [Int: (count: Int, sum: CGFloat)] = [:]

        for block in blocks {
            let height = max(block.estimatedFontHeight, 0.001)
            let bucketKey = Int((height / bucketStep).rounded())
            let existing = bucketCounts[bucketKey] ?? (0, 0)
            bucketCounts[bucketKey] = (existing.count + 1, existing.sum + height)
        }

        // 最頻バケットを選ぶ（同数の場合は本文とみなしやすい小さい高さ側を優先）
        let bestBucket = bucketCounts.min { lhs, rhs in
            if lhs.value.count != rhs.value.count {
                return lhs.value.count > rhs.value.count
            }
            return lhs.key < rhs.key
        }

        if let best = bestBucket?.value, best.count > 0 {
            return best.sum / CGFloat(best.count)
        }
        return blocks.map(\.estimatedFontHeight).reduce(0, +) / CGFloat(blocks.count)
    }

    /// 非テーブル行群を見出し・リスト・段落セクションへ分類する（折り返しと意図的な改行を判別する）
    /// - Parameter lines: 非テーブル領域の行クラスタ配列
    /// - Parameter bodyFontHeight: 最頻値として算出された本文フォント高さ
    /// - Parameter baseMinX: 非テーブル領域の基準左端 X 座標
    /// - Parameter documentRightEdge: ドキュメント全体の最大右端 X 座標
    /// - Parameter totalNonTableBlockCount: 非テーブル領域の総ブロック数
    /// - Returns: 分類済みの StructuredSection 配列
    private func classifyTextLines(
        _ lines: [LineCluster],
        bodyFontHeight: CGFloat,
        baseMinX: CGFloat,
        documentRightEdge: CGFloat,
        totalNonTableBlockCount: Int
    ) -> [StructuredSection] {
        var result: [StructuredSection] = []
        var pendingHeadingLines: [LineCluster] = []
        var pendingListItems: [ListItem] = []
        var pendingParagraphLines: [String] = []
        var previousParagraphLine: LineCluster?

        let indentUnit = max(bodyFontHeight * 1.2, 0.025)
        let paragraphBreakGap = max(bodyFontHeight * 1.1, 0.02)

        func flushHeading() {
            if !pendingHeadingLines.isEmpty {
                let parts = pendingHeadingLines.map {
                    $0.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                result.append(.heading(text: joinAdjacentTexts(parts)))
                pendingHeadingLines.removeAll()
            }
        }

        func flushList() {
            if !pendingListItems.isEmpty {
                result.append(.list(items: pendingListItems))
                pendingListItems.removeAll()
            }
        }

        func flushParagraph() {
            if !pendingParagraphLines.isEmpty {
                result.append(.paragraph(lines: pendingParagraphLines))
                pendingParagraphLines.removeAll()
                previousParagraphLine = nil
            }
        }

        for line in lines {
            let lineText = line.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lineText.isEmpty else { continue }

            // 行頭記号・インデントによるリスト判定
            if let strippedListText = stripListMarker(from: lineText) {
                flushHeading()
                flushParagraph()
                let rawIndent = max(0, line.minX - baseMinX)
                let indentLevel = min(Int((rawIndent / indentUnit).rounded(.down)), 4)
                pendingListItems.append(ListItem(text: strippedListText, indentLevel: indentLevel))
                continue
            }

            let isHeadingBySize = line.averageFontHeight >= bodyFontHeight * headingScaleThreshold

            // 直前に見出し行があり、折り返し見出しの続きと判定できる場合は同一見出しとして結合する
            if let firstHeading = pendingHeadingLines.first,
               let previousHeading = pendingHeadingLines.last,
               shouldContinueHeading(
                   line: line,
                   firstHeadingLine: firstHeading,
                   previousHeadingLine: previousHeading,
                   isHeadingBySize: isHeadingBySize,
                   bodyFontHeight: bodyFontHeight,
                   documentRightEdge: documentRightEdge,
                   totalNonTableBlockCount: totalNonTableBlockCount
               ) {
                pendingHeadingLines.append(line)
                continue
            }

            // 新規の見出し行として開始する
            if isHeadingBySize {
                flushHeading()
                flushList()
                flushParagraph()
                pendingHeadingLines = [line]
                continue
            }

            // 段落として扱う（折り返しなら前行と 1 行に結合し、意図的な改行なら改行を維持する）
            flushHeading()
            flushList()
            if let prev = previousParagraphLine {
                let verticalGap = line.minY - prev.maxY
                if verticalGap > paragraphBreakGap {
                    flushParagraph()
                    pendingParagraphLines.append(lineText)
                } else if isSoftWrappedContinuation(
                    from: prev,
                    to: line,
                    anchorMinX: prev.minX,
                    containerRightEdge: documentRightEdge
                ), let lastLineText = pendingParagraphLines.popLast() {
                    pendingParagraphLines.append(joinAdjacentTexts([lastLineText, lineText]))
                } else {
                    pendingParagraphLines.append(lineText)
                }
            } else {
                pendingParagraphLines.append(lineText)
            }
            previousParagraphLine = line
        }

        flushHeading()
        flushList()
        flushParagraph()
        return result
    }

    /// 対象の行が直前の見出し行から折り返された続きの行かどうかを幾何学情報で判定する
    /// - Parameter line: 判定対象の現在行
    /// - Parameter firstHeadingLine: 見出しの先頭行
    /// - Parameter previousHeadingLine: 直前の見出し行
    /// - Parameter isHeadingBySize: 現在行自体が見出しサイズ閾値（最頻値 1.25 倍以上）を満たすか
    /// - Parameter bodyFontHeight: 最頻値として算出された本文フォント高さ
    /// - Parameter documentRightEdge: ドキュメント全体の最大右端 X 座標
    /// - Parameter totalNonTableBlockCount: 非テーブル領域の総ブロック数
    /// - Returns: 同一見出しの折り返し行として結合すべき場合は true
    private func shouldContinueHeading(
        line: LineCluster,
        firstHeadingLine: LineCluster,
        previousHeadingLine: LineCluster,
        isHeadingBySize: Bool,
        bodyFontHeight: CGFloat,
        documentRightEdge: CGFloat,
        totalNonTableBlockCount: Int
    ) -> Bool {
        let headingHeight = firstHeadingLine.averageFontHeight
        let verticalGap = line.minY - previousHeadingLine.maxY

        // まずは共通の折り返し（ソフトラップ）条件で判定する
        let isWrapped = isSoftWrappedContinuation(
            from: previousHeadingLine,
            to: line,
            anchorMinX: firstHeadingLine.minX,
            containerRightEdge: documentRightEdge
        )

        if isHeadingBySize {
            // 2 行目自体も見出しサイズを満たす場合、折り返し条件または密接な同サイズ見出し行なら結合する
            let heightRatio = min(line.averageFontHeight, headingHeight) / max(line.averageFontHeight, headingHeight, 0.001)
            let isAligned = isHorizontallyAligned(line: line, referenceLine: previousHeadingLine, anchorMinX: firstHeadingLine.minX)
            return isWrapped || (isAligned && heightRatio >= 0.72 && verticalGap <= headingHeight * 0.45)
        }

        // 2 行目の高さがディセンダの有無等で見出し閾値を下回った場合は、厳密な折り返し証拠が必要
        guard isWrapped else {
            return false
        }

        // 本文が多数存在するドキュメントで、見出し直下に明確な本文サイズの行が通常行間で続く場合は吸い込まない
        if totalNonTableBlockCount >= 4 {
            let isNearBodySize = abs(line.averageFontHeight - bodyFontHeight) <= max(bodyFontHeight * 0.08, 0.002)
            let hasDistinctHeadingGap = verticalGap > headingHeight * 0.25
            if isNearBodySize && hasDistinctHeadingGap {
                return false
            }
        }

        return true
    }

    /// 連続する 2 行が画面幅による自動折り返し（ソフトラップ）か、意図的な改行かを幾何学情報と文末記号から判定する
    /// - Parameter previousLine: 直前の行クラスタ
    /// - Parameter nextLine: 続く行クラスタ
    /// - Parameter anchorMinX: ブロック開始行の左端 X 座標
    /// - Parameter containerRightEdge: コンテナの推定右端 X 座標
    /// - Returns: 自動折り返しと判定された場合は true、意図的な改行と判定された場合は false
    private func isSoftWrappedContinuation(
        from previousLine: LineCluster,
        to nextLine: LineCluster,
        anchorMinX: CGFloat,
        containerRightEdge: CGFloat
    ) -> Bool {
        let prevHeight = max(previousLine.averageFontHeight, 0.001)
        let nextHeight = max(nextLine.averageFontHeight, 0.001)
        let referenceHeight = max(prevHeight, nextHeight)

        // 1. 行間が同一テキストブロックの折り返し範囲内であること
        let verticalGap = nextLine.minY - previousLine.maxY
        guard verticalGap <= referenceHeight * 0.60 else {
            return false
        }

        // 2. 水平位置が左揃えまたは中央揃えとして揃っていること
        guard isHorizontallyAligned(line: nextLine, referenceLine: previousLine, anchorMinX: anchorMinX) else {
            return false
        }

        // 3. フォント高さが同一文字サイズ帯であること（ディセンダの有無による 0.68 倍程度の差は許容）
        let heightRatio = min(prevHeight, nextHeight) / max(prevHeight, nextHeight)
        guard heightRatio >= 0.68 else {
            return false
        }

        // 4. 前の行が文末の終端記号で完結していれば意図的な改行とみなす
        let prevText = previousLine.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextText = nextLine.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prevText.isEmpty, !nextText.isEmpty else {
            return false
        }
        if endsWithSentenceTerminator(prevText) {
            return false
        }

        // 5. 前の行が右端付近（80% 以上）まで到達しており、右余白に次行の先頭単位が収まらないこと
        let rightEdge = max(containerRightEdge, previousLine.maxX)
        guard rightEdge > 0, previousLine.maxX >= rightEdge * 0.80 else {
            return false
        }

        let remainingRightSpace = max(0, rightEdge - previousLine.maxX)
        let leadingUnitWidth = estimateLeadingUnitWidth(of: nextLine, text: nextText)
        return remainingRightSpace < leadingUnitWidth * 1.35
    }

    /// 2 行の水平位置が左揃えまたは中央揃えとして揃っているかを判定する
    /// - Parameter line: 判定対象の行
    /// - Parameter referenceLine: 比較対象の直前行
    /// - Parameter anchorMinX: ブロック先頭行の左端 X 座標
    /// - Returns: 水平方向に整列していれば true
    private func isHorizontallyAligned(
        line: LineCluster,
        referenceLine: LineCluster,
        anchorMinX: CGFloat
    ) -> Bool {
        let referenceHeight = max(line.averageFontHeight, referenceLine.averageFontHeight)
        let isLeftAligned = abs(line.minX - anchorMinX) <= max(referenceHeight * 0.8, 0.035)
        let isCenterAligned = abs(line.centerX - referenceLine.centerX) <= max(referenceHeight * 0.8, 0.04)
        return isLeftAligned || isCenterAligned
    }

    /// 文字列が文の完結を示す終端記号で終わっているかを判定する
    /// - Parameter text: 判定対象の文字列
    /// - Returns: 句点・感嘆符・疑問符等で終わる場合は true
    private func endsWithSentenceTerminator(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        let terminators: Set<Character> = ["。", "！", "？", "!", "?", "．"]
        return terminators.contains(last)
    }

    /// 折り返し判定のため、次行の先頭文字（日本語）または先頭単語（英数）の推定表示幅を算出する
    /// - Parameter line: 次行の LineCluster
    /// - Parameter text: 次行のトリム済みテキスト
    /// - Returns: 正規化 X 座標系における先頭単位の推定幅
    private func estimateLeadingUnitWidth(of line: LineCluster, text: String) -> CGFloat {
        let charCount = max(text.count, 1)
        let avgCharWidth = max(line.width / CGFloat(charCount), 0.015)

        if let firstScalar = text.unicodeScalars.first, isCJKCharacter(firstScalar) {
            // 日本語は 1〜1.5 文字分を折り返し最小単位として見積もる
            return avgCharWidth * 1.5
        }

        // 英数字は空白区切りの先頭単語長を最小折り返し単位として見積もる
        let firstWordLength = text.prefix { !$0.isWhitespace }.count
        return avgCharWidth * CGFloat(max(firstWordLength, 1))
    }

    /// 行頭がリスト記号（•, -, ・, 1. 等）で始まる場合に記号を取り除いた本文テキストを返す
    /// - Parameter text: 判定対象の行テキスト
    /// - Returns: リスト記号除去後のテキスト（リスト行でなければ nil）
    private func stripListMarker(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // 箇条書き記号のパターン
        let bulletMarkers = ["•", "・", "-", "*", "◦", "▪", "‣", "●", "○", "■", "□"]
        for marker in bulletMarkers {
            if trimmed.hasPrefix(marker) {
                let remainder = trimmed.dropFirst(marker.count)
                // "-" や "*" は直後が空白であるか、または日本語箇条書き記号（•, ・等）の場合は空白なしでも許容する
                let requiresSpace = (marker == "-" || marker == "*")
                if !requiresSpace || remainder.first == " " || remainder.first == "\t" || remainder.first == "　" {
                    let cleaned = remainder.trimmingCharacters(in: .whitespaces)
                    if !cleaned.isEmpty {
                        return cleaned
                    }
                }
            }
        }

        // 番号付きリストのパターン（例: "1. 項目", "2) 項目", "(1) 項目"）
        let numberedPatterns = [
            #"^\d+[.)．]\s+(.+)$"#,
            #"^\(\d+\)\s*(.+)$"#
        ]
        for pattern in numberedPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               match.numberOfRanges >= 2,
               let textRange = Range(match.range(at: 1), in: trimmed) {
                let cleaned = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }

        return nil
    }

    // MARK: - 4. フォーマット出力生成

    /// 構造化セクション配列を Markdown 文字列へレンダリングする
    /// - Parameter sections: 構造化セクション配列
    /// - Returns: Markdown 形式の文字列
    private func renderMarkdown(_ sections: [StructuredSection]) -> String {
        sections.map { section -> String in
            switch section {
            case .table(let rows):
                guard let header = rows.first else { return "" }
                let headerLine = "| " + header.map(Self.escapeMarkdownTableCell).joined(separator: " | ") + " |"
                let separatorLine = "| " + Array(repeating: "---", count: header.count).joined(separator: " | ") + " |"
                let bodyLines = rows.dropFirst().map { row in
                    "| " + row.map(Self.escapeMarkdownTableCell).joined(separator: " | ") + " |"
                }
                return ([headerLine, separatorLine] + bodyLines).joined(separator: "\n")

            case .heading(let text):
                return "## \(text)"

            case .list(let items):
                return items.map { item in
                    let indent = String(repeating: "  ", count: item.indentLevel)
                    return "\(indent)- \(item.text)"
                }.joined(separator: "\n")

            case .paragraph(let lines):
                return lines.joined(separator: "\n")
            }
        }.joined(separator: "\n\n")
    }

    /// 構造化セクション配列を HTML 文字列へレンダリングする
    /// - Parameter sections: 構造化セクション配列
    /// - Returns: HTML 形式の文字列
    private func renderHTML(_ sections: [StructuredSection]) -> String {
        sections.map { section -> String in
            switch section {
            case .table(let rows):
                guard let header = rows.first else { return "" }
                var lines: [String] = ["<table>", "  <thead>", "    <tr>"]
                for cell in header {
                    lines.append("      <th>\(Self.escapeHTML(cell))</th>")
                }
                lines.append("    </tr>")
                lines.append("  </thead>")
                lines.append("  <tbody>")
                for row in rows.dropFirst() {
                    lines.append("    <tr>")
                    for cell in row {
                        lines.append("      <td>\(Self.escapeHTML(cell))</td>")
                    }
                    lines.append("    </tr>")
                }
                lines.append("  </tbody>")
                lines.append("</table>")
                return lines.joined(separator: "\n")

            case .heading(let text):
                return "<h2>\(Self.escapeHTML(text))</h2>"

            case .list(let items):
                var lines: [String] = ["<ul>"]
                for item in items {
                    let extraIndent = String(repeating: "  ", count: item.indentLevel)
                    lines.append("  \(extraIndent)<li>\(Self.escapeHTML(item.text))</li>")
                }
                lines.append("</ul>")
                return lines.joined(separator: "\n")

            case .paragraph(let lines):
                let body = lines.map(Self.escapeHTML).joined(separator: "<br>\n")
                return "<p>\(body)</p>"
            }
        }.joined(separator: "\n")
    }

    /// 構造化セクション配列をプレーンテキストへレンダリングする
    /// - Parameter sections: 構造化セクション配列
    /// - Returns: プレーンテキスト文字列
    private func renderPlainText(_ sections: [StructuredSection]) -> String {
        sections.map { section -> String in
            switch section {
            case .table(let rows):
                return rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")

            case .heading(let text):
                return text

            case .list(let items):
                return items.map { item in
                    let indent = String(repeating: "  ", count: item.indentLevel)
                    return "\(indent)- \(item.text)"
                }.joined(separator: "\n")

            case .paragraph(let lines):
                return lines.joined(separator: "\n")
            }
        }.joined(separator: "\n\n")
    }

    // MARK: - エスケープおよび文字列結合ユーティリティ

    /// HTML の特殊文字を実体参照へエスケープする
    /// - Parameter text: エスケープ対象の文字列
    /// - Returns: HTML エスケープ済みの文字列
    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Markdown テーブルセル内のパイプ文字および改行をエスケープする
    /// - Parameter text: セル文字列
    /// - Returns: Markdown テーブルセル用にエスケープされた文字列
    public static func escapeMarkdownTableCell(_ text: String) -> String {
        text
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    /// 隣接するテキスト断片を日本語・英語の境界に応じて自然に結合する
    /// - Parameter parts: 結合する文字列配列
    /// - Returns: 結合後の文字列
    private func joinAdjacentTexts(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        var result = first
        for next in parts.dropFirst() {
            guard !next.isEmpty else { continue }
            if result.isEmpty {
                result = next
                continue
            }
            if let lastScalar = result.unicodeScalars.last,
               let firstScalar = next.unicodeScalars.first,
               isCJKCharacter(lastScalar) && isCJKCharacter(firstScalar) {
                result += next
            } else {
                result += " " + next
            }
        }
        return result
    }

    /// Unicode スカラーが日本語・CJK 文字かどうかを判定する
    /// - Parameter scalar: 判定対象の UnicodeScalar
    /// - Returns: CJK / ひらがな / カタカナ / 全角記号に該当する場合は true
    private func isCJKCharacter(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x30FF, // 句読点・ひらがな・カタカナ
             0x4E00...0x9FFF, // CJK 統合漢字
             0xFF01...0xFF60: // 全角英数記号
            return true
        default:
            return false
        }
    }
}

// MARK: - 内部データ構造

/// 同一行内の水平セグメント（セル候補）を表す内部構造体
internal struct HorizontalSegment: Sendable, Equatable {
    /// セグメント内の結合済みテキスト
    let text: String
    /// セグメント左端 X 座標
    let minX: CGFloat
    /// セグメント右端 X 座標
    let maxX: CGFloat
    /// セグメント上端 Y 座標
    let minY: CGFloat
    /// セグメント下端 Y 座標
    let maxY: CGFloat
}

/// 行クラスタリング後の 1 行を表す内部構造体
internal struct LineCluster: Sendable, Equatable {
    /// 割り当てられた行番号（0 始まり）
    let lineIndex: Int
    /// 行に含まれる認識ブロック（X 座標昇順）
    let blocks: [RecognizedBlock]
    /// 水平ギャップで分割されたセル候補セグメント配列
    let segments: [HorizontalSegment]

    /// 行の上端 Y 座標
    /// - Returns: 行内ブロックの最小 minY
    var minY: CGFloat { blocks.map(\.minY).min() ?? 0 }

    /// 行の下端 Y 座標
    /// - Returns: 行内ブロックの最大 maxY
    var maxY: CGFloat { blocks.map(\.maxY).max() ?? 0 }

    /// 行の左端 X 座標
    /// - Returns: 行内ブロックの最小 minX
    var minX: CGFloat { blocks.map(\.minX).min() ?? 0 }

    /// 行の右端 X 座標
    /// - Returns: 行内ブロックの最大 maxX
    var maxX: CGFloat { blocks.map(\.maxX).max() ?? 0 }

    /// 行の水平幅
    /// - Returns: maxX - minX の幅
    var width: CGFloat { max(0, maxX - minX) }

    /// 行の中心 X 座標
    /// - Returns: (minX + maxX) / 2
    var centerX: CGFloat { (minX + maxX) / 2.0 }

    /// 行内ブロックの平均バウンディングボックス高さ
    /// - Returns: 平均高さ
    var averageHeight: CGFloat {
        guard !blocks.isEmpty else { return 0 }
        return blocks.map(\.boundingBox.height).reduce(0, +) / CGFloat(blocks.count)
    }

    /// 行内ブロックの平均推定フォント高さ
    /// - Returns: 平均推定フォント高さ
    var averageFontHeight: CGFloat {
        guard !blocks.isEmpty else { return 0 }
        return blocks.map(\.estimatedFontHeight).reduce(0, +) / CGFloat(blocks.count)
    }

    /// 行内セグメントをスペース結合した 1 行文字列
    /// - Returns: 行全体のテキスト
    var combinedText: String {
        segments.map(\.text).joined(separator: " ")
    }
}

/// 表領域と非テーブル領域を粗く分割した内部セクション表現
private enum RawSection {
    /// 検出された表（2 次元セル配列、先頭行がヘッダ）
    case table(rows: [[String]])
    /// 表以外の連続テキスト行群
    case textLines([LineCluster])
}

/// リスト項目とインデント階層を表す内部構造体
private struct ListItem {
    /// 記号除去済みの項目テキスト
    let text: String
    /// インデント階層（0 始まり）
    let indentLevel: Int
}

/// 出力フォーマット変換直前の構造化セクション表現
private enum StructuredSection {
    /// 表セクション
    case table(rows: [[String]])
    /// 見出しセクション
    case heading(text: String)
    /// リストセクション
    case list(items: [ListItem])
    /// 段落セクション
    case paragraph(lines: [String])
}
