import CoreGraphics
import Foundation
import Vision

/// 入力画像（CGImage）上の文字ピクセル特徴をオフライン解析し、各認識ブロック内の太字文字範囲を抽出する判定エンジン
public struct BoldTextDetector: Sendable {
    /// 1 つの認識ブロックに対応する解析入力データ
    public struct BlockInput: Sendable {
        /// 前後空白除去済みの認識テキスト
        public let text: String
        /// ブロック全体のバウンディングボックス（Vision 座標系・左下原点 0.0〜1.0）
        public let observationBoundingBox: CGRect
        /// `text` の各文字（`Array(text)` と同じインデックス）に対応するバウンディングボックス（Vision 座標系・左下原点）
        public let characterBoundingBoxes: [CGRect?]

        /// BlockInput を初期化する
        /// - Parameter text: 前後空白除去済みの認識テキスト
        /// - Parameter observationBoundingBox: ブロック全体のバウンディングボックス（左下原点）
        /// - Parameter characterBoundingBoxes: 各文字のバウンディングボックス配列（左下原点）
        /// - Returns: 初期化された BlockInput インスタンス
        public init(
            text: String,
            observationBoundingBox: CGRect,
            characterBoundingBoxes: [CGRect?]
        ) {
            self.text = text
            self.observationBoundingBox = observationBoundingBox
            self.characterBoundingBoxes = characterBoundingBoxes
        }
    }

    /// BoldTextDetector を初期化する
    /// - Returns: 初期化された BoldTextDetector インスタンス
    public init() {}

    /// Vision の認識結果一覧と元画像（CGImage）から、各ブロックの太字文字インデックス範囲配列を抽出する
    /// - Parameter cgImage: OCR 認識に使用した正立済みの CGImage
    /// - Parameter observations: Vision が返した VNRecognizedTextObservation とトリミング済みテキストの対応配列
    /// - Parameter excludedRanges: インラインコード等として太字判定・ベースライン算出から除外する各ブロックの文字範囲配列
    /// - Parameter excludedPixelXRuns: 背景チップ領域のはみ出し混入を防ぐため文字測定から除外する各ブロックの水平ピクセル区間配列
    /// - Returns: 入力配列と同じ順序で対応する太字文字インデックス範囲（`[Range<Int>]`）の配列
    public func detectBoldRanges(
        in cgImage: CGImage,
        observations: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)],
        excludedRanges: [[Range<Int>]] = [],
        excludedPixelXRuns: [[Range<Int>]] = []
    ) -> [[Range<Int>]] {
        let inputs: [BlockInput] = observations.map { item in
            let charBoxes = Self.extractCharacterBoundingBoxes(
                from: item.candidate,
                trimmedText: item.trimmedText
            )
            return BlockInput(
                text: item.trimmedText,
                observationBoundingBox: item.observationBox,
                characterBoundingBoxes: charBoxes
            )
        }
        return detectBoldRanges(
            in: cgImage,
            blocks: inputs,
            excludedRanges: excludedRanges,
            excludedPixelXRuns: excludedPixelXRuns
        )
    }

    /// 任意の BlockInput 配列と元画像（CGImage）から、各ブロックの太字文字インデックス範囲配列を抽出する
    /// - Parameter cgImage: 解析対象の CGImage
    /// - Parameter blocks: 各テキストブロックの文字矩形入力配列
    /// - Parameter excludedRanges: インラインコード等として太字判定・ベースライン算出から除外する各ブロックの文字範囲配列
    /// - Parameter excludedPixelXRuns: 背景チップ領域のはみ出し混入を防ぐため文字測定から除外する各ブロックの水平ピクセル区間配列
    /// - Returns: 入力配列と同じ順序で対応する太字文字インデックス範囲（`[Range<Int>]`）の配列
    public func detectBoldRanges(
        in cgImage: CGImage,
        blocks: [BlockInput],
        excludedRanges: [[Range<Int>]] = [],
        excludedPixelXRuns: [[Range<Int>]] = []
    ) -> [[Range<Int>]] {
        guard !blocks.isEmpty,
              let grayImage = GrayscaleBuffer(cgImage: cgImage) else {
            return Array(repeating: [], count: blocks.count)
        }

        // 1. 各ブロック・各文字のピクセル特徴量（ストローク幅・実測グリフ高さ・最小ラン幅）を抽出する
        var measuredBlocks = blocks.enumerated().map { index, block in
            let blockExclusions = index < excludedRanges.count ? excludedRanges[index] : []
            let blockExcludedPixelXRuns = index < excludedPixelXRuns.count ? excludedPixelXRuns[index] : []
            return measureBlock(
                block,
                in: grayImage,
                excludedRanges: blockExclusions,
                excludedPixelXRuns: blockExcludedPixelXRuns
            )
        }

        // 2. 同サイズ帯の複数文字ブロックを参照し、短いブロックでの実測高さ過小評価を安定化する
        stabilizeEffectiveLineHeights(&measuredBlocks)

        // 3. ドキュメント全体の通常文字ベースライン（正規化ストローク幅・正規化ラン幅）を算出する
        guard let baseline = computeDocumentBaseline(from: measuredBlocks) else {
            return Array(repeating: [], count: blocks.count)
        }

        // 4. ベースラインに対する相対太さから、ブロック単位およびインライン部分太字スパンを抽出する
        return measuredBlocks.map { block in
            classifyBoldRanges(for: block, baseline: baseline)
        }
    }

    // MARK: - Vision 文字バウンディングボックス抽出

    /// VNRecognizedText からトリミング済み文字列の各文字に対応する Vision バウンディングボックス配列を抽出する
    /// - Parameter candidate: Vision の認識テキスト候補
    /// - Parameter trimmedText: 前後空白除去済みのテキスト
    /// - Returns: `Array(trimmedText)` と同じ長さの文字バウンディングボックス配列（取得失敗文字は nil）
    private static func extractCharacterBoundingBoxes(
        from candidate: VNRecognizedText,
        trimmedText: String
    ) -> [CGRect?] {
        let fullString = candidate.string
        guard let trimmedRange = fullString.range(of: trimmedText) else {
            return Array(repeating: nil, count: trimmedText.count)
        }

        var boxes: [CGRect?] = []
        boxes.reserveCapacity(trimmedText.count)

        var cursor = trimmedRange.lowerBound
        while cursor < trimmedRange.upperBound {
            let next = fullString.index(after: cursor)
            if fullString[cursor].isWhitespace {
                boxes.append(nil)
            } else if let box = try? candidate.boundingBox(for: cursor..<next) {
                boxes.append(box.boundingBox)
            } else {
                boxes.append(nil)
            }
            cursor = next
        }
        return boxes
    }

    // MARK: - 1. ブロック・文字単位の視覚特徴抽出

    /// 1 ブロック内の全文字について局所背景極性およびストローク特徴量を測定する
    /// - Parameter block: 解析対象の BlockInput
    /// - Parameter image: 8-bit グレースケール画像バッファ
    /// - Parameter excludedRanges: インラインコード等として測定・太字判定から除外する文字インデックス範囲配列
    /// - Parameter excludedPixelXRuns: 背景チップ領域のはみ出し混入を防ぐため文字測定から除外する水平ピクセル区間配列
    /// - Returns: 文字ごとの測定値を格納した MeasuredBlock
    private func measureBlock(
        _ block: BlockInput,
        in image: GrayscaleBuffer,
        excludedRanges: [Range<Int>],
        excludedPixelXRuns: [Range<Int>]
    ) -> MeasuredBlock {
        let characters = Array(block.text)
        let normalizedExclusions = RecognizedBlock.normalizeRanges(excludedRanges, textLength: characters.count)
        var excludedIndices = Set<Int>()
        for range in normalizedExclusions {
            for idx in range {
                excludedIndices.insert(idx)
            }
        }

        let obsPixelRect = visionRectToPixelRect(
            block.observationBoundingBox,
            imageWidth: image.width,
            imageHeight: image.height
        )
        let (bgLum, peakContrast) = estimateLocalBackgroundAndContrast(
            in: image,
            pixelRect: obsPixelRect
        )

        var measurements: [CharMeasurement?] = Array(repeating: nil, count: characters.count)
        var contentGlyphHeights: [Double] = []

        if peakContrast >= 18.0 {
            for idx in characters.indices {
                // インラインコード領域はチップ背景色によるストローク過大評価を防ぐため測定から除外する
                guard !excludedIndices.contains(idx) else {
                    continue
                }
                let ch = characters[idx]
                guard !ch.isWhitespace,
                      idx < block.characterBoundingBoxes.count,
                      let charBox = block.characterBoundingBoxes[idx] else {
                    continue
                }
                if let measurement = measureCharacter(
                    ch,
                    visionRect: charBox,
                    in: image,
                    backgroundLuminance: bgLum,
                    peakContrast: peakContrast,
                    excludedPixelXRuns: excludedPixelXRuns
                ) {
                    measurements[idx] = measurement
                    if measurement.isMeasurableContent {
                        contentGlyphHeights.append(measurement.glyphHeight)
                    }
                }
            }
        }

        contentGlyphHeights.sort()
        let fallbackHeight = max(1.0, Double(obsPixelRect.maxY - obsPixelRect.minY))
        let rawLineHeight: Double
        if !contentGlyphHeights.isEmpty {
            rawLineHeight = percentile(sorted: contentGlyphHeights, p: 0.75)
        } else {
            rawLineHeight = fallbackHeight
        }

        return MeasuredBlock(
            characters: characters,
            observationPixelHeight: fallbackHeight,
            rawLineHeight: rawLineHeight,
            effectiveLineHeight: rawLineHeight,
            measurableContentCount: contentGlyphHeights.count,
            measurements: measurements,
            excludedRanges: normalizedExclusions,
            excludedIndices: excludedIndices
        )
    }

    /// 観測矩形の外周パディング領域から背景輝度を推定し、内部の前景コントラスト上限を算出する
    /// - Parameter image: 8-bit グレースケール画像バッファ
    /// - Parameter pixelRect: 観測領域のピクセル矩形
    /// - Returns: (背景輝度, 前景ピークコントラスト) のタプル
    private func estimateLocalBackgroundAndContrast(
        in image: GrayscaleBuffer,
        pixelRect: PixelRect
    ) -> (background: Double, peakContrast: Double) {
        let obsHeight = max(1, pixelRect.maxY - pixelRect.minY)
        let pad = max(2, obsHeight / 4)

        let bx0 = max(0, pixelRect.minX - pad)
        let bx1 = min(image.width - 1, pixelRect.maxX + pad)
        let by0 = max(0, pixelRect.minY - pad)
        let by1 = min(image.height - 1, pixelRect.maxY + pad)

        var borderValues: [UInt8] = []
        if bx1 > bx0 && by1 > by0 {
            borderValues.reserveCapacity((bx1 - bx0 + 1) * 2 + (by1 - by0 + 1) * 2)
            for x in bx0...bx1 {
                borderValues.append(image.pixel(x: x, y: by0))
                borderValues.append(image.pixel(x: x, y: by1))
            }
            for y in by0...by1 {
                borderValues.append(image.pixel(x: bx0, y: y))
                borderValues.append(image.pixel(x: bx1, y: y))
            }
        }
        borderValues.sort()
        let background = borderValues.isEmpty ? 255.0 : Double(borderValues[borderValues.count / 2])

        let xStart = max(0, pixelRect.minX)
        let xEnd = min(image.width, pixelRect.maxX)
        let yStart = max(0, pixelRect.minY)
        let yEnd = min(image.height, pixelRect.maxY)

        var contrasts: [Double] = []
        if xEnd > xStart && yEnd > yStart {
            contrasts.reserveCapacity((xEnd - xStart) * (yEnd - yStart))
            for y in yStart..<yEnd {
                for x in xStart..<xEnd {
                    let lum = Double(image.pixel(x: x, y: y))
                    contrasts.append(abs(lum - background))
                }
            }
        }
        contrasts.sort()
        let peakContrast = contrasts.isEmpty ? 0.0 : percentile(sorted: contrasts, p: 0.98)
        return (background, peakContrast)
    }

    /// 1 文字のピクセル領域からソフトインク量・勾配比ストローク幅・最小ラン幅・実測グリフ高さを算出する
    /// - Parameter character: 対象文字
    /// - Parameter visionRect: 文字のバウンディングボックス（Vision 座標系・左下原点）
    /// - Parameter image: 8-bit グレースケール画像バッファ
    /// - Parameter backgroundLuminance: 推定された局所背景輝度
    /// - Parameter peakContrast: 推定された前景ピークコントラスト
    /// - Parameter excludedPixelXRuns: 隣接する背景チップの水平ピクセル区間配列（はみ出し画素の混入を除外）
    /// - Returns: 測定に成功した場合は CharMeasurement、領域が極小または空の場合は nil
    private func measureCharacter(
        _ character: Character,
        visionRect: CGRect,
        in image: GrayscaleBuffer,
        backgroundLuminance: Double,
        peakContrast: Double,
        excludedPixelXRuns: [Range<Int>]
    ) -> CharMeasurement? {
        let baseRect = visionRectToPixelRect(
            visionRect,
            imageWidth: image.width,
            imageHeight: image.height
        )
        var cx0 = max(0, baseRect.minX - 1)
        var cx1 = min(image.width, baseRect.maxX + 1)
        let cy0 = max(0, baseRect.minY - 1)
        let cy1 = min(image.height, baseRect.maxY + 1)

        // Vision の粗い文字枠が隣接するインラインコード背景チップへ数ピクセルはみ出した場合、
        // チップのベタ塗り画素が余分なインクとして加算されてストローク幅が過大評価されるのを防ぐため
        // チップ区間（境界アンチエイリアス保護の ±2px 込み）を水平範囲から除外する
        if !excludedPixelXRuns.isEmpty {
            guard let clippedRange = clipHorizontalRange(
                cx0..<cx1,
                excluding: excludedPixelXRuns,
                boundaryMargin: 2
            ) else {
                return nil
            }
            cx0 = clippedRange.lowerBound
            cx1 = clippedRange.upperBound
        }

        let cw = cx1 - cx0
        let ch = cy1 - cy0
        guard cw >= 3, ch >= 3 else {
            return nil
        }

        // 極性非依存（ライト/ダーク両対応）のソフトインクマップを作成する
        var ink = [Double](repeating: 0.0, count: cw * ch)
        var inkSum = 0.0
        var minInkY = ch
        var maxInkY = -1
        var minInkX = cw
        var maxInkX = -1

        for y in 0..<ch {
            for x in 0..<cw {
                let lum = Double(image.pixel(x: cx0 + x, y: cy0 + y))
                let value = min(1.0, max(0.0, abs(lum - backgroundLuminance) / peakContrast))
                ink[y * cw + x] = value
                inkSum += value
                if value >= 0.35 {
                    if y < minInkY { minInkY = y }
                    if y > maxInkY { maxInkY = y }
                    if x < minInkX { minInkX = x }
                    if x > maxInkX { maxInkX = x }
                }
            }
        }

        guard maxInkY >= minInkY, maxInkX >= minInkX, inkSum >= 1.0 else {
            return nil
        }

        let glyphHeight = Double(maxInkY - minInkY + 1)

        // ソフト Total-Variation 比（2 * インク総量 / 勾配総量）により画数非依存の実効ストローク幅を算出する
        var gradSum = 0.0
        for y in 0..<ch {
            for x in 0..<cw {
                let cur = ink[y * cw + x]
                let right = (x + 1 < cw) ? ink[y * cw + (x + 1)] : 0.0
                let down = (y + 1 < ch) ? ink[(y + 1) * cw + x] : 0.0
                let dx = right - cur
                let dy = down - cur
                gradSum += sqrt(dx * dx + dy * dy)
                if x == 0 { gradSum += cur }
                if y == 0 { gradSum += cur }
            }
        }
        guard gradSum > 0.001 else {
            return nil
        }
        let strokeWidth = (2.0 * inkSum) / gradSum

        // コロン等の丸点記号・局所ストローク確認のため、前景ピクセルごとの最小ラン幅（水平/垂直）の中央値も算出する
        var runSamples: [Double] = []
        let foregroundThreshold = 0.50
        for y in minInkY...maxInkY {
            for x in minInkX...maxInkX {
                guard ink[y * cw + x] >= foregroundThreshold else { continue }
                var lx = x
                while lx > 0 && ink[y * cw + (lx - 1)] >= foregroundThreshold { lx -= 1 }
                var rx = x
                while rx + 1 < cw && ink[y * cw + (rx + 1)] >= foregroundThreshold { rx += 1 }
                var hRun = Double(rx - lx + 1)
                if lx > 0 { hRun += ink[y * cw + (lx - 1)] }
                if rx + 1 < cw { hRun += ink[y * cw + (rx + 1)] }

                var uy = y
                while uy > 0 && ink[(uy - 1) * cw + x] >= foregroundThreshold { uy -= 1 }
                var dy = y
                while dy + 1 < ch && ink[(dy + 1) * cw + x] >= foregroundThreshold { dy += 1 }
                var vRun = Double(dy - uy + 1)
                if uy > 0 { vRun += ink[(uy - 1) * cw + x] }
                if dy + 1 < ch { vRun += ink[(dy + 1) * cw + x] }

                runSamples.append(min(hRun, vRun))
            }
        }
        runSamples.sort()
        let runWidth = runSamples.isEmpty ? strokeWidth : percentile(sorted: runSamples, p: 0.50)

        return CharMeasurement(
            strokeWidth: strokeWidth,
            runWidth: runWidth,
            glyphHeight: glyphHeight,
            isMeasurableContent: Self.isMeasurableContentCharacter(character)
        )
    }

    // MARK: - 2. 実効グリフ高さの安定化とベースライン算出

    /// 短いブロック（1〜3 文字・英数字やカタカナ単独など）のグリフ高さ過小評価を、同サイズ帯の他ブロック基準高さで補正する
    /// - Parameter blocks: 測定済みブロック配列（インプレース更新）
    private func stabilizeEffectiveLineHeights(_ blocks: inout [MeasuredBlock]) {
        // 十分に文字数があり高さ推定が安定しているブロック群を参照プールとする
        let referenceBlocks = blocks.filter { $0.measurableContentCount >= 4 && $0.rawLineHeight >= 6.0 }
        guard !referenceBlocks.isEmpty else { return }

        for idx in blocks.indices {
            let block = blocks[idx]
            let obsH = block.observationPixelHeight
            // 観測ボックス高さが近い（±28% 以内）参照ブロックの実測グリフ高さを集める
            var peerHeights = referenceBlocks.compactMap { peer -> Double? in
                let ratio = peer.observationPixelHeight / max(obsH, 1.0)
                guard (0.72...1.28).contains(ratio) else { return nil }
                return peer.rawLineHeight
            }
            if peerHeights.isEmpty {
                // 観測ボックス高さが若干外れる単文字（例: 「ス」）向けに実測高さ近傍の参照も探す
                peerHeights = referenceBlocks.compactMap { peer -> Double? in
                    let ratio = peer.rawLineHeight / max(block.rawLineHeight, 1.0)
                    guard (0.85...1.30).contains(ratio) else { return nil }
                    return peer.rawLineHeight
                }
            }
            guard !peerHeights.isEmpty else { continue }
            peerHeights.sort()
            let bandHeight = percentile(sorted: peerHeights, p: 0.50)

            // 短いブロックまたは文字種由来の高さ下振れがあるブロックを同サイズ帯の基準高さへ引き上げる
            if block.measurableContentCount < 4 || block.rawLineHeight < bandHeight * 0.92 {
                blocks[idx].effectiveLineHeight = max(block.rawLineHeight, bandHeight)
            }
        }
    }

    /// ドキュメント全体の通常文字ベースライン（正規化ストローク幅および正規化ラン幅）を算出する
    /// - Parameter blocks: 実効グリフ高さ安定化済みのブロック配列
    /// - Returns: 算出された DocumentBaseline（有効サンプル不足時は nil）
    private func computeDocumentBaseline(from blocks: [MeasuredBlock]) -> DocumentBaseline? {
        var normSWValues: [Double] = []
        var normRunValues: [Double] = []

        for block in blocks where block.effectiveLineHeight >= 6.0 {
            for measurement in block.measurements {
                guard let m = measurement, m.isMeasurableContent else { continue }
                normSWValues.append(m.strokeWidth / block.effectiveLineHeight)
                normRunValues.append(m.runWidth / block.effectiveLineHeight)
            }
        }

        guard normSWValues.count >= 2 else {
            return nil
        }

        normSWValues.sort()
        normRunValues.sort()

        let baselineSW = robustLowerBaseline(sorted: normSWValues)
        let baselineRunW = robustLowerBaseline(sorted: normRunValues)
        guard baselineSW > 0.005 else {
            return nil
        }

        return DocumentBaseline(
            normalizedStrokeWidth: baselineSW,
            normalizedRunWidth: max(baselineRunW, baselineSW)
        )
    }

    /// 昇順ソート済み分布から、通常文字側の堅牢なベースライン値を推定する
    /// - Parameter sorted: 昇順ソート済みの正の実数配列
    /// - Returns: 通常文字ベースライン値
    private func robustLowerBaseline(sorted: [Double]) -> Double {
        let p30 = percentile(sorted: sorted, p: 0.30)
        let p50 = percentile(sorted: sorted, p: 0.50)
        // 下位半分が均一（通常文字が過半数または均一ウェイト画像）なら中央値を使って誤検出を防ぐ。
        // 太字が過半数を占め P50 が太字側へ引き上げられている場合は P30 を通常文字ベースラインとして採用する。
        if p50 / max(p30, 0.0001) < 1.12 {
            return p50
        }
        return p30
    }

    // MARK: - 3. 太字スパン分類（ブロック単位・インライン部分両対応）

    /// 1 ブロック内の各文字の相対ストローク太さから、太字文字インデックス範囲配列を抽出する
    /// - Parameter block: 測定済みブロック
    /// - Parameter baseline: ドキュメント全体の通常文字ベースライン
    /// - Returns: 正規化・前後空白トリム済みの太字文字インデックス範囲配列
    private func classifyBoldRanges(
        for block: MeasuredBlock,
        baseline: DocumentBaseline
    ) -> [Range<Int>] {
        let chars = block.characters
        let count = chars.count
        guard count > 0, block.effectiveLineHeight >= 6.0 else {
            return []
        }

        // 各文字のベースラインに対する相対ストローク幅比・ラン幅比を算出する
        let ratios: [Double?] = block.measurements.map { measurement in
            guard let m = measurement else { return nil }
            return (m.strokeWidth / block.effectiveLineHeight) / baseline.normalizedStrokeWidth
        }
        let runRatios: [Double?] = block.measurements.map { measurement in
            guard let m = measurement else { return nil }
            return (m.runWidth / block.effectiveLineHeight) / baseline.normalizedRunWidth
        }

        let contentIndices = block.measurements.indices.filter {
            block.measurements[$0]?.isMeasurableContent == true
        }
        guard !contentIndices.isEmpty else {
            return []
        }

        // フェーズ A: ブロック全体が太字（例: 表データセル全体・強調単語セル）であるかを判定する
        if isWholeBlockBold(
            contentIndices: contentIndices,
            ratios: ratios,
            effectiveLineHeight: block.effectiveLineHeight
        ) {
            let wholeRanges = RecognizedBlock.subtractRanges([0..<count], subtracting: block.excludedRanges)
            return trimAndNormalizeRanges(wholeRanges, in: chars)
        }

        // フェーズ B: 行内の部分的なインライン太字（例: 「視覚効果の設定：」のみ太字）を検出する
        // 1. 強い太字候補マークと、隣接太字に挟まれた弱め文字（画数の少ない「一」「の」等）のヒステリシス拡張
        var isBoldCandidate = Array(repeating: false, count: count)
        for idx in contentIndices {
            if let r = ratios[idx], r >= 1.24 {
                isBoldCandidate[idx] = true
            }
        }

        // 太字候補に隣接する有効文字が十分な太さ（>= 1.15）を持つ場合のみスパンを連続化する
        var changed = true
        while changed {
            changed = false
            for (pos, charIdx) in contentIndices.enumerated() where !isBoldCandidate[charIdx] {
                guard let r = ratios[charIdx], r >= 1.15 else { continue }
                let leftBold = pos > 0 && isBoldCandidate[contentIndices[pos - 1]]
                let rightBold = pos + 1 < contentIndices.count && isBoldCandidate[contentIndices[pos + 1]]
                // 左右両方に挟まれている、または片側が強く太字（>= 1.32）な場合に取り込む
                let strongNeighbor: Bool = {
                    if leftBold, let lr = ratios[contentIndices[pos - 1]], lr >= 1.32 { return true }
                    if rightBold, let rr = ratios[contentIndices[pos + 1]], rr >= 1.32 { return true }
                    return false
                }()
                if (leftBold && rightBold) || (strongNeighbor && r >= 1.18) {
                    isBoldCandidate[charIdx] = true
                    changed = true
                }
            }
        }

        // 2. 候補文字インデックスから連続スパンを構築し、空白・句読点・記号（最大 2 文字）による分断を結合する
        var rawSpans: [Range<Int>] = []
        var spanStart: Int?
        for idx in 0..<count {
            if isBoldCandidate[idx] {
                if spanStart == nil {
                    spanStart = idx
                }
            } else if let start = spanStart {
                rawSpans.append(start..<idx)
                spanStart = nil
            }
        }
        if let start = spanStart {
            rawSpans.append(start..<count)
        }

        let bridgedSpans = bridgeSymbolGaps(
            rawSpans,
            in: chars,
            excludedIndices: block.excludedIndices,
            maxGapLength: 2
        )

        // 3. 各候補スパンの統計検証を行い、小フォント漢字の 1 文字孤立スパイク誤検出を除外する
        var verifiedSpans: [Range<Int>] = []
        for span in bridgedSpans {
            let spanContentIndices = contentIndices.filter { span.contains($0) }
            let spanRatios = spanContentIndices.compactMap { ratios[$0] }
            guard !spanRatios.isEmpty else { continue }

            let avgRatio = spanRatios.reduce(0.0, +) / Double(spanRatios.count)

            if spanRatios.count >= 2 {
                let strongCount = spanRatios.filter { $0 >= 1.22 }.count
                let strongFraction = Double(strongCount) / Double(spanRatios.count)
                if avgRatio >= 1.26 && strongFraction >= 0.50 {
                    verifiedSpans.append(span)
                }
            } else if let onlyIndex = spanContentIndices.first, let onlyRatio = spanRatios.first {
                // 1 文字だけの孤立スパンは、小フォント漢字の画数潰れスパイクを除外するため厳格に検証する
                let runRatio = runRatios[onlyIndex] ?? onlyRatio
                let isLikelySmallKanjiBlob = block.effectiveLineHeight < 22.0 && runRatio >= 2.1
                if !isLikelySmallKanjiBlob && onlyRatio >= 1.48 {
                    verifiedSpans.append(span)
                }
            }
        }

        // 4. 太字スパン直後のラベル区切りコロン（`:` / `：`）が太字ドット径を持つ場合はスパンへ含める
        var expandedSpans: [Range<Int>] = []
        for span in verifiedSpans {
            var upper = span.upperBound
            if upper < count,
               !block.excludedIndices.contains(upper),
               chars[upper] == ":" || chars[upper] == "：" {
                // コロン直後にスペースが認識されて文字枠が広がった場合や微小領域で測定不可となった場合でも
                // 太字ラベル末尾の区切りコロンが安定して含まれるよう、緩やかな閾値で判定する
                let hasMeasurement = block.measurements[upper] != nil
                let colonRunRatio = runRatios[upper] ?? 0.0
                let colonRatio = ratios[upper] ?? 0.0
                if !hasMeasurement || colonRunRatio >= 1.12 || colonRatio >= 1.10 {
                    upper += 1
                }
            }
            expandedSpans.append(span.lowerBound..<upper)
        }

        let finalSpans = RecognizedBlock.subtractRanges(expandedSpans, subtracting: block.excludedRanges)
        return trimAndNormalizeRanges(finalSpans, in: chars)
    }

    /// ブロック内の全有効文字が全体として太字であるかどうかを判定する
    /// - Parameter contentIndices: ブロック内の有効文字インデックス配列
    /// - Parameter ratios: 各文字のベースライン比配列
    /// - Parameter effectiveLineHeight: ブロックの実効グリフ高さ
    /// - Returns: ブロック全体を太字と判定すべき場合は true
    private func isWholeBlockBold(
        contentIndices: [Int],
        ratios: [Double?],
        effectiveLineHeight: Double
    ) -> Bool {
        let validRatios = contentIndices.compactMap { ratios[$0] }
        guard !validRatios.isEmpty else { return false }

        let avgRatio = validRatios.reduce(0.0, +) / Double(validRatios.count)

        if validRatios.count == 1 {
            // 1 文字単独ブロックは十分な解像度または極めて明確な太さ差がある場合のみ太字とする
            let minSingleRatio = effectiveLineHeight >= 20.0 ? 1.38 : 1.48
            return avgRatio >= minSingleRatio
        }

        // 複数文字ブロックで平均比が閾値未満なら通常ブロック
        guard avgRatio >= 1.26 else { return false }

        // 大半の文字がベースラインより明確に太いこと（通常文字と太字が混在するインライン行を除外する）
        let elevatedCount = validRatios.filter { $0 >= 1.12 }.count
        let elevatedFraction = Double(elevatedCount) / Double(validRatios.count)
        guard elevatedFraction >= 0.65 else { return false }

        // 連続する 3 文字以上の明確な通常文字区間（平均比 <= 1.08）が存在する場合はインライン混在行とみなす
        if validRatios.count >= 4 {
            var consecutiveRegular = 0
            for r in validRatios {
                if r <= 1.08 {
                    consecutiveRegular += 1
                    if consecutiveRegular >= 3 {
                        return false
                    }
                } else {
                    consecutiveRegular = 0
                }
            }
        }

        return true
    }

    /// 2 つの太字スパンの間が短い空白・句読点・記号のみで構成されている場合に 1 つのスパンへ統合する
    /// - Parameter spans: 昇順の候補スパン配列
    /// - Parameter chars: ブロックの文字配列
    /// - Parameter excludedIndices: インラインコード等として跨ぎ統合を禁止する文字インデックス集合
    /// - Parameter maxGapLength: 統合を許容する最大ギャップ文字数
    /// - Returns: ギャップ補間後のスパン配列
    private func bridgeSymbolGaps(
        _ spans: [Range<Int>],
        in chars: [Character],
        excludedIndices: Set<Int>,
        maxGapLength: Int
    ) -> [Range<Int>] {
        guard !spans.isEmpty else { return [] }
        var result: [Range<Int>] = [spans[0]]
        for span in spans.dropFirst() {
            if let last = result.last {
                let gapLength = span.lowerBound - last.upperBound
                if gapLength <= 0 {
                    result[result.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
                    continue
                }
                if gapLength <= maxGapLength {
                    let gapRange = last.upperBound..<span.lowerBound
                    let crossesExcluded = gapRange.contains { excludedIndices.contains($0) }
                    let allNonContent = gapRange.allSatisfy { !Self.isMeasurableContentCharacter(chars[$0]) }
                    if !crossesExcluded && allNonContent {
                        result[result.count - 1] = last.lowerBound..<span.upperBound
                        continue
                    }
                }
            }
            result.append(span)
        }
        return result
    }

    /// 各太字スパンの前後空白を装飾外へトリミングし、重複・隣接範囲を正規化する
    /// - Parameter ranges: 候補スパン配列
    /// - Parameter chars: ブロックの文字配列
    /// - Returns: 前後空白トリム・統合済みの文字インデックス範囲配列
    private func trimAndNormalizeRanges(
        _ ranges: [Range<Int>],
        in chars: [Character]
    ) -> [Range<Int>] {
        let normalized = RecognizedBlock.normalizeBoldRanges(ranges, textLength: chars.count)
        let trimmed: [Range<Int>] = normalized.compactMap { range in
            var lower = range.lowerBound
            var upper = range.upperBound
            while lower < upper && chars[lower].isWhitespace {
                lower += 1
            }
            while upper > lower && chars[upper - 1].isWhitespace {
                upper -= 1
            }
            return lower < upper ? (lower..<upper) : nil
        }
        return RecognizedBlock.normalizeBoldRanges(trimmed, textLength: chars.count)
    }

    /// 水平ピクセル範囲から指定された除外区間群（境界マージン込み）を差し引き、残存する最長区間を返す
    /// - Parameter range: 対象文字の水平ピクセル範囲 `[cx0, cx1)`
    /// - Parameter excludedRuns: 除外する背景チップの水平ピクセル区間配列
    /// - Parameter boundaryMargin: チップ端の角丸・アンチエイリアス境界を確実に避けるための左右追加マージン（ピクセル）
    /// - Returns: 除外後に残存する最長の水平ピクセル範囲（残存しない場合は nil）
    private func clipHorizontalRange(
        _ range: Range<Int>,
        excluding excludedRuns: [Range<Int>],
        boundaryMargin: Int
    ) -> Range<Int>? {
        var remaining: [Range<Int>] = [range]
        for run in excludedRuns {
            let expandedLower = run.lowerBound - boundaryMargin
            let expandedUpper = run.upperBound + boundaryMargin
            var nextRemaining: [Range<Int>] = []
            for seg in remaining {
                if expandedUpper <= seg.lowerBound || expandedLower >= seg.upperBound {
                    nextRemaining.append(seg)
                } else {
                    if expandedLower > seg.lowerBound {
                        nextRemaining.append(seg.lowerBound..<expandedLower)
                    }
                    if expandedUpper < seg.upperBound {
                        nextRemaining.append(expandedUpper..<seg.upperBound)
                    }
                }
            }
            remaining = nextRemaining
            if remaining.isEmpty {
                return nil
            }
        }
        return remaining.max(by: { $0.count < $1.count })
    }

    // MARK: - ユーティリティ

    /// Vision 座標系（左下原点・正規化 0.0〜1.0）の矩形を画像ピクセル座標（左上原点）へ変換する
    /// - Parameter rect: Vision 正規化矩形
    /// - Parameter imageWidth: 画像のピクセル幅
    /// - Parameter imageHeight: 画像のピクセル高さ
    /// - Returns: クランプ済みの PixelRect
    private func visionRectToPixelRect(
        _ rect: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> PixelRect {
        let minX = max(0, min(imageWidth, Int(floor(rect.minX * CGFloat(imageWidth)))))
        let maxX = max(minX, min(imageWidth, Int(ceil(rect.maxX * CGFloat(imageWidth)))))
        let minY = max(0, min(imageHeight, Int(floor((1.0 - rect.maxY) * CGFloat(imageHeight)))))
        let maxY = max(minY, min(imageHeight, Int(ceil((1.0 - rect.minY) * CGFloat(imageHeight)))))
        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// 昇順ソート済み配列の指定パーセンタイル値（線形補間）を返す
    /// - Parameter sorted: 昇順ソート済みの数値配列
    /// - Parameter p: パーセンタイル位置（0.0〜1.0）
    /// - Returns: 補間されたパーセンタイル値
    private func percentile(sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0.0 }
        if sorted.count == 1 { return sorted[0] }
        let clampedP = min(max(p, 0.0), 1.0)
        let index = clampedP * Double(sorted.count - 1)
        let lower = Int(floor(index))
        let upper = Int(ceil(index))
        if lower == upper {
            return sorted[lower]
        }
        let weight = index - Double(lower)
        return sorted[lower] * (1.0 - weight) + sorted[upper] * weight
    }

    /// ストローク幅ベースラインおよび太字判定の主体とする本文文字（英数字・仮名・漢字等）かを判定する
    /// - Parameter character: 判定対象の文字
    /// - Returns: 空白・句読点・記号以外の文字であれば true
    private static func isMeasurableContentCharacter(_ character: Character) -> Bool {
        if character.isWhitespace || character.isNewline {
            return false
        }
        if character.isPunctuation || character.isSymbol {
            return false
        }
        return true
    }
}

// MARK: - 内部データ構造

/// 画像ピクセル座標系（左上原点）の整数矩形を表す内部構造体
private struct PixelRect {
    /// 左端ピクセル座標
    let minX: Int
    /// 上端ピクセル座標
    let minY: Int
    /// 右端ピクセル座標（排他的）
    let maxX: Int
    /// 下端ピクセル座標（排他的）
    let maxY: Int
}

/// 1 文字のストローク測定結果を保持する内部構造体
private struct CharMeasurement {
    /// Total-Variation 比による実効ストローク幅（ピクセル単位）
    let strokeWidth: Double
    /// 前景ピクセルの最小ラン幅中央値（ピクセル単位）
    let runWidth: Double
    /// 実測インク領域の垂直高さ（ピクセル単位）
    let glyphHeight: Double
    /// 空白・句読点・記号を除く本文文字かどうか
    let isMeasurableContent: Bool
}

/// 1 ブロック分の測定結果を保持する内部構造体
private struct MeasuredBlock {
    /// ブロック内の文字配列
    let characters: [Character]
    /// ブロック全体の観測矩形ピクセル高さ
    let observationPixelHeight: Double
    /// ブロック単体から算出した実測グリフ高さ
    let rawLineHeight: Double
    /// 同サイズ帯補正後の実効グリフ高さ
    var effectiveLineHeight: Double
    /// 測定できた本文文字の数
    let measurableContentCount: Int
    /// 各文字の測定結果配列（測定不可文字は nil）
    let measurements: [CharMeasurement?]
    /// インラインコード等として除外された文字インデックス範囲配列
    let excludedRanges: [Range<Int>]
    /// インラインコード等として除外された文字インデックス集合
    let excludedIndices: Set<Int>
}

/// ドキュメント全体の通常文字ベースライン指標を保持する内部構造体
private struct DocumentBaseline {
    /// 通常文字の正規化ストローク幅（strokeWidth / effectiveLineHeight）
    let normalizedStrokeWidth: Double
    /// 通常文字の正規化ラン幅（runWidth / effectiveLineHeight）
    let normalizedRunWidth: Double
}

/// CGImage を 8-bit グレースケール配列へ変換して保持する内部画像バッファ
private struct GrayscaleBuffer {
    /// 画像の幅（ピクセル）
    let width: Int
    /// 画像の高さ（ピクセル）
    let height: Int
    /// 行優先の 8-bit 輝度配列（0 = 黒〜255 = 白）
    private let pixels: [UInt8]

    /// CGImage から白背景合成済みの 8-bit グレースケールバッファを生成する
    /// - Parameter cgImage: 変換元の CGImage
    /// - Returns: 生成に成功した場合は GrayscaleBuffer、失敗時は nil
    init?(cgImage: CGImage) {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        var buffer = [UInt8](repeating: 255, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        // 透過 PNG であっても透明領域が黒潰れしないよう白で初期化してから描画する
        context.setFillColor(gray: 1.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        self.width = width
        self.height = height
        self.pixels = buffer
    }

    /// 指定座標の輝度値（0〜255）をクランプ付きで返す
    /// - Parameter x: X ピクセル座標
    /// - Parameter y: Y ピクセル座標
    /// - Returns: 該当ピクセルの 8-bit 輝度値
    func pixel(x: Int, y: Int) -> UInt8 {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        return pixels[cy * width + cx]
    }
}
