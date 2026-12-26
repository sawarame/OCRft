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
        // 空白のみのブロックを除外し、同一行上で大きく重なり合う重複観測ブロックを抑止する
        let nonEmptyBlocks = blocks.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let validBlocks = deduplicateOverlappingBlocks(nonEmptyBlocks)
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

    /// 同一行帯で垂直・水平方向に大きく重複する認識ブロックを除外し、テキストの二重出力を防止する
    /// - Parameter blocks: 空白除外済みの認識ブロック配列
    /// - Returns: 重複ブロックを除外した認識ブロック配列
    private func deduplicateOverlappingBlocks(_ blocks: [RecognizedBlock]) -> [RecognizedBlock] {
        guard blocks.count >= 2 else {
            return blocks
        }

        var isDropped = Array(repeating: false, count: blocks.count)

        for i in 0..<blocks.count {
            if isDropped[i] { continue }
            for j in (i + 1)..<blocks.count {
                if isDropped[j] { continue }
                guard VisionOCRService.isSignificantlyOverlapping(blocks[i].boundingBox, blocks[j].boundingBox) else {
                    continue
                }

                if VisionOCRService.shouldPreferFirst(
                    boxA: blocks[i].boundingBox,
                    textCountA: blocks[i].text.count,
                    confidenceA: blocks[i].confidence,
                    boxB: blocks[j].boundingBox,
                    textCountB: blocks[j].text.count,
                    confidenceB: blocks[j].confidence
                ) {
                    isDropped[j] = true
                } else {
                    isDropped[i] = true
                    break
                }
            }
        }

        return blocks.enumerated().compactMap { index, block in
            isDropped[index] ? nil : block
        }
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
        // （横長表画像で列間パディングが過度に結合されないよう、高さ比 0.45 を基準とする）
        let mergeGapThreshold = max(averageHeight * 0.45, 0.015)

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
        let styledParts = blocks.map {
            StyledText(
                text: $0.text,
                boldRanges: $0.boldRanges,
                inlineCodeRanges: $0.inlineCodeRanges
            )
        }
        let combinedStyledText = joinAdjacentStyledTexts(styledParts)
        let minX = blocks.map(\.minX).min() ?? 0
        let maxX = blocks.map(\.maxX).max() ?? 0
        let minY = blocks.map(\.minY).min() ?? 0
        let maxY = blocks.map(\.maxY).max() ?? 0
        return HorizontalSegment(
            styledText: combinedStyledText,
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
            // 1 行で 2 セグメント以上、または垂直重なりで 2 列以上を形成する行群から表候補を開始する
            if let initialEndIndex = multiColumnClusterEndIndex(in: lines, startingAt: index) {
                var endIndex = initialEndIndex
                while endIndex + 1 < lines.count {
                    let currentLine = lines[endIndex]
                    let nextLine = lines[endIndex + 1]
                    let verticalGap = nextLine.minY - currentLine.maxY
                    let maxAllowedGap = max(currentLine.averageHeight, nextLine.averageHeight) * 3.5

                    // 垂直間隔が極端に離れている場合は別セクションとして区切る
                    if verticalGap > maxAllowedGap {
                        break
                    }

                    // 次行が単独で 2 セグメント以上、または Y 重なりで 2 列以上を形成する行群なら取り込む
                    if let nextClusterEnd = multiColumnClusterEndIndex(in: lines, startingAt: endIndex + 1) {
                        endIndex = nextClusterEnd
                        continue
                    }

                    // 1 セグメント行の場合は、複数行セルの途中行または表末尾セルの折り返し行か判定する
                    let currentTableLines = Array(lines[index...endIndex])
                    let currentTracks = buildColumnTracks(from: currentTableLines)
                    let tableAvgFontHeight = averageFontHeight(of: currentTableLines)

                    guard isPlausibleSingleSegmentTableLine(
                        nextLine,
                        tracks: currentTracks,
                        tableAvgFontHeight: tableAvgFontHeight
                    ) else {
                        break
                    }

                    // パターン A: 後続に複数列行ユニットが存在する連続 1 セグメント行群（最大 8 行先まで先読み）
                    if hasUpcomingMultiColumnTableUnit(
                        in: lines,
                        from: endIndex + 1,
                        tracks: currentTracks,
                        tableAvgFontHeight: tableAvgFontHeight
                    ) {
                        endIndex += 1
                        continue
                    }

                    // パターン B: 表末尾の複数行セルに属する折り返し・続き行
                    if isTrailingTableCellContinuation(
                        nextLine,
                        after: currentTableLines,
                        tracks: currentTracks
                    ) {
                        endIndex += 1
                        continue
                    }

                    break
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

    /// 指定インデックスから始まる行（または Y 重なりで連鎖する連続行群）が 2 列以上を形成する場合、その終了インデックスを返す
    /// - Parameter lines: 全体の行クラスタ配列
    /// - Parameter startIndex: 判定を開始する行インデックス
    /// - Returns: 2 列以上を形成する場合はその終了行インデックス、形成しない場合は nil
    private func multiColumnClusterEndIndex(in lines: [LineCluster], startingAt startIndex: Int) -> Int? {
        guard startIndex < lines.count else { return nil }
        if lines[startIndex].segments.count >= 2 {
            return startIndex
        }

        // 縦中央揃え + 偶数行セル（2 行 / 4 行）では 1 セグメント行同士が Y 重なりして複数列を構成するため、
        // 垂直方向に重なり合う連続行群をまとめて列トラック数を検証する
        let overlapEpsilon: CGFloat = 0.001
        var clusterEnd = startIndex
        var clusterMaxY = lines[startIndex].maxY

        while clusterEnd + 1 < lines.count {
            let nextLine = lines[clusterEnd + 1]
            if nextLine.minY < clusterMaxY - overlapEpsilon {
                clusterEnd += 1
                clusterMaxY = max(clusterMaxY, nextLine.maxY)
            } else {
                break
            }
        }

        guard clusterEnd > startIndex else {
            return nil
        }

        let clusterLines = Array(lines[startIndex...clusterEnd])
        let tracks = buildColumnTracks(from: clusterLines)
        return tracks.count >= 2 ? clusterEnd : nil
    }

    /// 行群の平均推定フォント高さを算出する
    /// - Parameter lines: 対象の行クラスタ配列
    /// - Returns: 平均推定フォント高さ
    private func averageFontHeight(of lines: [LineCluster]) -> CGFloat {
        let blocks = lines.flatMap(\.blocks)
        guard !blocks.isEmpty else { return 0.02 }
        return blocks.map(\.estimatedFontHeight).reduce(0, +) / CGFloat(blocks.count)
    }

    /// 1 セグメントのみの行が表内の単一列セル行候補として妥当かどうかを列トラック基準で判定する
    /// - Parameter line: 判定対象の 1 セグメント行
    /// - Parameter tracks: これまでに推定された左から右の列トラック配列
    /// - Parameter tableAvgFontHeight: 現在の表候補の平均フォント高さ
    /// - Returns: 表内の単一列セル行候補として妥当な場合は true
    private func isPlausibleSingleSegmentTableLine(
        _ line: LineCluster,
        tracks: [ColumnTrack],
        tableAvgFontHeight: CGFloat
    ) -> Bool {
        guard let segment = line.segments.first,
              line.segments.count == 1,
              tracks.count >= 2 else {
            return false
        }
        // 見出しサイズの行は表内セル行とみなさない
        if line.averageFontHeight >= tableAvgFontHeight * headingScaleThreshold {
            return false
        }

        return matchingSingleColumnIndex(for: segment, in: tracks) != nil
    }

    /// 1 セグメントが既存列トラックの単一列に矛盾なく収まる場合、その列インデックスを返す
    /// - Parameter segment: 判定対象の水平セグメント
    /// - Parameter tracks: 左から右へ整列された列トラック配列
    /// - Returns: 他列と衝突せず単一列に収まる場合はその列インデックス、複数列を跨ぐ等で不適合な場合は nil
    private func matchingSingleColumnIndex(
        for segment: HorizontalSegment,
        in tracks: [ColumnTrack]
    ) -> Int? {
        guard tracks.count >= 2 else { return nil }
        let trackRanges = tracks.map { ($0.minX, $0.maxX) }
        let targetColumn = bestColumnIndex(for: segment, in: trackRanges)
        let targetTrack = tracks[targetColumn]
        let leftEdgeTolerance: CGFloat = 0.03
        let neighborCollisionTolerance: CGFloat = 0.015

        // 左端が対象列の開始位置より大きく左へはみ出していないこと
        guard segment.minX >= targetTrack.minX - leftEdgeTolerance else {
            return nil
        }

        // 左隣の列領域へ侵入していないこと
        if targetColumn > 0 {
            let leftNeighborMaxX = tracks[targetColumn - 1].maxX
            guard segment.minX >= leftNeighborMaxX - neighborCollisionTolerance else {
                return nil
            }
        }

        // 右隣の列領域へ侵入していないこと（最終列はヘッダが短くデータ行が右へ伸びるため右端上限を設けない）
        if targetColumn + 1 < tracks.count {
            let rightNeighborMinX = tracks[targetColumn + 1].minX
            guard segment.maxX <= rightNeighborMinX + neighborCollisionTolerance else {
                return nil
            }
        }

        return targetColumn
    }

    /// 連続する 1 セグメント行群の先に、表の続きとなる複数列行ユニットが存在するか先読み確認する
    /// - Parameter lines: 全体の行クラスタ配列
    /// - Parameter startIndex: 先読みを開始する 1 セグメント行のインデックス
    /// - Parameter tracks: これまでに推定された列トラック配列
    /// - Parameter tableAvgFontHeight: 現在の表候補の平均フォント高さ
    /// - Returns: 許容範囲内で複数列行ユニットへ到達できる場合は true
    private func hasUpcomingMultiColumnTableUnit(
        in lines: [LineCluster],
        from startIndex: Int,
        tracks: [ColumnTrack],
        tableAvgFontHeight: CGFloat
    ) -> Bool {
        // 1 セルの折り返し行数として現実的な上限まで先読みする
        let maxSingleSegmentRun = 8
        let tableMinX = tracks.map(\.minX).min() ?? 0
        let tableMaxX = tracks.map(\.maxX).max() ?? 1
        var cursor = startIndex
        var singleSegmentCount = 0

        while cursor < lines.count && singleSegmentCount <= maxSingleSegmentRun {
            let previousLine = lines[cursor - 1]
            let candidate = lines[cursor]
            let gap = candidate.minY - previousLine.maxY
            let maxAllowedGap = max(previousLine.averageHeight, candidate.averageHeight) * 3.5

            if gap > maxAllowedGap {
                return false
            }

            if let clusterEnd = multiColumnClusterEndIndex(in: lines, startingAt: cursor) {
                let clusterLines = Array(lines[cursor...clusterEnd])
                let clusterMinX = clusterLines.map(\.minX).min() ?? 0
                let clusterMaxX = clusterLines.map(\.maxX).max() ?? 0
                // 後続の複数列行ユニットも表の水平領域と重なっていることを確認する
                let horizontalOverlap = min(clusterMaxX, max(tableMaxX, clusterMaxX)) - max(clusterMinX, tableMinX)
                return horizontalOverlap > 0
            }

            guard isPlausibleSingleSegmentTableLine(
                candidate,
                tracks: tracks,
                tableAvgFontHeight: tableAvgFontHeight
            ) else {
                return false
            }

            singleSegmentCount += 1
            cursor += 1
        }

        return false
    }

    /// 後ろに複数列行ユニットが続かない 1 セグメント行が、表末尾セルの折り返し・続き行であるか判定する
    /// - Parameter nextLine: 判定対象の 1 セグメント行
    /// - Parameter currentTableLines: これまでに取り込んだ表候補行配列
    /// - Parameter tracks: これまでに推定された列トラック配列
    /// - Returns: 表末尾セルの続き行として取り込むべき場合は true
    private func isTrailingTableCellContinuation(
        _ nextLine: LineCluster,
        after currentTableLines: [LineCluster],
        tracks: [ColumnTrack]
    ) -> Bool {
        guard let segment = nextLine.segments.first,
              let lastLine = currentTableLines.last,
              tracks.count >= 2 else {
            return false
        }
        // 箇条書きリスト行は表末尾の続きセルとして誤吸収しない
        let trimmedText = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripListMarker(from: trimmedText) != nil {
            return false
        }

        guard let targetColumn = matchingSingleColumnIndex(for: segment, in: tracks) else {
            return false
        }

        // 直前行と垂直方向に重なっている（縦中央揃えの複数行セル末尾等）場合は確実に表内
        if nextLine.minY < lastLine.maxY - 0.001 {
            return true
        }

        let trackRanges = tracks.map { ($0.minX, $0.maxX) }

        // 同一列の直近セグメントとの垂直間隔がセル内行間レベルに密接しているか確認する
        let sameColumnSegments = currentTableLines.flatMap { line in
            line.segments.filter { bestColumnIndex(for: $0, in: trackRanges) == targetColumn }
        }
        guard let lastSameColumnSegment = sameColumnSegments.max(by: { $0.maxY < $1.maxY }) else {
            return false
        }

        let sameColumnGap = nextLine.minY - lastSameColumnSegment.maxY
        let refHeight = max(nextLine.averageHeight, lastSameColumnSegment.height, 0.001)
        var maxIntraCellGap = max(refHeight * 0.85, 0.015)

        // 表内の既存行間ギャップが判明している場合は、それより明確に狭い間隔に限定する
        let entries = makeTableLineEntries(from: currentTableLines, trackRanges: trackRanges)
        let initialBands = mergeVerticallyOverlappingEntries(entries)
        if let interRowGap = estimateTypicalInterRowGap(from: initialBands) {
            maxIntraCellGap = min(maxIntraCellGap, max(interRowGap * 0.65, refHeight * 0.45))
        }

        return sameColumnGap <= maxIntraCellGap
    }

    /// 連続する複数列候補行から列トラックと論理行を推定し、2 列以上 × 2 行以上の表グリッドを構築する
    /// - Parameter candidateLines: 表候補の連続行配列
    /// - Returns: 表条件を満たす場合は 2 次元 StyledText 配列（先頭行がヘッダ）、満たさない場合は nil
    private func extractTableGrid(from candidateLines: [LineCluster]) -> [[StyledText]]? {
        guard candidateLines.count >= 2 else { return nil }

        // 1. 全セグメントの X 座標区間から水平重なりベースの列トラックを構築する
        let sortedTracks = buildColumnTracks(from: candidateLines)
        guard sortedTracks.count >= 2 else { return nil }

        let trackRanges = sortedTracks.map { ($0.minX, $0.maxX) }
        let entries = makeTableLineEntries(from: candidateLines, trackRanges: trackRanges)

        // 2. 複数行セル（縦中央揃え・上揃え・下揃え）を考慮し、論理行（テーブルの 1 行）へ統合する
        let logicalRows = groupIntoLogicalRows(entries: entries, columnCount: sortedTracks.count)
        guard logicalRows.count >= 2 else { return nil }

        // 3. 各論理行・各列に属するセグメント群を折り返し判定付きでセル文字列へ変換する
        let grid: [[StyledText]] = logicalRows.map { row in
            (0..<sortedTracks.count).map { columnIndex in
                guard let cellSegments = row.segmentsByColumn[columnIndex], !cellSegments.isEmpty else {
                    return .empty
                }
                return combineCellSegments(cellSegments, columnRange: trackRanges[columnIndex])
            }
        }

        // 4. 完全に空の列があれば除去し、2 列以上 × 2 行以上であることを最終検証する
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

    /// 行クラスタ配列内の全セグメントから水平重なりベースの列トラック配列を構築する
    /// - Parameter lines: 表候補の行クラスタ配列
    /// - Returns: 左から右へ整列された ColumnTrack 配列
    private func buildColumnTracks(from lines: [LineCluster]) -> [ColumnTrack] {
        struct IndexedSegment {
            let rowIndex: Int
            let segment: HorizontalSegment
        }

        let allSegments: [IndexedSegment] = lines.enumerated().flatMap { rowIndex, line in
            line.segments.map { IndexedSegment(rowIndex: rowIndex, segment: $0) }
        }.sorted { lhs, rhs in
            if abs(lhs.segment.minX - rhs.segment.minX) > 0.0001 {
                return lhs.segment.minX < rhs.segment.minX
            }
            return lhs.segment.maxX < rhs.segment.maxX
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

        return tracks.sorted { $0.minX < $1.minX }
    }

    /// 各行クラスタ内のセグメントへ列インデックスを割り当てた TableLineEntry 配列を生成する
    /// - Parameter lines: 表候補の行クラスタ配列
    /// - Parameter trackRanges: 左から右へ整列された列トラック範囲配列
    /// - Returns: 列割り当て済みの TableLineEntry 配列
    private func makeTableLineEntries(
        from lines: [LineCluster],
        trackRanges: [(minX: CGFloat, maxX: CGFloat)]
    ) -> [TableLineEntry] {
        lines.map { line in
            let cells = line.segments.map { segment in
                TableCellSegment(
                    column: bestColumnIndex(for: segment, in: trackRanges),
                    segment: segment
                )
            }
            return TableLineEntry(
                minY: line.minY,
                maxY: line.maxY,
                averageFontHeight: line.averageFontHeight,
                cells: cells
            )
        }
    }

    /// 表候補行エントリ群を 2 段階（垂直重なり統合 + 部分行バンドの近接吸収）で論理行配列へグルーピングする
    /// - Parameter entries: 列割り当て済みの行エントリ配列
    /// - Parameter columnCount: 推定された総列数
    /// - Returns: Y 座標昇順に整列された論理行（LogicalTableRow）配列
    private func groupIntoLogicalRows(
        entries: [TableLineEntry],
        columnCount: Int
    ) -> [LogicalTableRow] {
        guard !entries.isEmpty else { return [] }

        // フェーズ 1: 垂直方向（Y 座標）に重なりを持つ行同士を行バンドへ統合する（縦中央揃え対応）
        var bands = mergeVerticallyOverlappingEntries(entries)
        guard bands.count >= 2 else { return bands }

        // フェーズ 2: アンカー行より占有列が少ない部分行バンドを、セル内行間レベルで密接な隣接行へ吸収する
        let maxOccupiedColumns = bands.map { $0.occupiedColumns.count }.max() ?? columnCount
        let typicalInterRowGap = estimateTypicalInterRowGap(from: bands)

        var didMerge = true
        while didMerge && bands.count >= 2 {
            didMerge = false

            var bestMerge: (sourceIndex: Int, targetIndex: Int, gap: CGFloat)?

            for index in bands.indices {
                let candidate = bands[index]
                // 全列（最大占有列数）が揃っている完全行は部分行として吸収しない
                guard candidate.occupiedColumns.count < maxOccupiedColumns else {
                    continue
                }

                // 直前行への吸収候補を評価する
                if index > 0 {
                    let prevBand = bands[index - 1]
                    if let gap = partialBandMergeGap(
                        source: candidate,
                        target: prevBand,
                        sourceIsBelow: true,
                        typicalInterRowGap: typicalInterRowGap
                    ) {
                        if bestMerge == nil || gap < bestMerge!.gap {
                            bestMerge = (sourceIndex: index, targetIndex: index - 1, gap: gap)
                        }
                    }
                }

                // 直後行への吸収候補を評価する
                if index + 1 < bands.count {
                    let nextBand = bands[index + 1]
                    if let gap = partialBandMergeGap(
                        source: candidate,
                        target: nextBand,
                        sourceIsBelow: false,
                        typicalInterRowGap: typicalInterRowGap
                    ) {
                        if bestMerge == nil || gap < bestMerge!.gap {
                            bestMerge = (sourceIndex: index, targetIndex: index + 1, gap: gap)
                        }
                    }
                }
            }

            if let merge = bestMerge {
                let sourceBand = bands[merge.sourceIndex]
                bands[merge.targetIndex].merge(with: sourceBand)
                bands.remove(at: merge.sourceIndex)
                didMerge = true
            }
        }

        return bands
    }

    /// 垂直方向に重なりを持つ行エントリ同士を同一の行バンド（LogicalTableRow）へ統合する
    /// - Parameter entries: Y 座標昇順の行エントリ配列
    /// - Returns: 垂直重なり統合済みの LogicalTableRow 配列
    private func mergeVerticallyOverlappingEntries(_ entries: [TableLineEntry]) -> [LogicalTableRow] {
        let sortedEntries = entries.sorted { $0.minY < $1.minY }
        var bands: [LogicalTableRow] = []
        let overlapEpsilon: CGFloat = 0.001

        for entry in sortedEntries {
            let entryRow = LogicalTableRow(entry: entry)
            guard var lastBand = bands.last else {
                bands.append(entryRow)
                continue
            }

            let hasVerticalOverlap = entry.minY < lastBand.maxY - overlapEpsilon
            if hasVerticalOverlap {
                // 2 列以上で同列衝突かつ同列セグメント間に隙間がある場合は、別行同士のかすれとみなして分離する
                let conflictingColumns = lastBand.occupiedColumns.intersection(entryRow.occupiedColumns)
                let separatedConflicts = conflictingColumns.filter { col in
                    guard let prevMaxY = lastBand.segmentsByColumn[col]?.map(\.maxY).max(),
                          let nextMinY = entryRow.segmentsByColumn[col]?.map(\.minY).min() else {
                        return false
                    }
                    return nextMinY >= prevMaxY - overlapEpsilon
                }
                if separatedConflicts.count < 2 {
                    lastBand.merge(with: entryRow)
                    bands[bands.count - 1] = lastBand
                    continue
                }
            }

            bands.append(entryRow)
        }

        return bands
    }

    /// 複数列が揃った隣接アンカー行バンド間の垂直ギャップから、表の典型的な行間パディングを推定する
    /// - Parameter bands: 行バンド配列
    /// - Returns: 推定された論理行間ギャップ（推定不能な場合は nil）
    private func estimateTypicalInterRowGap(from bands: [LogicalTableRow]) -> CGFloat? {
        guard bands.count >= 2 else { return nil }
        let maxColumns = bands.map { $0.occupiedColumns.count }.max() ?? 0
        let anchorThreshold = max(2, maxColumns)

        var gaps: [CGFloat] = []
        for idx in 0..<(bands.count - 1) {
            let current = bands[idx]
            let next = bands[idx + 1]
            if current.occupiedColumns.count >= anchorThreshold && next.occupiedColumns.count >= anchorThreshold {
                let gap = next.minY - current.maxY
                if gap > 0 {
                    gaps.append(gap)
                }
            }
        }

        guard !gaps.isEmpty else { return nil }
        let sortedGaps = gaps.sorted()
        return sortedGaps[sortedGaps.count / 2]
    }

    /// 部分行バンドを隣接する対象バンドへ吸収可能かを判定し、可能な場合は評価用ギャップを返す
    /// - Parameter source: 吸収候補の部分行バンド
    /// - Parameter target: 吸収先の隣接バンド
    /// - Parameter sourceIsBelow: source が target の下側にある場合は true、上側にある場合は false
    /// - Parameter typicalInterRowGap: 表内の推定論理行間ギャップ（存在しない場合は nil）
    /// - Returns: 吸収可能な場合は正のギャップ値（0 以上）、不可能な場合は nil
    private func partialBandMergeGap(
        source: LogicalTableRow,
        target: LogicalTableRow,
        sourceIsBelow: Bool,
        typicalInterRowGap: CGFloat?
    ) -> CGFloat? {
        let isStrictSubset = source.occupiedColumns.isSubset(of: target.occupiedColumns)
            && source.occupiedColumns.count < target.occupiedColumns.count
        let isDisjoint = source.occupiedColumns.isDisjoint(with: target.occupiedColumns)
            && source.occupiedColumns.count <= target.occupiedColumns.count

        guard isStrictSubset || isDisjoint else {
            return nil
        }

        // 共通列がある場合は共通列の最も近いセグメント間ギャップで距離を測る
        let sharedColumns = source.occupiedColumns.intersection(target.occupiedColumns)
        let measuredGap: CGFloat
        if !sharedColumns.isEmpty {
            var minSharedGap = CGFloat.greatestFiniteMagnitude
            for col in sharedColumns {
                guard let sourceSegs = source.segmentsByColumn[col],
                      let targetSegs = target.segmentsByColumn[col] else {
                    continue
                }
                let gap: CGFloat
                if sourceIsBelow {
                    let sourceTop = sourceSegs.map(\.minY).min() ?? source.minY
                    let targetBottom = targetSegs.map(\.maxY).max() ?? target.maxY
                    gap = sourceTop - targetBottom
                } else {
                    let targetTop = targetSegs.map(\.minY).min() ?? target.minY
                    let sourceBottom = sourceSegs.map(\.maxY).max() ?? source.maxY
                    gap = targetTop - sourceBottom
                }
                minSharedGap = min(minSharedGap, gap)
            }
            measuredGap = minSharedGap
        } else {
            measuredGap = sourceIsBelow ? (source.minY - target.maxY) : (target.minY - source.maxY)
        }

        let refHeight = max(source.averageFontHeight, target.averageFontHeight, 0.001)
        var maxAllowedGap: CGFloat
        if isDisjoint {
            // 別列同士の非重なり結合は縦中央揃えの微細ズレ救済に限定する
            maxAllowedGap = max(refHeight * 0.35, 0.01)
        } else {
            maxAllowedGap = max(refHeight * 0.70, 0.015)
        }

        if let interRowGap = typicalInterRowGap {
            maxAllowedGap = min(maxAllowedGap, max(interRowGap * 0.65, refHeight * 0.45))
        }

        guard measuredGap <= maxAllowedGap else {
            return nil
        }

        return max(measuredGap, 0)
    }

    /// 同一セル（同一論理行・同一列）に属する複数セグメントを、折り返し判定付きで 1 つの StyledText へ結合する
    /// - Parameter segments: 対象セル内のセグメント配列
    /// - Parameter columnRange: 対象列トラックの (minX, maxX) 範囲
    /// - Returns: 自動折り返しを結合し、意図的改行を `\n` で保持した StyledText
    private func combineCellSegments(
        _ segments: [HorizontalSegment],
        columnRange: (minX: CGFloat, maxX: CGFloat)
    ) -> StyledText {
        guard !segments.isEmpty else { return .empty }
        let sorted = segments.sorted { lhs, rhs in
            if abs(lhs.minY - rhs.minY) > 0.0001 {
                return lhs.minY < rhs.minY
            }
            return lhs.minX < rhs.minX
        }

        // 同一セル内で同じ高さ帯に横並びとなった断片があれば 1 行セグメントへ統合する
        var cellLines: [HorizontalSegment] = []
        for seg in sorted {
            if let last = cellLines.last {
                let refHeight = max(last.height, seg.height, 0.001)
                let centerYDiff = abs(last.centerY - seg.centerY)
                if centerYDiff <= refHeight * rowClusteringThresholdRatio {
                    let ordered = [last, seg].sorted { $0.minX < $1.minX }
                    let merged = HorizontalSegment(
                        styledText: joinAdjacentStyledTexts(ordered.map(\.styledText)),
                        minX: min(last.minX, seg.minX),
                        maxX: max(last.maxX, seg.maxX),
                        minY: min(last.minY, seg.minY),
                        maxY: max(last.maxY, seg.maxY)
                    )
                    cellLines[cellLines.count - 1] = merged
                    continue
                }
            }
            cellLines.append(seg)
        }

        guard let first = cellLines.first else { return .empty }
        var logicalLines: [StyledText] = [first.styledText.trimmingWhitespaceAndNewlines()]
        var previousSegment = first

        for nextSegment in cellLines.dropFirst() {
            let nextStyled = nextSegment.styledText.trimmingWhitespaceAndNewlines()
            guard !nextStyled.isEmpty else { continue }

            if isSoftWrappedCellContinuation(
                from: previousSegment,
                to: nextSegment,
                columnRange: columnRange
            ), let lastStyled = logicalLines.popLast() {
                logicalLines.append(joinAdjacentStyledTexts([lastStyled, nextStyled]))
            } else {
                logicalLines.append(nextStyled)
            }
            previousSegment = nextSegment
        }

        return StyledText.joined(logicalLines, separator: "\n", bridgeBoldAcrossSeparator: false)
    }

    /// セル内の連続する 2 行が列幅による自動折り返し（ソフトラップ）か意図的な改行かを判定する
    /// - Parameter previousSegment: セル内の直前行セグメント
    /// - Parameter nextSegment: セル内の次行セグメント
    /// - Parameter columnRange: 対象列トラックの (minX, maxX) 範囲
    /// - Returns: 自動折り返しと判定された場合は true、意図的な改行の場合は false
    private func isSoftWrappedCellContinuation(
        from previousSegment: HorizontalSegment,
        to nextSegment: HorizontalSegment,
        columnRange: (minX: CGFloat, maxX: CGFloat)
    ) -> Bool {
        let prevText = previousSegment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextText = nextSegment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prevText.isEmpty, !nextText.isEmpty else {
            return false
        }

        // 1. 前の行が文末終端記号で完結していれば意図的な改行とみなす
        if endsWithSentenceTerminator(prevText) {
            return false
        }

        let prevHeight = max(previousSegment.height, 0.001)
        let nextHeight = max(nextSegment.height, 0.001)
        let referenceHeight = max(prevHeight, nextHeight)

        // 2. セル内の連続行間が許容範囲内であること
        let verticalGap = nextSegment.minY - previousSegment.maxY
        guard verticalGap <= referenceHeight * 0.75 else {
            return false
        }

        // 3. 文字サイズが大きく異ならないこと（小文字のみ・1 文字折り返しや片方のみ背景チップ付き行の差は許容）
        let heightRatio = min(prevHeight, nextHeight) / referenceHeight
        let hasInlineCodeAsymmetry = previousSegment.styledText.inlineCodeRanges.isEmpty
            != nextSegment.styledText.inlineCodeRanges.isEmpty
        let minHeightRatio: CGFloat = hasInlineCodeAsymmetry ? 0.55 : 0.60
        guard heightRatio >= minHeightRatio else {
            return false
        }

        // 4. 列コンテナ幅に対する到達率と右余白から、次行の先頭単位が収まらなかったか判定する
        let columnMinX = min(columnRange.minX, previousSegment.minX)
        let columnMaxX = max(columnRange.maxX, previousSegment.maxX)
        let columnWidth = max(columnMaxX - columnMinX, previousSegment.width, 0.001)
        let fillRatio = (previousSegment.maxX - columnMinX) / columnWidth
        guard fillRatio >= 0.60 else {
            return false
        }

        let remainingRightSpace = max(0, columnMaxX - previousSegment.maxX)
        let leadingUnitWidth = estimateLeadingUnitWidth(width: nextSegment.width, text: nextText)
        return remainingRightSpace < leadingUnitWidth * 1.35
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
        var previousListItemLine: LineCluster?
        var currentListItemAnchorMinX: CGFloat?
        var currentListItemContinuationMinX: CGFloat?
        var pendingParagraphLines: [StyledText] = []
        var previousParagraphLine: LineCluster?

        let indentUnit = max(bodyFontHeight * 1.2, 0.025)
        let paragraphBreakGap = max(bodyFontHeight * 1.1, 0.02)

        func flushHeading() {
            if !pendingHeadingLines.isEmpty {
                let parts = pendingHeadingLines.map {
                    $0.combinedStyledText.trimmingWhitespaceAndNewlines()
                }
                result.append(.heading(styledText: joinAdjacentStyledTexts(parts)))
                pendingHeadingLines.removeAll()
            }
        }

        func flushList() {
            if !pendingListItems.isEmpty {
                result.append(.list(items: pendingListItems))
                pendingListItems.removeAll()
            }
            previousListItemLine = nil
            currentListItemAnchorMinX = nil
            currentListItemContinuationMinX = nil
        }

        func flushParagraph() {
            if !pendingParagraphLines.isEmpty {
                result.append(.paragraph(lines: pendingParagraphLines))
                pendingParagraphLines.removeAll()
                previousParagraphLine = nil
            }
        }

        for line in lines {
            let lineStyledText = line.combinedStyledText.trimmingWhitespaceAndNewlines()
            guard !lineStyledText.isEmpty else { continue }

            // 行頭記号・インデントによるリスト判定（太字範囲もオフセット追従する）
            if let strippedListStyledText = stripListMarker(from: lineStyledText) {
                flushHeading()
                flushParagraph()
                let rawIndent = max(0, line.minX - baseMinX)
                let indentLevel = min(Int((rawIndent / indentUnit).rounded(.down)), 4)
                pendingListItems.append(ListItem(styledText: strippedListStyledText, indentLevel: indentLevel))
                previousListItemLine = line
                currentListItemAnchorMinX = line.minX
                currentListItemContinuationMinX = nil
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

            // 直前にリスト項目があり、右端で自動折り返しされた継続行と判定できる場合は同一リスト項目へ結合する
            if !isHeadingBySize,
               let previousListLine = previousListItemLine,
               let itemAnchorMinX = currentListItemAnchorMinX,
               shouldContinueListItem(
                   line: line,
                   previousLine: previousListLine,
                   itemAnchorMinX: itemAnchorMinX,
                   continuationMinX: currentListItemContinuationMinX,
                   documentRightEdge: documentRightEdge
               ),
               let lastItem = pendingListItems.popLast() {
                let mergedStyled = joinAdjacentStyledTexts([lastItem.styledText, lineStyledText])
                pendingListItems.append(ListItem(styledText: mergedStyled, indentLevel: lastItem.indentLevel))
                previousListItemLine = line
                if currentListItemContinuationMinX == nil {
                    currentListItemContinuationMinX = line.minX
                }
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
                    pendingParagraphLines.append(lineStyledText)
                } else if isSoftWrappedContinuation(
                    from: prev,
                    to: line,
                    anchorMinX: prev.minX,
                    containerRightEdge: documentRightEdge
                ), let lastLineStyled = pendingParagraphLines.popLast() {
                    pendingParagraphLines.append(joinAdjacentStyledTexts([lastLineStyled, lineStyledText]))
                } else {
                    pendingParagraphLines.append(lineStyledText)
                }
            } else {
                pendingParagraphLines.append(lineStyledText)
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

    /// 対象の行が直前のリスト項目から右端で自動折り返しされた継続行かどうかを判定する
    /// - Parameter line: 判定対象の現在行
    /// - Parameter previousLine: 現在のリスト項目に属する直前の行
    /// - Parameter itemAnchorMinX: 現在のリスト項目先頭行（マーカー左端）の X 座標
    /// - Parameter continuationMinX: 2 行目以降で確定した折り返し基準左端の X 座標（2 行目判定時は nil）
    /// - Parameter documentRightEdge: ドキュメント全体の最大右端 X 座標
    /// - Returns: 直前のリスト項目へ結合すべき折り返し継続行であれば true
    private func shouldContinueListItem(
        line: LineCluster,
        previousLine: LineCluster,
        itemAnchorMinX: CGFloat,
        continuationMinX: CGFloat?,
        documentRightEdge: CGFloat
    ) -> Bool {
        guard isListContinuationHorizontallyAligned(
            line: line,
            previousLine: previousLine,
            itemAnchorMinX: itemAnchorMinX,
            continuationMinX: continuationMinX
        ) else {
            return false
        }

        // リスト項目内の折り返し行間は Web/ドキュメント標準の行送り（line-height 1.5〜1.6 相当）を許容しつつ段落区切りと区別する
        return satisfiesSoftWrapMetrics(
            from: previousLine,
            to: line,
            containerRightEdge: documentRightEdge,
            maxVerticalGapRatio: 0.75
        )
    }

    /// リスト項目の折り返し継続行として水平位置が妥当（左端揃えまたはぶら下げインデント）かを判定する
    /// - Parameter line: 判定対象の現在行
    /// - Parameter previousLine: 現在のリスト項目に属する直前の行
    /// - Parameter itemAnchorMinX: 現在のリスト項目先頭行（マーカー左端）の X 座標
    /// - Parameter continuationMinX: 2 行目以降で確定した折り返し基準左端の X 座標（2 行目判定時は nil）
    /// - Returns: リスト継続行として許容される水平位置であれば true
    private func isListContinuationHorizontallyAligned(
        line: LineCluster,
        previousLine: LineCluster,
        itemAnchorMinX: CGFloat,
        continuationMinX: CGFloat?
    ) -> Bool {
        let referenceHeight = max(line.averageFontHeight, previousLine.averageFontHeight, 0.001)
        // リスト先頭行より大きく左へ戻る行は別セクション（親レベルの段落等）とみなして除外する
        let leftTolerance = max(referenceHeight * 0.45, 0.015)
        guard line.minX >= itemAnchorMinX - leftTolerance else {
            return false
        }

        // 3 行目以降は 2 行目で確定した折り返し左端（本文開始位置またはマーカー左端）に揃っていること
        if let continuationMinX {
            let alignTolerance = max(referenceHeight * 0.8, 0.035)
            return abs(line.minX - continuationMinX) <= alignTolerance
        }

        // 2 行目はマーカー左端揃え、またはマーカー幅相当分だけ右へずれたぶら下げインデント範囲内であること
        let prevTextCount = max(previousLine.combinedText.trimmingCharacters(in: .whitespacesAndNewlines).count, 1)
        let avgCharWidth = max(previousLine.width / CGFloat(prevTextCount), 0.01)
        let maxHangingIndent = min(max(avgCharWidth * 5.0, referenceHeight * 1.5, 0.05), 0.25)
        return line.minX <= itemAnchorMinX + maxHangingIndent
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
        // 水平位置が左揃えまたは中央揃えとして揃っていること
        guard isHorizontallyAligned(line: nextLine, referenceLine: previousLine, anchorMinX: anchorMinX) else {
            return false
        }

        return satisfiesSoftWrapMetrics(
            from: previousLine,
            to: nextLine,
            containerRightEdge: containerRightEdge
        )
    }

    /// 連続する 2 行について、水平位置以外の自動折り返し条件（行間・フォント高さ・文末終端記号・右端到達と余白不足）を満たすか判定する
    /// - Parameter previousLine: 直前の行クラスタ
    /// - Parameter nextLine: 続く行クラスタ
    /// - Parameter containerRightEdge: コンテナの推定右端 X 座標
    /// - Parameter maxVerticalGapRatio: 行間ギャップの許容倍率（既定値 0.60）
    /// - Returns: 水平整列以外の自動折り返し条件をすべて満たす場合は true
    private func satisfiesSoftWrapMetrics(
        from previousLine: LineCluster,
        to nextLine: LineCluster,
        containerRightEdge: CGFloat,
        maxVerticalGapRatio: CGFloat = 0.60
    ) -> Bool {
        let prevHeight = max(previousLine.averageFontHeight, 0.001)
        let nextHeight = max(nextLine.averageFontHeight, 0.001)
        let referenceHeight = max(prevHeight, nextHeight)

        // 1. 行間が同一テキストブロックの折り返し範囲内であること
        let verticalGap = nextLine.minY - previousLine.maxY
        guard verticalGap <= referenceHeight * maxVerticalGapRatio else {
            return false
        }

        // 2. フォント高さが同一文字サイズ帯であること
        //    ディセンダの有無による 0.68 倍程度の差に加え、片方の行のみに背景チップ付きインラインコードがある場合は
        //    チップの上下余白分だけ Vision の行枠が膨らむため 0.55 倍まで許容する
        let heightRatio = min(prevHeight, nextHeight) / max(prevHeight, nextHeight)
        let hasInlineCodeAsymmetry = previousLine.containsInlineCode != nextLine.containsInlineCode
        let minHeightRatio: CGFloat = hasInlineCodeAsymmetry ? 0.55 : 0.68
        guard heightRatio >= minHeightRatio else {
            return false
        }

        // 3. 前の行が文末の終端記号で完結していれば意図的な改行とみなす
        let prevText = previousLine.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextText = nextLine.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prevText.isEmpty, !nextText.isEmpty else {
            return false
        }
        if endsWithSentenceTerminator(prevText) {
            return false
        }

        // 4. 前の行が右端付近（80% 以上）まで到達しており、右余白に次行の先頭単位が収まらないこと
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
        estimateLeadingUnitWidth(width: line.width, text: text)
    }

    /// 折り返し判定のため、対象幅とテキストから先頭文字（日本語）または先頭単語（英数）の推定表示幅を算出する
    /// - Parameter width: 対象行またはセグメントの正規化水平幅
    /// - Parameter text: トリム済みテキスト
    /// - Returns: 正規化 X 座標系における先頭単位の推定幅
    private func estimateLeadingUnitWidth(width: CGFloat, text: String) -> CGFloat {
        let charCount = max(text.count, 1)
        let avgCharWidth = max(width / CGFloat(charCount), 0.01)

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
        stripListMarker(from: StyledText(text: text))?.text
    }

    /// 行頭がリスト記号（•, -, ・, 1. 等）で始まる場合に記号を取り除き、太字範囲オフセットを追従させた StyledText を返す
    /// - Parameter styledText: 判定対象のスタイル付き行テキスト
    /// - Returns: リスト記号除去後の StyledText（リスト行でなければ nil）
    private func stripListMarker(from styledText: StyledText) -> StyledText? {
        let trimmedStyled = styledText.trimmingHorizontalWhitespace()
        let trimmed = trimmedStyled.text
        let chars = Array(trimmed)

        // 箇条書き記号のパターン
        let bulletMarkers = ["•", "・", "-", "*", "◦", "▪", "‣", "●", "○", "■", "□"]
        for marker in bulletMarkers {
            if trimmed.hasPrefix(marker) {
                let markerCount = marker.count
                let requiresSpace = (marker == "-" || marker == "*")
                let nextChar = markerCount < chars.count ? chars[markerCount] : nil
                if !requiresSpace || nextChar == " " || nextChar == "\t" || nextChar == "　" {
                    let remainder = trimmedStyled
                        .sliced(lowerBound: markerCount, upperBound: chars.count)
                        .trimmingHorizontalWhitespace()
                    if !remainder.isEmpty {
                        return remainder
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
                let lowerOffset = trimmed.distance(from: trimmed.startIndex, to: textRange.lowerBound)
                let upperOffset = trimmed.distance(from: trimmed.startIndex, to: textRange.upperBound)
                let cleaned = trimmedStyled
                    .sliced(lowerBound: lowerOffset, upperBound: upperOffset)
                    .trimmingHorizontalWhitespace()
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
                // ヘッダー行は要素自体が太字表示されるため太字の二重装飾は抑止し、インラインコードのみ反映する
                let headerLine = "| " + header.map {
                    $0.renderedAsMarkdown(escapeTablePipe: true, allowBold: false)
                }.joined(separator: " | ") + " |"
                let separatorLine = "| " + Array(repeating: "---", count: header.count).joined(separator: " | ") + " |"
                let bodyLines = rows.dropFirst().map { row in
                    "| " + row.map { $0.renderedAsMarkdown(escapeTablePipe: true) }.joined(separator: " | ") + " |"
                }
                return ([headerLine, separatorLine] + bodyLines).joined(separator: "\n")

            case .heading(let styledText):
                // 見出しは標準で太字表示されるため太字の二重装飾は抑止し、インラインコードのみ反映する
                return "## \(styledText.renderedAsMarkdown(allowBold: false))"

            case .list(let items):
                return items.map { item in
                    let indent = String(repeating: "  ", count: item.indentLevel)
                    return "\(indent)- \(item.styledText.renderedAsMarkdown())"
                }.joined(separator: "\n")

            case .paragraph(let lines):
                return lines.map { $0.renderedAsMarkdown() }.joined(separator: "\n")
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
                    // <th> は標準で太字表示されるため <strong> は付与せず、インラインコードのみ反映する
                    lines.append("      <th>\(cell.renderedAsHTML(newlineSeparator: "<br>", allowBold: false))</th>")
                }
                lines.append("    </tr>")
                lines.append("  </thead>")
                lines.append("  <tbody>")
                for row in rows.dropFirst() {
                    lines.append("    <tr>")
                    for cell in row {
                        lines.append("      <td>\(cell.renderedAsHTML(newlineSeparator: "<br>"))</td>")
                    }
                    lines.append("    </tr>")
                }
                lines.append("  </tbody>")
                lines.append("</table>")
                return lines.joined(separator: "\n")

            case .heading(let styledText):
                return "<h2>\(styledText.renderedAsHTML(newlineSeparator: "<br>", allowBold: false))</h2>"

            case .list(let items):
                var lines: [String] = ["<ul>"]
                for item in items {
                    let extraIndent = String(repeating: "  ", count: item.indentLevel)
                    lines.append("  \(extraIndent)<li>\(item.styledText.renderedAsHTML(newlineSeparator: "<br>"))</li>")
                }
                lines.append("</ul>")
                return lines.joined(separator: "\n")

            case .paragraph(let lines):
                let body = lines
                    .map { $0.renderedAsHTML(newlineSeparator: "<br>\n") }
                    .joined(separator: "<br>\n")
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
                return rows.map { row in
                    row.map { Self.normalizePlainTextTableCell($0.text) }.joined(separator: "\t")
                }.joined(separator: "\n")

            case .heading(let styledText):
                return styledText.text

            case .list(let items):
                return items.map { item in
                    let indent = String(repeating: "  ", count: item.indentLevel)
                    return "\(indent)- \(item.text)"
                }.joined(separator: "\n")

            case .paragraph(let lines):
                return lines.map(\.text).joined(separator: "\n")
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

    /// HTML テーブルセル内の特殊文字をエスケープし、改行を `<br>` タグへ変換する
    /// - Parameter text: セル文字列
    /// - Returns: HTML テーブルセル用にエスケープおよび改行変換された文字列
    public static func escapeHTMLTableCell(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { escapeHTML(String($0)) }
            .joined(separator: "<br>")
    }

    /// Plain Text（TSV）テーブルセル内の改行を半角スペースへ正規化する
    /// - Parameter text: セル文字列
    /// - Returns: 1 行の TSV セルとして安全な文字列
    public static func normalizePlainTextTableCell(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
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
        joinAdjacentStyledTexts(parts.map { StyledText(text: $0) }).text
    }

    /// 隣接する StyledText 断片を日本語・英語の境界に応じて自然に結合し、太字およびインラインコード範囲オフセットを正確に追従・統合する
    /// - Parameter parts: 結合対象の StyledText 配列
    /// - Returns: テキストと装飾範囲が結合された StyledText
    private func joinAdjacentStyledTexts(_ parts: [StyledText]) -> StyledText {
        guard let first = parts.first else { return .empty }
        var combinedText = first.text
        var combinedBoldRanges = first.boldRanges
        var combinedCodeRanges = first.inlineCodeRanges

        for next in parts.dropFirst() {
            guard !next.isEmpty else { continue }
            if combinedText.isEmpty {
                combinedText = next.text
                combinedBoldRanges = next.boldRanges
                combinedCodeRanges = next.inlineCodeRanges
                continue
            }

            let prevLength = combinedText.count
            let shouldInsertSpace: Bool
            if let lastScalar = combinedText.unicodeScalars.last,
               let firstScalar = next.text.unicodeScalars.first,
               isCJKCharacter(lastScalar) && isCJKCharacter(firstScalar) {
                shouldInsertSpace = false
            } else {
                shouldInsertSpace = true
            }

            let separatorLength = shouldInsertSpace ? 1 : 0
            if shouldInsertSpace {
                // 直前の終端と直後の先頭がどちらも太字であれば、間の結合スペースも太字スパンへ橋渡し統合する
                // （インラインコード同士は別々のコードスパンを誤融合しないようスペース跨ぎ結合を行わない）
                let prevEndsBold = combinedBoldRanges.last?.upperBound == prevLength
                let nextStartsBold = next.boldRanges.first?.lowerBound == 0
                if prevEndsBold && nextStartsBold {
                    combinedBoldRanges.append(prevLength..<(prevLength + 1))
                }
                combinedText += " "
            }

            let offset = prevLength + separatorLength
            for range in next.boldRanges {
                combinedBoldRanges.append((range.lowerBound + offset)..<(range.upperBound + offset))
            }
            for range in next.inlineCodeRanges {
                combinedCodeRanges.append((range.lowerBound + offset)..<(range.upperBound + offset))
            }
            combinedText += next.text
        }

        return StyledText(
            text: combinedText,
            boldRanges: combinedBoldRanges,
            inlineCodeRanges: combinedCodeRanges
        )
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

/// プレーンテキストと太字・インラインコード文字インデックス範囲を一体管理し、切り出し・結合・各フォーマット出力を担う内部構造体
internal struct StyledText: Sendable, Equatable {
    /// 単一行レンダリング時に扱うインライン装飾種別を表す列挙型
    private enum InlineSpanKind {
        /// 太字装飾
        case bold
        /// インラインコード装飾
        case inlineCode
    }

    /// 空の StyledText
    static let empty = StyledText(text: "", boldRanges: [], inlineCodeRanges: [])

    /// 装飾記号を含まないプレーンテキスト
    let text: String
    /// テキスト内で太字とする文字インデックス範囲配列（0 始まり・昇順・重複なし・インラインコードと排他）
    let boldRanges: [Range<Int>]
    /// テキスト内でインラインコードとする文字インデックス範囲配列（0 始まり・昇順・重複なし）
    let inlineCodeRanges: [Range<Int>]

    /// StyledText を初期化する
    /// - Parameter text: 装飾なしの文字列
    /// - Parameter boldRanges: 太字文字インデックス範囲配列（デフォルトは空配列）
    /// - Parameter inlineCodeRanges: インラインコード文字インデックス範囲配列（デフォルトは空配列）
    /// - Returns: 範囲が正規化された StyledText インスタンス
    init(
        text: String,
        boldRanges: [Range<Int>] = [],
        inlineCodeRanges: [Range<Int>] = []
    ) {
        self.text = text
        let normalizedCode = RecognizedBlock.normalizeRanges(inlineCodeRanges, textLength: text.count)
        let normalizedBold = RecognizedBlock.normalizeRanges(boldRanges, textLength: text.count)
        self.inlineCodeRanges = normalizedCode
        // インラインコードと太字が重複した場合はインラインコードを優先する
        self.boldRanges = RecognizedBlock.subtractRanges(normalizedBold, subtracting: normalizedCode)
    }

    /// テキストが空かどうかを返す
    /// - Returns: テキストが空文字列であれば true
    var isEmpty: Bool { text.isEmpty }

    /// 前後の空白および改行を除去しつつ、装飾範囲の文字オフセットを正確に追従させる
    /// - Returns: トリミング済みの StyledText
    func trimmingWhitespaceAndNewlines() -> StyledText {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 前後の水平空白（スペース・タブ等）を除去しつつ、装飾範囲の文字オフセットを正確に追従させる
    /// - Returns: 水平空白トリミング済みの StyledText
    func trimmingHorizontalWhitespace() -> StyledText {
        trimmingCharacters(in: .whitespaces)
    }

    /// 指定した CharacterSet に該当する先頭・末尾文字を除去し、装飾範囲をシフト・クランプする
    /// - Parameter characterSet: 除去対象の CharacterSet
    /// - Returns: トリミング済みの StyledText
    private func trimmingCharacters(in characterSet: CharacterSet) -> StyledText {
        let chars = Array(text)
        var lower = 0
        var upper = chars.count

        while lower < upper && Self.characterMatches(chars[lower], in: characterSet) {
            lower += 1
        }
        while upper > lower && Self.characterMatches(chars[upper - 1], in: characterSet) {
            upper -= 1
        }
        return sliced(lowerBound: lower, upperBound: upper)
    }

    /// 文字インデックス区間 `[lowerBound, upperBound)` を切り出し、太字・インラインコード範囲を新しい基準へシフト・クランプする
    /// - Parameter lowerBound: 開始文字インデックス（0 始まり）
    /// - Parameter upperBound: 終了文字インデックス（排他的）
    /// - Returns: 切り出された StyledText
    func sliced(lowerBound: Int, upperBound: Int) -> StyledText {
        let chars = Array(text)
        let clampedLower = max(0, min(lowerBound, chars.count))
        let clampedUpper = max(clampedLower, min(upperBound, chars.count))
        guard clampedLower < clampedUpper else {
            return .empty
        }

        let slicedText = String(chars[clampedLower..<clampedUpper])
        let shiftedBoldRanges: [Range<Int>] = boldRanges.compactMap { range in
            let start = max(clampedLower, range.lowerBound) - clampedLower
            let end = min(clampedUpper, range.upperBound) - clampedLower
            return start < end ? (start..<end) : nil
        }
        let shiftedCodeRanges: [Range<Int>] = inlineCodeRanges.compactMap { range in
            let start = max(clampedLower, range.lowerBound) - clampedLower
            let end = min(clampedUpper, range.upperBound) - clampedLower
            return start < end ? (start..<end) : nil
        }
        return StyledText(
            text: slicedText,
            boldRanges: shiftedBoldRanges,
            inlineCodeRanges: shiftedCodeRanges
        )
    }

    /// 複数の StyledText を指定区切り文字で連結し、太字およびインラインコード範囲オフセットを追従させる
    /// - Parameter parts: 連結対象の StyledText 配列
    /// - Parameter separator: 要素間に挿入する区切り文字列
    /// - Parameter bridgeBoldAcrossSeparator: 前後がともに太字終端/始端のとき区切り文字も太字に含めるか
    /// - Returns: 連結済みの StyledText
    static func joined(
        _ parts: [StyledText],
        separator: String,
        bridgeBoldAcrossSeparator: Bool
    ) -> StyledText {
        guard !parts.isEmpty else { return .empty }
        var combinedText = ""
        var combinedBoldRanges: [Range<Int>] = []
        var combinedCodeRanges: [Range<Int>] = []
        let sepLength = separator.count

        for (index, part) in parts.enumerated() {
            if index > 0 {
                let prevLength = combinedText.count
                if bridgeBoldAcrossSeparator && sepLength > 0 && !separator.contains("\n") {
                    let prevEndsBold = combinedBoldRanges.last?.upperBound == prevLength
                    let nextStartsBold = part.boldRanges.first?.lowerBound == 0
                    if prevEndsBold && nextStartsBold {
                        combinedBoldRanges.append(prevLength..<(prevLength + sepLength))
                    }
                }
                combinedText += separator
            }

            let offset = combinedText.count
            for range in part.boldRanges {
                combinedBoldRanges.append((range.lowerBound + offset)..<(range.upperBound + offset))
            }
            for range in part.inlineCodeRanges {
                combinedCodeRanges.append((range.lowerBound + offset)..<(range.upperBound + offset))
            }
            combinedText += part.text
        }

        return StyledText(
            text: combinedText,
            boldRanges: combinedBoldRanges,
            inlineCodeRanges: combinedCodeRanges
        )
    }

    /// 太字範囲（`**...**`）およびインラインコード範囲（`` `...` ``）を反映した Markdown 文字列へ変換する（改行跨ぎは行ごとに開閉する）
    /// - Parameter escapeTablePipe: Markdown 表セル向けに `|` エスケープおよび改行の `<br>` 変換を行う場合は true
    /// - Parameter allowBold: 太字装飾を出力する場合は true（見出しや表ヘッダーでは false）
    /// - Returns: Markdown レンダリング済みの文字列
    func renderedAsMarkdown(escapeTablePipe: Bool = false, allowBold: Bool = true) -> String {
        let lines = splitByNewlines()
        let renderedLines = lines.map { line -> String in
            line.renderSingleLine(
                allowBold: allowBold,
                escape: { segment in
                    escapeTablePipe ? segment.replacingOccurrences(of: "|", with: "\\|") : segment
                },
                wrapBold: { escaped in
                    "**\(escaped)**"
                },
                wrapInlineCode: { rawCode in
                    let tableSafe = escapeTablePipe
                        ? rawCode.replacingOccurrences(of: "|", with: "\\|")
                        : rawCode
                    return Self.wrapMarkdownInlineCode(tableSafe)
                }
            )
        }
        return renderedLines.joined(separator: escapeTablePipe ? "<br>" : "\n")
    }

    /// 太字範囲（`<strong>...</strong>`）およびインラインコード範囲（`<code>...</code>`）を反映した HTML 文字列へ変換する
    /// - Parameter newlineSeparator: 改行文字の置換先文字列（例: `"<br>"` または `"<br>\n"`）
    /// - Parameter allowBold: 太字装飾を出力する場合は true（見出しや表ヘッダーでは false）
    /// - Returns: HTML レンダリング済みの文字列
    func renderedAsHTML(newlineSeparator: String = "<br>", allowBold: Bool = true) -> String {
        let lines = splitByNewlines()
        let renderedLines = lines.map { line -> String in
            line.renderSingleLine(
                allowBold: allowBold,
                escape: { segment in
                    LayoutAnalyzer.escapeHTML(segment)
                },
                wrapBold: { escaped in
                    "<strong>\(escaped)</strong>"
                },
                wrapInlineCode: { rawCode in
                    "<code>\(LayoutAnalyzer.escapeHTML(rawCode))</code>"
                }
            )
        }
        return renderedLines.joined(separator: newlineSeparator)
    }

    /// 文字列を CommonMark 準拠の Markdown インラインコード記法で安全に囲む
    /// - Parameter code: インラインコード本文（表セル用パイプエスケープ適用後）
    /// - Returns: バッククォートで適切に囲まれた Markdown インラインコード文字列
    private static func wrapMarkdownInlineCode(_ code: String) -> String {
        var maxRun = 0
        var currentRun = 0
        for ch in code {
            if ch == "`" {
                currentRun += 1
                if currentRun > maxRun {
                    maxRun = currentRun
                }
            } else {
                currentRun = 0
            }
        }
        let fence = String(repeating: "`", count: maxRun + 1)
        let startsOrEndsWithBacktick = code.first == "`" || code.last == "`"
        let hasLeadingAndTrailingSpace = code.first == " " && code.last == " " && code.contains(where: { $0 != " " })
        if startsOrEndsWithBacktick || hasLeadingAndTrailingSpace {
            return "\(fence) \(code) \(fence)"
        }
        return "\(fence)\(code)\(fence)"
    }

    /// 改行コード（`\r\n`, `\r`, `\n`）で 1 行ごとの StyledText 配列へ分割する
    /// - Returns: 改行ごとに分割された StyledText 配列
    private func splitByNewlines() -> [StyledText] {
        // 先に \r\n を \n へ正規化しつつ boldRanges / inlineCodeRanges を追従させる
        let rawChars = Array(text)
        var normalizedChars: [Character] = []
        normalizedChars.reserveCapacity(rawChars.count)
        // 元文字インデックスから正規化後文字インデックスへの対応表（終端含む）
        var indexMap = [Int](repeating: 0, count: rawChars.count + 1)

        var i = 0
        while i < rawChars.count {
            indexMap[i] = normalizedChars.count
            if rawChars[i] == "\r\n" || rawChars[i] == "\r" {
                normalizedChars.append("\n")
            } else {
                normalizedChars.append(rawChars[i])
            }
            i += 1
        }
        indexMap[rawChars.count] = normalizedChars.count

        let mappedBoldRanges: [Range<Int>] = boldRanges.compactMap { range in
            let lower = indexMap[min(range.lowerBound, rawChars.count)]
            let upper = indexMap[min(range.upperBound, rawChars.count)]
            return lower < upper ? (lower..<upper) : nil
        }
        let mappedCodeRanges: [Range<Int>] = inlineCodeRanges.compactMap { range in
            let lower = indexMap[min(range.lowerBound, rawChars.count)]
            let upper = indexMap[min(range.upperBound, rawChars.count)]
            return lower < upper ? (lower..<upper) : nil
        }
        let normalizedStyled = StyledText(
            text: String(normalizedChars),
            boldRanges: mappedBoldRanges,
            inlineCodeRanges: mappedCodeRanges
        )

        var lineResults: [StyledText] = []
        var lineStart = 0
        for idx in normalizedChars.indices where normalizedChars[idx] == "\n" {
            lineResults.append(normalizedStyled.sliced(lowerBound: lineStart, upperBound: idx))
            lineStart = idx + 1
        }
        lineResults.append(normalizedStyled.sliced(lowerBound: lineStart, upperBound: normalizedChars.count))
        return lineResults
    }

    /// 改行を含まない単一行 StyledText を、装飾スパンの前後空白を装飾外へ逃がしながらフォーマット出力する
    /// - Parameter allowBold: 太字装飾を適用する場合は true
    /// - Parameter escape: 通常・太字テキスト共通のエスケープ変換クロージャ
    /// - Parameter wrapBold: エスケープ済み太字テキストを装飾で包むクロージャ
    /// - Parameter wrapInlineCode: 未エスケープのインラインコード文字列を装飾・エスケープして包むクロージャ
    /// - Returns: レンダリング済みの 1 行文字列
    private func renderSingleLine(
        allowBold: Bool,
        escape: (String) -> String,
        wrapBold: (String) -> String,
        wrapInlineCode: (String) -> String
    ) -> String {
        guard !text.isEmpty else { return "" }
        let activeBoldRanges = allowBold ? boldRanges : []
        guard !activeBoldRanges.isEmpty || !inlineCodeRanges.isEmpty else {
            return escape(text)
        }

        let chars = Array(text)

        /// 指定範囲配列の各要素から前後空白を装飾外へトリミングして正規化するローカルヘルパー
        /// - Parameter ranges: トリミング対象の文字インデックス範囲配列
        /// - Returns: 前後空白を除外した正規化済み範囲配列
        func trimSpanEdges(_ ranges: [Range<Int>]) -> [Range<Int>] {
            RecognizedBlock.normalizeRanges(
                ranges.compactMap { range in
                    var lower = range.lowerBound
                    var upper = range.upperBound
                    while lower < upper && chars[lower].isWhitespace {
                        lower += 1
                    }
                    while upper > lower && chars[upper - 1].isWhitespace {
                        upper -= 1
                    }
                    return lower < upper ? (lower..<upper) : nil
                },
                textLength: chars.count
            )
        }

        let trimmedCodeRanges = trimSpanEdges(inlineCodeRanges)
        let trimmedBoldRanges = RecognizedBlock.subtractRanges(
            trimSpanEdges(activeBoldRanges),
            subtracting: trimmedCodeRanges
        )

        var spans: [(range: Range<Int>, kind: InlineSpanKind)] = []
        spans.reserveCapacity(trimmedBoldRanges.count + trimmedCodeRanges.count)
        for range in trimmedBoldRanges {
            spans.append((range: range, kind: .bold))
        }
        for range in trimmedCodeRanges {
            spans.append((range: range, kind: .inlineCode))
        }
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }

        guard !spans.isEmpty else {
            return escape(text)
        }

        var output = ""
        var cursor = 0
        for span in spans {
            if cursor < span.range.lowerBound {
                output += escape(String(chars[cursor..<span.range.lowerBound]))
            }
            let segment = String(chars[span.range.lowerBound..<span.range.upperBound])
            switch span.kind {
            case .bold:
                output += wrapBold(escape(segment))
            case .inlineCode:
                output += wrapInlineCode(segment)
            }
            cursor = span.range.upperBound
        }
        if cursor < chars.count {
            output += escape(String(chars[cursor..<chars.count]))
        }
        return output
    }

    /// 文字を構成するすべての Unicode スカラーが指定 CharacterSet に含まれるか判定する
    /// - Parameter character: 判定対象の文字
    /// - Parameter characterSet: 判定に使用する CharacterSet
    /// - Returns: すべてのスカラーが含まれる場合は true
    private static func characterMatches(_ character: Character, in characterSet: CharacterSet) -> Bool {
        !character.unicodeScalars.isEmpty && character.unicodeScalars.allSatisfy { characterSet.contains($0) }
    }
}

/// 同一行内の水平セグメント（セル候補）を表す内部構造体
internal struct HorizontalSegment: Sendable, Equatable {
    /// セグメント内の結合済みスタイル付きテキスト
    let styledText: StyledText
    /// セグメント左端 X 座標
    let minX: CGFloat
    /// セグメント右端 X 座標
    let maxX: CGFloat
    /// セグメント上端 Y 座標
    let minY: CGFloat
    /// セグメント下端 Y 座標
    let maxY: CGFloat

    /// セグメント内の結合済みプレーンテキスト
    /// - Returns: 装飾なしの結合済みテキスト
    var text: String { styledText.text }

    /// セグメントの水平幅
    /// - Returns: maxX - minX の幅
    var width: CGFloat { max(0, maxX - minX) }

    /// セグメントの垂直高さ
    /// - Returns: maxY - minY の高さ
    var height: CGFloat { max(0, maxY - minY) }

    /// セグメントの中心 Y 座標
    /// - Returns: (minY + maxY) / 2
    var centerY: CGFloat { (minY + maxY) / 2.0 }
}

/// 表解析における推定列トラックを表す内部構造体
private struct ColumnTrack {
    /// 列トラックの左端 X 座標
    var minX: CGFloat
    /// 列トラックの右端 X 座標
    var maxX: CGFloat
    /// この列を占有している入力行インデックス集合
    var occupiedRows: Set<Int>

    /// 列トラックの中心 X 座標
    /// - Returns: (minX + maxX) / 2
    var centerX: CGFloat { (minX + maxX) / 2.0 }
}

/// 列インデックスが割り当てられた表内セルセグメントを表す内部構造体
private struct TableCellSegment {
    /// 割り当てられた列インデックス（0 始まり）
    let column: Int
    /// 該当セグメントの幾何・テキスト情報
    let segment: HorizontalSegment
}

/// 列割り当て済みの 1 行クラスタを表す内部構造体
private struct TableLineEntry {
    /// 行の上端 Y 座標
    let minY: CGFloat
    /// 行の下端 Y 座標
    let maxY: CGFloat
    /// 行の平均推定フォント高さ
    let averageFontHeight: CGFloat
    /// 行内に含まれる列割り当て済みセルセグメント配列
    let cells: [TableCellSegment]
}

/// 複数行セルを統合した表の 1 論理行を表す内部構造体
private struct LogicalTableRow {
    /// 列インデックスごとのセルセグメント配列
    var segmentsByColumn: [Int: [HorizontalSegment]]
    /// 論理行の上端 Y 座標
    var minY: CGFloat
    /// 論理行の下端 Y 座標
    var maxY: CGFloat
    /// 論理行に含まれる行エントリのフォント高さ合計
    private var fontHeightSum: CGFloat
    /// 論理行に含まれる行エントリ数
    private var entryCount: Int

    /// 1 つの TableLineEntry から論理行を初期化する
    /// - Parameter entry: 初期化する行エントリ
    /// - Returns: 初期化された LogicalTableRow インスタンス
    init(entry: TableLineEntry) {
        var map: [Int: [HorizontalSegment]] = [:]
        for cell in entry.cells {
            map[cell.column, default: []].append(cell.segment)
        }
        self.segmentsByColumn = map
        self.minY = entry.minY
        self.maxY = entry.maxY
        self.fontHeightSum = entry.averageFontHeight
        self.entryCount = 1
    }

    /// この論理行が占有している列インデックス集合
    /// - Returns: 非空の列インデックス Set
    var occupiedColumns: Set<Int> {
        Set(segmentsByColumn.keys)
    }

    /// 論理行の平均推定フォント高さ
    /// - Returns: 平均フォント高さ
    var averageFontHeight: CGFloat {
        guard entryCount > 0 else { return 0.02 }
        return fontHeightSum / CGFloat(entryCount)
    }

    /// 別の論理行バンドをこの論理行へ統合する
    /// - Parameter other: 統合元の LogicalTableRow
    mutating func merge(with other: LogicalTableRow) {
        for (col, segments) in other.segmentsByColumn {
            segmentsByColumn[col, default: []].append(contentsOf: segments)
        }
        minY = min(minY, other.minY)
        maxY = max(maxY, other.maxY)
        fontHeightSum += other.fontHeightSum
        entryCount += other.entryCount
    }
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

    /// 行内のいずれかのブロックに背景色付きインラインコードが含まれるかどうか
    /// - Returns: インラインコード範囲を持つブロックが 1 つ以上あれば true
    var containsInlineCode: Bool {
        blocks.contains { !$0.inlineCodeRanges.isEmpty }
    }

    /// 行内セグメントをスペース結合した 1 行のスタイル付きテキスト
    /// - Returns: 太字範囲を保持した行全体の StyledText
    var combinedStyledText: StyledText {
        StyledText.joined(segments.map(\.styledText), separator: " ", bridgeBoldAcrossSeparator: true)
    }

    /// 行内セグメントをスペース結合した 1 行文字列
    /// - Returns: 行全体のテキスト
    var combinedText: String {
        combinedStyledText.text
    }
}

/// 表領域と非テーブル領域を粗く分割した内部セクション表現
private enum RawSection {
    /// 検出された表（2 次元セル配列、先頭行がヘッダ）
    case table(rows: [[StyledText]])
    /// 表以外の連続テキスト行群
    case textLines([LineCluster])
}

/// リスト項目とインデント階層を表す内部構造体
private struct ListItem {
    /// 記号除去済みのスタイル付き項目テキスト
    let styledText: StyledText
    /// インデント階層（0 始まり）
    let indentLevel: Int

    /// 記号除去済みのプレーンテキスト
    /// - Returns: 装飾なしの項目テキスト
    var text: String { styledText.text }
}

/// 出力フォーマット変換直前の構造化セクション表現
private enum StructuredSection {
    /// 表セクション
    case table(rows: [[StyledText]])
    /// 見出しセクション
    case heading(styledText: StyledText)
    /// リストセクション
    case list(items: [ListItem])
    /// 段落セクション
    case paragraph(lines: [StyledText])
}
