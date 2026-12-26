import CoreGraphics
import Foundation
import Vision

/// 入力画像（CGImage）上の背景チップ（ピル）領域をオフライン解析し、各認識ブロック内のインラインコード文字範囲を抽出する判定エンジン
public struct InlineCodeDetector: Sendable {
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

    /// 1 ブロックに対するインラインコード検出結果（文字インデックス範囲と検証済み背景チップの水平ピクセル区間）
    public struct BlockDetectionResult: Sendable, Equatable {
        /// 検出されたインラインコードの文字インデックス範囲配列
        public let ranges: [Range<Int>]
        /// 検証済み背景チップの水平ピクセル区間配列（画像左上原点 X 座標系 `[minX, maxX)`）
        public let chipPixelXRuns: [Range<Int>]

        /// BlockDetectionResult を初期化する
        /// - Parameter ranges: 検出されたインラインコードの文字インデックス範囲配列
        /// - Parameter chipPixelXRuns: 検証済み背景チップの水平ピクセル区間配列
        /// - Returns: 初期化された BlockDetectionResult インスタンス
        public init(ranges: [Range<Int>], chipPixelXRuns: [Range<Int>]) {
            self.ranges = ranges
            self.chipPixelXRuns = chipPixelXRuns
        }
    }

    /// InlineCodeDetector を初期化する
    /// - Returns: 初期化された InlineCodeDetector インスタンス
    public init() {}

    /// Vision の認識結果一覧と元画像（CGImage）から、各ブロックのインラインコード文字範囲と背景チップピクセル区間を抽出する
    /// - Parameter cgImage: OCR 認識に使用した正立済みの CGImage
    /// - Parameter observations: Vision が返した VNRecognizedText と観測矩形・トリミング済みテキストの対応配列
    /// - Returns: 入力配列と同じ順序で対応する BlockDetectionResult の配列
    public func detectInlineCodeDetails(
        in cgImage: CGImage,
        observations: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)]
    ) -> [BlockDetectionResult] {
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
        return detectInlineCodeDetails(in: cgImage, blocks: inputs)
    }

    /// 任意の BlockInput 配列と元画像（CGImage）から、各ブロックのインラインコード文字範囲と背景チップピクセル区間を抽出する
    /// - Parameter cgImage: 解析対象の CGImage
    /// - Parameter blocks: 各テキストブロックの文字矩形入力配列
    /// - Returns: 入力配列と同じ順序で対応する BlockDetectionResult の配列
    public func detectInlineCodeDetails(
        in cgImage: CGImage,
        blocks: [BlockInput]
    ) -> [BlockDetectionResult] {
        guard !blocks.isEmpty,
              let rgbImage = RGBImageBuffer(cgImage: cgImage) else {
            return Array(repeating: BlockDetectionResult(ranges: [], chipPixelXRuns: []), count: blocks.count)
        }

        return blocks.map { block in
            detectInlineCodeDetail(for: block, in: rgbImage)
        }
    }

    /// Vision の認識結果一覧と元画像（CGImage）から、各ブロックのインラインコード文字インデックス範囲配列を抽出する
    /// - Parameter cgImage: OCR 認識に使用した正立済みの CGImage
    /// - Parameter observations: Vision が返した VNRecognizedText と観測矩形・トリミング済みテキストの対応配列
    /// - Returns: 入力配列と同じ順序で対応するインラインコード文字インデックス範囲（`[Range<Int>]`）の配列
    public func detectInlineCodeRanges(
        in cgImage: CGImage,
        observations: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)]
    ) -> [[Range<Int>]] {
        detectInlineCodeDetails(in: cgImage, observations: observations).map(\.ranges)
    }

    /// 任意の BlockInput 配列と元画像（CGImage）から、各ブロックのインラインコード文字インデックス範囲配列を抽出する
    /// - Parameter cgImage: 解析対象の CGImage
    /// - Parameter blocks: 各テキストブロックの文字矩形入力配列
    /// - Returns: 入力配列と同じ順序で対応するインラインコード文字インデックス範囲（`[Range<Int>]`）の配列
    public func detectInlineCodeRanges(
        in cgImage: CGImage,
        blocks: [BlockInput]
    ) -> [[Range<Int>]] {
        detectInlineCodeDetails(in: cgImage, blocks: blocks).map(\.ranges)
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

    // MARK: - ブロック単位の背景チップ解析

    /// 1 ブロック内の背景色プロファイルから背景チップ付きインラインコード範囲およびチップ水平ピクセル区間を抽出する
    /// - Parameter block: 解析対象の BlockInput
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 正規化・前後空白トリム済みの文字範囲と検証済みチップ水平区間を含む BlockDetectionResult
    private func detectInlineCodeDetail(
        for block: BlockInput,
        in image: RGBImageBuffer
    ) -> BlockDetectionResult {
        let emptyResult = BlockDetectionResult(ranges: [], chipPixelXRuns: [])
        let chars = Array(block.text)
        guard !chars.isEmpty else { return emptyResult }

        let obsRect = visionRectToPixelRect(
            block.observationBoundingBox,
            imageWidth: image.width,
            imageHeight: image.height
        )
        let obsWidth = obsRect.maxX - obsRect.minX
        let obsHeight = obsRect.maxY - obsRect.minY
        guard obsWidth >= 4, obsHeight >= 6 else {
            return emptyResult
        }

        // 1. 観測行の上下外側マージンから、行・セルのベース背景色を推定する
        guard let pageBackground = estimatePageBackground(for: obsRect, in: image) else {
            return emptyResult
        }

        // 2. 観測行内の前景文字極性（ライト背景上の暗文字 / ダーク背景上の明文字）とピークコントラストを推定する
        let (isDarkText, peakContrast) = estimateTextPolarityAndContrast(
            for: obsRect,
            pageBackground: pageBackground,
            in: image
        )
        guard peakContrast >= 20.0 else {
            return emptyResult
        }

        // 3. 水平各列の垂直スリットから非インク局所背景色を抽出し、ベース背景と明確に異なるチップ背景列を特定する
        let padX = max(2, obsHeight / 4)
        let scanMinX = max(0, obsRect.minX - padX)
        let scanMaxX = min(image.width, obsRect.maxX + padX)
        guard scanMaxX > scanMinX else {
            return emptyResult
        }

        // Vision の観測矩形がチップより上下に大きくなる場合でもチップ内部を確実に捉えるため、
        // 上下端を除いた中央コア帯（高さが小さい場合は 1px 内側）をチップ背景サンプリング帯とする
        let insetY = obsHeight >= 18 ? max(2, Int(round(Double(obsHeight) * 0.18))) : (obsHeight >= 12 ? 1 : 0)
        let bandY0 = min(image.height - 1, max(0, obsRect.minY + insetY))
        let bandY1 = max(bandY0 + 1, min(image.height, obsRect.maxY - insetY))
        guard bandY1 - bandY0 >= 4 else {
            return emptyResult
        }

        let scanWidth = scanMaxX - scanMinX
        var columnColors = [RGBColor?](repeating: nil, count: scanWidth)
        var isChipColumn = [Bool](repeating: false, count: scanWidth)

        for offset in 0..<scanWidth {
            let x = scanMinX + offset
            guard let sample = sampleColumnLocalBackground(
                x: x,
                yRange: bandY0..<bandY1,
                pageBackground: pageBackground,
                isDarkText: isDarkText,
                peakContrast: peakContrast,
                in: image
            ) else {
                continue
            }
            columnColors[offset] = sample.color
            if isCandidateChipColor(
                sample.color,
                dominanceRatio: sample.dominanceRatio,
                pageBackground: pageBackground,
                isDarkText: isDarkText,
                peakContrast: peakContrast
            ) {
                isChipColumn[offset] = true
            }
        }

        // 4. 連続するチップ列から水平チップ区間を構築し、細い縦棒文字による 1〜2px 欠損のみ安全に補間する
        let rawRuns = extractHorizontalChipRuns(
            isChipColumn: isChipColumn,
            columnColors: columnColors,
            scanMinX: scanMinX,
            maxBridgeGap: max(2, obsHeight / 8)
        )
        guard !rawRuns.isEmpty else {
            return emptyResult
        }

        // 5. 各チップ候補について最小幅・色均一性・上下外側でのベース背景復帰（テーブル行全体背景の除外）を検証する
        let minChipWidth = max(4, Int(round(Double(obsHeight) * 0.40)))
        let verifiedRuns = rawRuns.filter { run in
            verifyChipRun(
                run,
                obsRect: obsRect,
                scanMinX: scanMinX,
                columnColors: columnColors,
                isChipColumn: isChipColumn,
                pageBackground: pageBackground,
                isDarkText: isDarkText,
                minChipWidth: minChipWidth,
                in: image
            )
        }
        guard !verifiedRuns.isEmpty else {
            return emptyResult
        }

        // 6. 検証済みチップ水平区間へ含まれる文字インデックス範囲を抽出する
        let ranges = mapRunsToCharacterRanges(
            verifiedRuns,
            chars: chars,
            characterBoundingBoxes: block.characterBoundingBoxes,
            bandYRange: bandY0..<bandY1,
            pageBackground: pageBackground,
            isDarkText: isDarkText,
            peakContrast: peakContrast,
            in: image
        )
        return BlockDetectionResult(ranges: ranges, chipPixelXRuns: verifiedRuns)
    }

    // MARK: - 1. ベース背景・前景極性推定

    /// 観測行の上下外側マージン帯の最頻色から、ページまたはセルのベース背景色を推定する
    /// - Parameter obsRect: 観測行のピクセル矩形
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 推定されたベース背景 RGB 色（サンプル不足時は nil）
    private func estimatePageBackground(
        for obsRect: PixelRect,
        in image: RGBImageBuffer
    ) -> RGBColor? {
        let obsHeight = max(1, obsRect.maxY - obsRect.minY)
        let innerGap = max(3, Int(round(Double(obsHeight) * 0.28)))
        let outerGap = max(innerGap + 3, Int(round(Double(obsHeight) * 0.68)))

        let x0 = max(0, obsRect.minX)
        let x1 = min(image.width, obsRect.maxX)
        guard x1 > x0 else { return nil }

        var samples: [RGBColor] = []

        // 上側マージン帯（画像上端に近い場合は利用可能な上端領域からサンプリング）
        let topBandEnd = max(0, obsRect.minY - innerGap)
        let topBandStart = max(0, obsRect.minY - outerGap)
        if topBandEnd > topBandStart {
            collectHorizontalBandSamples(
                xRange: x0..<x1,
                yRange: topBandStart..<topBandEnd,
                in: image,
                into: &samples
            )
        } else if obsRect.minY >= 2 {
            let fallbackEnd = max(1, obsRect.minY - 1)
            collectHorizontalBandSamples(
                xRange: x0..<x1,
                yRange: 0..<fallbackEnd,
                in: image,
                into: &samples
            )
        }

        // 下側マージン帯（画像下端に近い場合は利用可能な下端領域からサンプリング）
        let bottomBandStart = min(image.height, obsRect.maxY + innerGap)
        let bottomBandEnd = min(image.height, obsRect.maxY + outerGap)
        if bottomBandEnd > bottomBandStart {
            collectHorizontalBandSamples(
                xRange: x0..<x1,
                yRange: bottomBandStart..<bottomBandEnd,
                in: image,
                into: &samples
            )
        } else if obsRect.maxY + 2 <= image.height {
            let fallbackStart = min(image.height - 1, obsRect.maxY + 1)
            collectHorizontalBandSamples(
                xRange: x0..<x1,
                yRange: fallbackStart..<image.height,
                in: image,
                into: &samples
            )
        }

        // 上下帯が極端に少ない場合（縦幅が文字高さギリギリの切り抜き画像）は左右外側も補助参照する
        if samples.count < 16 {
            let sideInner = max(2, obsHeight / 4)
            let sideOuter = max(sideInner + 4, obsHeight / 2)
            let y0 = max(0, obsRect.minY)
            let y1 = min(image.height, obsRect.maxY)
            let leftStart = max(0, obsRect.minX - sideOuter)
            let leftEnd = max(0, obsRect.minX - sideInner)
            if leftEnd > leftStart && y1 > y0 {
                collectHorizontalBandSamples(xRange: leftStart..<leftEnd, yRange: y0..<y1, in: image, into: &samples)
            }
            let rightStart = min(image.width, obsRect.maxX + sideInner)
            let rightEnd = min(image.width, obsRect.maxX + sideOuter)
            if rightEnd > rightStart && y1 > y0 {
                collectHorizontalBandSamples(xRange: rightStart..<rightEnd, yRange: y0..<y1, in: image, into: &samples)
            }
        }

        return dominantColor(from: samples)
    }

    /// 指定矩形領域からピクセル色サンプルを配列へ収集する
    /// - Parameter xRange: X ピクセル範囲
    /// - Parameter yRange: Y ピクセル範囲
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Parameter samples: 収集先の RGBColor 配列
    private func collectHorizontalBandSamples(
        xRange: Range<Int>,
        yRange: Range<Int>,
        in image: RGBImageBuffer,
        into samples: inout [RGBColor]
    ) {
        let width = xRange.count
        let stepX = width > 300 ? max(1, width / 200) : 1
        for y in yRange {
            var x = xRange.lowerBound
            while x < xRange.upperBound {
                samples.append(image.pixel(x: x, y: y))
                x += stepX
            }
        }
    }

    /// ピクセル群から 4 刻み量子化ヒストグラムの最頻バケット平均色を算出する
    /// - Parameter samples: RGBColor サンプル配列
    /// - Returns: 最頻色（サンプルが空の場合は nil）
    private func dominantColor(from samples: [RGBColor]) -> RGBColor? {
        guard !samples.isEmpty else { return nil }

        // 4 刻みで量子化し、別行の文字インクや圧縮ノイズの影響を受けずに純粋な背景色の最頻値を求める
        var buckets: [Int: (count: Int, sumR: Double, sumG: Double, sumB: Double)] = [:]
        for color in samples {
            let qr = Int(color.r) >> 2
            let qg = Int(color.g) >> 2
            let qb = Int(color.b) >> 2
            let key = (qr << 12) | (qg << 6) | qb
            let existing = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (
                existing.count + 1,
                existing.sumR + color.r,
                existing.sumG + color.g,
                existing.sumB + color.b
            )
        }

        guard let best = buckets.values.max(by: { $0.count < $1.count }), best.count > 0 else {
            return nil
        }
        let denom = Double(best.count)
        return RGBColor(r: best.sumR / denom, g: best.sumG / denom, b: best.sumB / denom)
    }

    /// 観測行内の文字極性（背景より暗い文字か明るい文字か）とピークコントラストを推定する
    /// - Parameter obsRect: 観測行のピクセル矩形
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: (暗文字フラグ, ピークコントラスト) のタプル
    private func estimateTextPolarityAndContrast(
        for obsRect: PixelRect,
        pageBackground: RGBColor,
        in image: RGBImageBuffer
    ) -> (isDarkText: Bool, peakContrast: Double) {
        let bgLum = pageBackground.luminance
        let x0 = max(0, obsRect.minX)
        let x1 = min(image.width, obsRect.maxX)
        let y0 = max(0, obsRect.minY)
        let y1 = min(image.height, obsRect.maxY)
        guard x1 > x0, y1 > y0 else {
            return (true, 0.0)
        }

        let stepX = (x1 - x0) > 400 ? max(1, (x1 - x0) / 300) : 1
        var darkerDiffs: [Double] = []
        var lighterDiffs: [Double] = []

        for y in y0..<y1 {
            var x = x0
            while x < x1 {
                let lum = image.pixel(x: x, y: y).luminance
                let delta = lum - bgLum
                if delta < 0 {
                    darkerDiffs.append(-delta)
                } else if delta > 0 {
                    lighterDiffs.append(delta)
                }
                x += stepX
            }
        }

        darkerDiffs.sort()
        lighterDiffs.sort()

        let darkPeak = darkerDiffs.isEmpty ? 0.0 : percentile(sorted: darkerDiffs, p: 0.98)
        let lightPeak = lighterDiffs.isEmpty ? 0.0 : percentile(sorted: lighterDiffs, p: 0.98)

        if darkPeak >= lightPeak {
            return (true, darkPeak)
        }
        return (false, lightPeak)
    }

    // MARK: - 2. 垂直スリット局所背景抽出とチップ判定

    /// 指定 X 列の垂直スリットから文字インクを除いた局所背景の最頻色とその均一占有率を抽出する
    /// - Parameter x: 対象の X ピクセル座標
    /// - Parameter yRange: 垂直方向の走査範囲
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter isDarkText: 文字が背景より暗い場合は true、明るい場合は false
    /// - Parameter peakContrast: 行内の前景ピークコントラスト
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 局所背景の最頻色および非インク画素内での一致占有率（サンプル不足時は nil）
    private func sampleColumnLocalBackground(
        x: Int,
        yRange: Range<Int>,
        pageBackground: RGBColor,
        isDarkText: Bool,
        peakContrast: Double,
        in image: RGBImageBuffer
    ) -> (color: RGBColor, dominanceRatio: Double)? {
        let count = yRange.count
        guard count >= 4 else { return nil }

        let bgLum = pageBackground.luminance
        // 文字ストローク本体（背景から大きく離れた前景画素）を除外して非インク画素群を集める
        let inkCutoff = max(24.0, peakContrast * 0.50)
        var nonInkPixels: [RGBColor] = []
        nonInkPixels.reserveCapacity(count)

        for y in yRange {
            let pixel = image.pixel(x: x, y: y)
            let towardInk = isDarkText ? (bgLum - pixel.luminance) : (pixel.luminance - bgLum)
            if towardInk < inkCutoff {
                nonInkPixels.append(pixel)
            }
        }

        // 縦棒文字などで非インク画素が極端に少ない列は、背景寄り上位 35% でフォールバックする
        if nonInkPixels.count < 2 {
            var allPixels: [RGBColor] = []
            allPixels.reserveCapacity(count)
            for y in yRange {
                allPixels.append(image.pixel(x: x, y: y))
            }
            if isDarkText {
                allPixels.sort { $0.luminance > $1.luminance }
            } else {
                allPixels.sort { $0.luminance < $1.luminance }
            }
            let keep = max(2, Int(ceil(Double(count) * 0.35)))
            nonInkPixels = Array(allPixels.prefix(keep))
        }

        guard let modeColor = dominantColor(from: nonInkPixels) else {
            return nil
        }

        // 最頻色の近傍（距離 <= 10）に集まる均一な塗りつぶし画素の割合を平坦性指標とする
        let matchingCount = nonInkPixels.filter { $0.euclideanDistance(to: modeColor) <= 10.0 }.count
        let dominanceRatio = Double(matchingCount) / Double(nonInkPixels.count)
        return (modeColor, dominanceRatio)
    }

    /// 抽出された列の局所背景色がインラインコードチップの塗りつぶし色として妥当かを判定する
    /// - Parameter color: 列の局所背景最頻色
    /// - Parameter dominanceRatio: 非インク画素内での最頻色一致占有率（0.0〜1.0）
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter isDarkText: 暗文字フラグ
    /// - Parameter peakContrast: 行内の前景ピークコントラスト
    /// - Returns: チップ背景色候補であれば true
    private func isCandidateChipColor(
        _ color: RGBColor,
        dominanceRatio: Double,
        pageBackground: RGBColor,
        isDarkText: Bool,
        peakContrast: Double
    ) -> Bool {
        // 均一な塗りつぶし面が過半数を占めること（文字ストロークやアンチエイリアス境界を除外）
        guard dominanceRatio >= 0.55 else {
            return false
        }

        let maxDiff = color.maxChannelDistance(to: pageBackground)
        let euclid = color.euclideanDistance(to: pageBackground)
        // JPEG/リサイズ微細ノイズを除外しつつ、薄いグレーチップ（例: 255 に対する 240〜247）を確実に捉える
        guard maxDiff >= 7.0, euclid >= 9.0 else {
            return false
        }

        // 前景文字インクそのものではなく背景チップの中間輝度帯にあること
        let lumDelta = color.luminance - pageBackground.luminance
        let signedTowardInk = isDarkText ? -lumDelta : lumDelta
        guard abs(lumDelta) <= peakContrast * 0.55 else {
            return false
        }

        // 輝度方向が文字側（白背景ならやや暗く、黒背景ならやや明るく）または明確な色相・彩度差を持つこと
        let hasChromaDiff = color.chromaDistance(to: pageBackground) >= 10.0
        return signedTowardInk >= 5.0 || hasChromaDiff
    }

    // MARK: - 3. 水平チップ区間の構築と検証

    /// チップ背景列フラグ配列から連続する水平区間を構築し、狭い欠損ギャップを色一致条件付きで補間する
    /// - Parameter isChipColumn: 各スキャン列のチップ判定フラグ配列
    /// - Parameter columnColors: 各スキャン列の局所背景色配列
    /// - Parameter scanMinX: スキャン開始 X 座標
    /// - Parameter maxBridgeGap: 補間を許容する最大ギャップ幅（ピクセル）
    /// - Returns: 抽出された水平チップ区間配列（ピクセル座標 `[minX, maxX)`）
    private func extractHorizontalChipRuns(
        isChipColumn: [Bool],
        columnColors: [RGBColor?],
        scanMinX: Int,
        maxBridgeGap: Int
    ) -> [Range<Int>] {
        var rawRuns: [Range<Int>] = []
        var runStart: Int?

        for i in isChipColumn.indices {
            if isChipColumn[i] {
                if runStart == nil {
                    runStart = i
                }
            } else if let start = runStart {
                rawRuns.append(start..<i)
                runStart = nil
            }
        }
        if let start = runStart {
            rawRuns.append(start..<isChipColumn.count)
        }

        guard !rawRuns.isEmpty else { return [] }

        // 細い縦棒（I, l, | 等）により 1〜2px 途切れた同一チップを色一致確認のうえで再連結する
        var bridged: [Range<Int>] = [rawRuns[0]]
        for run in rawRuns.dropFirst() {
            if let last = bridged.last {
                let gap = run.lowerBound - last.upperBound
                if gap <= maxBridgeGap,
                   let leftColor = representativeColor(in: last, columnColors: columnColors, isChipColumn: isChipColumn),
                   let rightColor = representativeColor(in: run, columnColors: columnColors, isChipColumn: isChipColumn),
                   leftColor.euclideanDistance(to: rightColor) <= 14.0 {
                    bridged[bridged.count - 1] = last.lowerBound..<run.upperBound
                    continue
                }
            }
            bridged.append(run)
        }

        return bridged.map { ($0.lowerBound + scanMinX)..<($0.upperBound + scanMinX) }
    }

    /// 候補チップ区間が独立した背景チップ（ピル）として妥当か（最小幅・色均一性・上下背景復帰）を検証する
    /// - Parameter run: 候補チップの X ピクセル範囲
    /// - Parameter obsRect: 観測行のピクセル矩形
    /// - Parameter scanMinX: スキャン開始 X 座標
    /// - Parameter columnColors: 各スキャン列の局所背景色配列
    /// - Parameter isChipColumn: 各スキャン列のチップ判定フラグ配列
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter isDarkText: 暗文字フラグ
    /// - Parameter minChipWidth: 許容する最小チップ幅（ピクセル）
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 妥当なインラインコードチップであれば true
    private func verifyChipRun(
        _ run: Range<Int>,
        obsRect: PixelRect,
        scanMinX: Int,
        columnColors: [RGBColor?],
        isChipColumn: [Bool],
        pageBackground: RGBColor,
        isDarkText: Bool,
        minChipWidth: Int,
        in image: RGBImageBuffer
    ) -> Bool {
        guard run.count >= minChipWidth else {
            return false
        }

        let localRange = (run.lowerBound - scanMinX)..<(run.upperBound - scanMinX)
        guard let chipColor = representativeColor(
            in: localRange,
            columnColors: columnColors,
            isChipColumn: isChipColumn
        ) else {
            return false
        }

        // チップ内の色が一様であること（グラデーション・写真背景・複数ノイズの誤検出を防ぐ）
        var chipColCount = 0
        var consistentCount = 0
        for idx in localRange where isChipColumn[idx] {
            guard let c = columnColors[idx] else { continue }
            chipColCount += 1
            if c.euclideanDistance(to: chipColor) <= 14.0 {
                consistentCount += 1
            }
        }
        guard chipColCount > 0, Double(consistentCount) / Double(chipColCount) >= 0.70 else {
            return false
        }

        let chipToPageDistance = chipColor.euclideanDistance(to: pageBackground)
        guard chipToPageDistance >= 9.0 else {
            return false
        }

        // 上下外側マージンで背景色がベース背景へ戻っていることを確認し、テーブルセル全体や行全体背景を除外する
        let obsHeight = max(1, obsRect.maxY - obsRect.minY)
        let innerGap = max(3, Int(round(Double(obsHeight) * 0.30)))
        let outerGap = max(innerGap + 3, Int(round(Double(obsHeight) * 0.75)))

        var outerMatchesPage = 0
        var outerMatchesChip = 0
        var checkedSides = 0

        let topEnd = max(0, obsRect.minY - innerGap)
        let topStart = max(0, obsRect.minY - outerGap)
        if topEnd > topStart {
            if let topBg = sampleBandBackgroundColor(
                xRange: run,
                yRange: topStart..<topEnd,
                isDarkText: isDarkText,
                in: image
            ) {
                checkedSides += 1
                let distToPage = topBg.euclideanDistance(to: pageBackground)
                let distToChip = topBg.euclideanDistance(to: chipColor)
                if distToPage <= chipToPageDistance * 0.55 {
                    outerMatchesPage += 1
                } else if distToChip <= chipToPageDistance * 0.45 {
                    outerMatchesChip += 1
                }
            }
        }

        let bottomStart = min(image.height, obsRect.maxY + innerGap)
        let bottomEnd = min(image.height, obsRect.maxY + outerGap)
        if bottomEnd > bottomStart {
            if let bottomBg = sampleBandBackgroundColor(
                xRange: run,
                yRange: bottomStart..<bottomEnd,
                isDarkText: isDarkText,
                in: image
            ) {
                checkedSides += 1
                let distToPage = bottomBg.euclideanDistance(to: pageBackground)
                let distToChip = bottomBg.euclideanDistance(to: chipColor)
                if distToPage <= chipToPageDistance * 0.55 {
                    outerMatchesPage += 1
                } else if distToChip <= chipToPageDistance * 0.45 {
                    outerMatchesChip += 1
                }
            }
        }

        // 上下の外側がチップ色のまま続いている場合は行・セル全体背景とみなして除外する
        if checkedSides > 0 {
            if outerMatchesChip == checkedSides {
                return false
            }
            if outerMatchesPage == 0 {
                return false
            }
        }

        return true
    }

    /// 指定矩形帯から文字インクの影響を抑えた背景色をサンプリングする
    /// - Parameter xRange: X ピクセル範囲
    /// - Parameter yRange: Y ピクセル範囲
    /// - Parameter isDarkText: 暗文字フラグ
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 帯内の背景代表色（サンプルが空の場合は nil）
    private func sampleBandBackgroundColor(
        xRange: Range<Int>,
        yRange: Range<Int>,
        isDarkText: Bool,
        in image: RGBImageBuffer
    ) -> RGBColor? {
        var samples: [RGBColor] = []
        collectHorizontalBandSamples(xRange: xRange, yRange: yRange, in: image, into: &samples)
        guard !samples.isEmpty else { return nil }

        // 別行の文字が一部かかっていても背景側（上位 60%）の最頻色を採用することで安定化する
        if isDarkText {
            samples.sort { $0.luminance > $1.luminance }
        } else {
            samples.sort { $0.luminance < $1.luminance }
        }
        let keepCount = max(1, Int(ceil(Double(samples.count) * 0.60)))
        return dominantColor(from: Array(samples.prefix(keepCount)))
    }

    /// 指定ローカル範囲内のチップ列から代表色（各チャネル中央値）を算出する
    /// - Parameter localRange: スキャン配列内のインデックス範囲
    /// - Parameter columnColors: 各スキャン列の局所背景色配列
    /// - Parameter isChipColumn: 各スキャン列のチップ判定フラグ配列
    /// - Returns: 算出された代表 RGB 色（有効列がない場合は nil）
    private func representativeColor(
        in localRange: Range<Int>,
        columnColors: [RGBColor?],
        isChipColumn: [Bool]
    ) -> RGBColor? {
        var rs: [Double] = []
        var gs: [Double] = []
        var bs: [Double] = []

        for idx in localRange where isChipColumn[idx] {
            guard let color = columnColors[idx] else { continue }
            rs.append(color.r)
            gs.append(color.g)
            bs.append(color.b)
        }
        guard !rs.isEmpty else { return nil }

        rs.sort()
        gs.sort()
        bs.sort()
        let mid = rs.count / 2
        return RGBColor(r: rs[mid], g: gs[mid], b: bs[mid])
    }

    // MARK: - 4. 文字インデックス範囲へのマッピング

    /// 検証済みチップ水平区間群をブロック内の文字インデックス範囲配列へ変換する
    /// - Parameter runs: 検証済みチップ水平区間配列（ピクセル X 範囲）
    /// - Parameter chars: ブロックの文字列配列
    /// - Parameter characterBoundingBoxes: 各文字の Vision バウンディングボックス配列
    /// - Parameter bandYRange: ブロック内の文字本体垂直走査範囲
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter isDarkText: 暗文字フラグ
    /// - Parameter peakContrast: 行内の前景ピークコントラスト
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 正規化・前後空白トリム済みのインラインコード文字インデックス範囲配列
    private func mapRunsToCharacterRanges(
        _ runs: [Range<Int>],
        chars: [Character],
        characterBoundingBoxes: [CGRect?],
        bandYRange: Range<Int>,
        pageBackground: RGBColor,
        isDarkText: Bool,
        peakContrast: Double,
        in image: RGBImageBuffer
    ) -> [Range<Int>] {
        let imageWidth = image.width
        // 各非空白文字について、Vision の粗い文字ボックスと実際のピクセルインク塊から精細な水平範囲を推定する
        let nonWhitespaceIndices = chars.indices.filter { !chars[$0].isWhitespace }
        var refinedCharRanges: [Int: (minX: Double, maxX: Double)] = [:]
        var rawCharRanges: [Int: (minX: Double, maxX: Double)] = [:]
        refinedCharRanges.reserveCapacity(nonWhitespaceIndices.count)
        rawCharRanges.reserveCapacity(nonWhitespaceIndices.count)
        let maxLeftDrift = max(3.0, Double(bandYRange.count) * 0.45)
        var previousAdjacentInkMaxX: Double?
        var lastNonWhitespaceInkMaxX: Double?
        var previousCharIndex: Int?

        for (pos, idx) in nonWhitespaceIndices.enumerated() {
            // 直前に空白を挟んだ場合は連続文字ではないため、左ドリフト探索用の隣接右端は引き継がない
            if let prevIdx = previousCharIndex, idx != prevIdx + 1 {
                previousAdjacentInkMaxX = nil
            }

            guard idx < characterBoundingBoxes.count,
                  let charBox = characterBoundingBoxes[idx] else {
                previousAdjacentInkMaxX = nil
                previousCharIndex = idx
                continue
            }
            let rawMinX = Double(charBox.minX) * Double(imageWidth)
            let rawMaxX = Double(charBox.maxX) * Double(imageWidth)
            guard rawMaxX > rawMinX else {
                previousCharIndex = idx
                continue
            }

            // Vision の文字ボックスは直後の空白や全角括弧余白へ大きく張り出すことがあるため、
            // 次の非空白文字の左端で右端をクリップし、その範囲内の実インク塊から文字の実際の水平範囲を特定する
            var clipMaxX = rawMaxX
            if pos + 1 < nonWhitespaceIndices.count {
                let nextIdx = nonWhitespaceIndices[pos + 1]
                if nextIdx < characterBoundingBoxes.count,
                   let nextBox = characterBoundingBoxes[nextIdx] {
                    let nextMinX = Double(nextBox.minX) * Double(imageWidth)
                    if nextMinX > rawMinX + 2.0 && nextMinX < clipMaxX {
                        clipMaxX = nextMinX
                    }
                }
            }

            rawCharRanges[idx] = (rawMinX, clipMaxX)
            let refined = refineCharacterHorizontalRange(
                rawMinX: rawMinX,
                clipMaxX: clipMaxX,
                previousAdjacentInkMaxX: previousAdjacentInkMaxX,
                lastNonWhitespaceInkMaxX: lastNonWhitespaceInkMaxX,
                maxLeftDrift: maxLeftDrift,
                bandYRange: bandYRange,
                pageBackground: pageBackground,
                isDarkText: isDarkText,
                peakContrast: peakContrast,
                in: image
            )
            refinedCharRanges[idx] = refined
            previousAdjacentInkMaxX = refined.maxX
            lastNonWhitespaceInkMaxX = max(lastNonWhitespaceInkMaxX ?? refined.maxX, refined.maxX)
            previousCharIndex = idx
        }

        var ranges: [Range<Int>] = []

        for run in runs {
            let runMinX = Double(run.lowerBound)
            let runMaxX = Double(run.upperBound)
            var matchedIndices: [Int] = []

            for idx in nonWhitespaceIndices {
                guard let charRange = refinedCharRanges[idx] else {
                    continue
                }
                let charMinX = charRange.minX
                let charMaxX = charRange.maxX
                let charWidth = max(1.0, charMaxX - charMinX)
                let charCenterX = (charMinX + charMaxX) / 2.0

                let overlap = max(0.0, min(charMaxX, runMaxX) - max(charMinX, runMinX))
                let overlapRatio = overlap / charWidth

                // チップ外の全角括弧や句読点・区切り記号を巻き込まないよう、括弧類にはより厳しい内側一致を要求する
                let isBracketLike = Self.isBoundaryBracketCharacter(chars[idx])
                let isInsideRun: Bool
                if isBracketLike {
                    isInsideRun = overlapRatio >= 0.75 && charCenterX >= runMinX + 1.0 && charCenterX <= runMaxX - 1.0
                } else {
                    isInsideRun = overlapRatio >= 0.55 || (charCenterX >= runMinX && charCenterX <= runMaxX && overlapRatio >= 0.45)
                }
                if isInsideRun {
                    matchedIndices.append(idx)
                }
            }

            guard var first = matchedIndices.first, var last = matchedIndices.last else {
                continue
            }

            // 空白を挟まず隣接する識別子文字（例: APP_LOG_LEVEL の先頭 A）が Vision の文字枠ずれで
            // チップ境界からわずかに外れた場合、元ボックスがチップと十分重なっていれば救済してトークン分断を防ぐ
            while first > 0 && Self.isIdentifierTokenCharacter(chars[first - 1]) {
                let candidateIdx = first - 1
                if Self.rawRangeOverlapsChipRun(rawCharRanges[candidateIdx], runMinX: runMinX, runMaxX: runMaxX) {
                    first = candidateIdx
                } else {
                    break
                }
            }
            while last + 1 < chars.count && Self.isIdentifierTokenCharacter(chars[last + 1]) {
                let candidateIdx = last + 1
                if Self.rawRangeOverlapsChipRun(rawCharRanges[candidateIdx], runMinX: runMinX, runMaxX: runMaxX) {
                    last = candidateIdx
                } else {
                    break
                }
            }

            // 同一チップ区間内に含まれる先頭〜末尾文字（チップ内部の空白を含む）を 1 スパンとする
            var lower = first
            var upper = last + 1
            while lower < upper && chars[lower].isWhitespace {
                lower += 1
            }
            while upper > lower && chars[upper - 1].isWhitespace {
                upper -= 1
            }

            // チップ外側の囲み括弧（例: （`readonly`）の閉じ括弧 ））が境界誤差で取り込まれた場合はトリミングする
            (lower, upper) = Self.trimUnmatchedBoundaryBrackets(lower: lower, upper: upper, in: chars)
            while lower < upper && chars[lower].isWhitespace {
                lower += 1
            }
            while upper > lower && chars[upper - 1].isWhitespace {
                upper -= 1
            }

            if lower < upper {
                ranges.append(lower..<upper)
            }
        }

        return RecognizedBlock.normalizeRanges(ranges, textLength: chars.count)
    }

    /// 境界の囲み括弧（全角・半角の丸括弧・角括弧・鉤括弧）かを判定する
    /// - Parameter character: 判定対象の文字
    /// - Returns: 境界括弧文字であれば true
    private static func isBoundaryBracketCharacter(_ character: Character) -> Bool {
        switch character {
        case "(", ")", "（", "）", "[", "]", "【", "】", "「", "」", "『", "』":
            return true
        default:
            return false
        }
    }

    /// 識別子トークンの一部（英数字・アンダースコア）かを判定する
    /// - Parameter character: 判定対象の文字
    /// - Returns: 英数字または `_` であれば true
    private static func isIdentifierTokenCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }

    /// Vision の元文字ボックスがチップ水平区間と有意に重なっているかを判定する
    /// - Parameter rawRange: クリップ済みの元文字ボックス水平範囲
    /// - Parameter runMinX: チップ左端 X 座標
    /// - Parameter runMaxX: チップ右端 X 座標
    /// - Returns: 中心内包または 35% 以上の水平重なりがあれば true
    private static func rawRangeOverlapsChipRun(
        _ rawRange: (minX: Double, maxX: Double)?,
        runMinX: Double,
        runMaxX: Double
    ) -> Bool {
        guard let rawRange else { return false }
        let width = max(1.0, rawRange.maxX - rawRange.minX)
        let center = (rawRange.minX + rawRange.maxX) / 2.0
        let overlap = max(0.0, min(rawRange.maxX, runMaxX) - max(rawRange.minX, runMinX))
        return (overlap / width) >= 0.35 || (center >= runMinX && center <= runMaxX)
    }

    /// スパンの先頭・末尾に孤立して取り込まれた未対応の囲み括弧を安全に除外する
    /// - Parameter lower: スパン開始文字インデックス
    /// - Parameter upper: スパン終了文字インデックス（排他的）
    /// - Parameter chars: ブロックの文字配列
    /// - Returns: 未対応境界括弧を除去した `(lower, upper)` タプル
    private static func trimUnmatchedBoundaryBrackets(
        lower: Int,
        upper: Int,
        in chars: [Character]
    ) -> (Int, Int) {
        let closingToOpening: [Character: Character] = [
            ")": "(",
            "）": "（",
            "]": "[",
            "】": "【",
            "」": "「",
            "』": "『"
        ]
        let openingToClosing: [Character: Character] = [
            "(": ")",
            "（": "）",
            "[": "]",
            "【": "】",
            "「": "」",
            "『": "』"
        ]

        var trimmedLower = lower
        var trimmedUpper = upper
        var changed = true

        while changed && trimmedLower < trimmedUpper {
            changed = false
            let slice = chars[trimmedLower..<trimmedUpper]

            // 末尾が閉じ括弧かつスパン内に対応する開き括弧が不足している場合は外側の囲み括弧とみなして除外する
            let lastChar = chars[trimmedUpper - 1]
            if let opener = closingToOpening[lastChar] {
                let openCount = slice.filter { $0 == opener }.count
                let closeCount = slice.filter { $0 == lastChar }.count
                if closeCount > openCount {
                    trimmedUpper -= 1
                    changed = true
                    continue
                }
            }

            // 先頭が開き括弧かつスパン内に対応する閉じ括弧が不足している場合は外側の囲み括弧とみなして除外する
            let firstChar = chars[trimmedLower]
            if let closer = openingToClosing[firstChar] {
                let openCount = slice.filter { $0 == firstChar }.count
                let closeCount = slice.filter { $0 == closer }.count
                if openCount > closeCount {
                    trimmedLower += 1
                    changed = true
                    continue
                }
            }
        }

        return (trimmedLower, trimmedUpper)
    }

    /// Vision の文字矩形内の実インク列から、右余白や隣接文字のはみ出しを除いた当該文字の実際の水平範囲を推定する
    /// - Parameter rawMinX: Vision 文字矩形の左端ピクセル座標
    /// - Parameter clipMaxX: 次文字の左端等でクリップした右端ピクセル座標
    /// - Parameter previousAdjacentInkMaxX: 空白を挟まず隣接する直前文字の実インク右端座標（存在しない場合は nil）
    /// - Parameter lastNonWhitespaceInkMaxX: 空白の有無を問わず直前の非空白文字の実インク右端座標（存在しない場合は nil）
    /// - Parameter maxLeftDrift: Vision の右ドリフトを補正するため左方向へ遡る最大幅（ピクセル）
    /// - Parameter bandYRange: ブロック内の文字本体垂直走査範囲
    /// - Parameter pageBackground: 推定されたベース背景色
    /// - Parameter isDarkText: 暗文字フラグ
    /// - Parameter peakContrast: 行内の前景ピークコントラスト
    /// - Parameter image: 8-bit RGB 画像バッファ
    /// - Returns: 実インク基準に精細化された (minX, maxX) ピクセル座標タプル
    private func refineCharacterHorizontalRange(
        rawMinX: Double,
        clipMaxX: Double,
        previousAdjacentInkMaxX: Double?,
        lastNonWhitespaceInkMaxX: Double?,
        maxLeftDrift: Double,
        bandYRange: Range<Int>,
        pageBackground: RGBColor,
        isDarkText: Bool,
        peakContrast: Double,
        in image: RGBImageBuffer
    ) -> (minX: Double, maxX: Double) {
        let x0 = max(0, min(image.width - 1, Int(floor(rawMinX))))
        let x1 = max(x0 + 1, min(image.width, Int(ceil(clipMaxX))))
        guard x1 > x0 else {
            return (rawMinX, clipMaxX)
        }

        let inkThreshold = max(24.0, peakContrast * 0.40)
        let bgLum = pageBackground.luminance

        /// 指定 X 範囲内の連続インク列（グリフ塊）をすべて抽出するローカルヘルパー
        /// - Parameter range: 走査する X ピクセル範囲
        /// - Returns: 連続インク列の範囲配列
        func findInkClusters(in range: Range<Int>) -> [Range<Int>] {
            var clusters: [Range<Int>] = []
            var clusterStart: Int?
            for x in range {
                var hasInk = false
                for y in bandYRange {
                    let lum = image.pixel(x: x, y: y).luminance
                    let contrast = isDarkText ? (bgLum - lum) : (lum - bgLum)
                    if contrast >= inkThreshold {
                        hasInk = true
                        break
                    }
                }
                if hasInk {
                    if clusterStart == nil {
                        clusterStart = x
                    }
                } else if let start = clusterStart {
                    clusters.append(start..<x)
                    clusterStart = nil
                }
            }
            if let start = clusterStart {
                clusters.append(start..<range.upperBound)
            }
            return clusters
        }

        // 直前の非空白文字の実インク右端が現在の Vision 矩形左端へはみ出している場合は、その右側を優先して探索する
        let minValidX: Int
        if let lastInkMax = lastNonWhitespaceInkMaxX {
            minValidX = min(x1 - 1, max(x0, Int(floor(lastInkMax))))
        } else {
            minValidX = x0
        }

        let forwardClusters: [Range<Int>]
        if minValidX > x0 {
            let trimmedClusters = findInkClusters(in: minValidX..<x1)
            forwardClusters = trimmedClusters.isEmpty ? findInkClusters(in: x0..<x1) : trimmedClusters
        } else {
            forwardClusters = findInkClusters(in: x0..<x1)
        }

        // 1. 探索開始近傍（+2px 以内）に自分のインクが存在すればそのまま採用する
        if let first = forwardClusters.first, first.lowerBound <= minValidX + 2 {
            return (Double(first.lowerBound), Double(first.upperBound))
        }

        // 2. 左端近傍が空（Vision の右ドリフトにより自分の実インクが直左に残っている）場合は、
        //    隣接する直前文字の実インク右端を越えない範囲で左側の近接インク塊をフォールバック探索する
        if let prevMax = previousAdjacentInkMaxX {
            let leftSearchStart = max(0, Int(floor(max(prevMax + 1.0, rawMinX - maxLeftDrift))))
            let leftSearchEnd = min(image.width, x0 + 1)
            if leftSearchEnd > leftSearchStart {
                let leftClusters = findInkClusters(in: leftSearchStart..<leftSearchEnd)
                if let drifted = leftClusters.first {
                    return (Double(drifted.lowerBound), Double(drifted.upperBound))
                }
            }
        }

        if let first = forwardClusters.first {
            return (Double(first.lowerBound), Double(first.upperBound))
        }
        return (rawMinX, clipMaxX)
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

/// 8-bit 相当の RGB 色と輝度・色差計算を提供する内部構造体
private struct RGBColor {
    /// 赤成分（0〜255）
    let r: Double
    /// 緑成分（0〜255）
    let g: Double
    /// 青成分（0〜255）
    let b: Double

    /// Rec.601 近似による輝度（0〜255）
    /// - Returns: 算出された輝度値
    var luminance: Double {
        0.299 * r + 0.587 * g + 0.114 * b
    }

    /// 別の色との RGB ユークリッド距離を返す
    /// - Parameter other: 比較対象の色
    /// - Returns: RGB 空間でのユークリッド距離
    func euclideanDistance(to other: RGBColor) -> Double {
        let dr = r - other.r
        let dg = g - other.g
        let db = b - other.b
        return sqrt(dr * dr + dg * dg + db * db)
    }

    /// 別の色との RGB 各チャネル差の最大値を返す
    /// - Parameter other: 比較対象の色
    /// - Returns: チャネルごとの絶対差の最大値
    func maxChannelDistance(to other: RGBColor) -> Double {
        max(abs(r - other.r), max(abs(g - other.g), abs(b - other.b)))
    }

    /// 輝度成分を除いた色度差（彩度・色相の違い）の大きさを返す
    /// - Parameter other: 比較対象の色
    /// - Returns: 色度ベクトルのユークリッド距離
    func chromaDistance(to other: RGBColor) -> Double {
        let lum = luminance
        let otherLum = other.luminance
        let dr = (r - lum) - (other.r - otherLum)
        let dg = (g - lum) - (other.g - otherLum)
        let db = (b - lum) - (other.b - otherLum)
        return sqrt(dr * dr + dg * dg + db * db)
    }
}

/// CGImage を白背景合成済みの 8-bit RGBA 配列へ変換して保持する内部画像バッファ
private struct RGBImageBuffer {
    /// 画像の幅（ピクセル）
    let width: Int
    /// 画像の高さ（ピクセル）
    let height: Int
    /// 行優先の 8-bit RGBA バイト配列
    private let pixels: [UInt8]

    /// CGImage から白背景合成済みの 8-bit RGBA バッファを生成する
    /// - Parameter cgImage: 変換元の CGImage
    /// - Returns: 生成に成功した場合は RGBImageBuffer、失敗時は nil
    init?(cgImage: CGImage) {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        var buffer = [UInt8](repeating: 255, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // 透過 PNG の透明領域を白背景へ合成してから描画する
        context.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        self.width = width
        self.height = height
        self.pixels = buffer
    }

    /// 指定座標の RGB 色をクランプ付きで返す
    /// - Parameter x: X ピクセル座標
    /// - Parameter y: Y ピクセル座標
    /// - Returns: 該当ピクセルの RGBColor
    func pixel(x: Int, y: Int) -> RGBColor {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let base = (cy * width + cx) * 4
        return RGBColor(
            r: Double(pixels[base]),
            g: Double(pixels[base + 1]),
            b: Double(pixels[base + 2])
        )
    }
}
