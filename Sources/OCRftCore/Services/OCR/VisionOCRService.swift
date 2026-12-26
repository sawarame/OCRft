import CoreGraphics
import Dispatch
import Foundation
import ImageIO
import os
import Vision

/// Vision OCR 処理で発生するエラーを表す列挙型
public enum VisionOCRError: Error, LocalizedError, Sendable, Equatable {
    /// 画像データのデコードに失敗した場合のエラー
    case invalidImage
    /// Vision テキスト認識リクエストの実行に失敗した場合のエラー
    case recognitionFailed(String)

    /// ユーザー向けの日本語エラーメッセージ
    /// - Returns: ローカライズされたエラー説明文
    public var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "画像を読み込めませんでした。対応形式（PNG / JPEG / TIFF / WebP 等）の画像を指定してください。"
        case .recognitionFailed(let reason):
            return "文字認識に失敗しました: \(reason)"
        }
    }
}

/// Apple 純正 Vision フレームワークを用いてオフライン文字認識を行うサービス
public struct VisionOCRService: Sendable {
    /// アプリが対応する全 5 ロケール向けの標準認識言語コード一覧
    public static let allSupportedRecognitionLanguages: [String] = [
        "ja-JP",
        "en-US",
        "zh-Hans",
        "zh-Hant",
        "ko-KR"
    ]

    /// 認識対象言語の優先リスト
    public let recognitionLanguages: [String]
    /// 言語補正を有効にするかどうか
    public let usesLanguageCorrection: Bool

    /// VisionOCRService を初期化する
    /// - Parameter recognitionLanguages: 認識言語コード配列（デフォルトは日本語・英語）
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効（デフォルトは true）
    /// - Returns: 初期化された VisionOCRService インスタンス
    public init(
        recognitionLanguages: [String] = ["ja-JP", "en-US"],
        usesLanguageCorrection: Bool = true
    ) {
        self.recognitionLanguages = recognitionLanguages
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    /// 呼び出し時に指定された上書き認識言語リストを考慮し、実際に使用する認識言語配列を返す
    /// - Parameter overrideLanguages: 呼び出しごとの認識言語リスト（nil または空配列の場合は既定値を使用）
    /// - Returns: Vision リクエストへ渡す認識言語コード配列
    public func effectiveRecognitionLanguages(override overrideLanguages: [String]?) -> [String] {
        if let overrideLanguages, !overrideLanguages.isEmpty {
            return overrideLanguages
        }
        return recognitionLanguages
    }

    /// Vision 座標系（左下原点・正規化 0.0〜1.0）の矩形を左上原点（正規化 0.0〜1.0）へ変換する
    /// - Parameter visionRect: VNRecognizeTextObservation が返す左下原点の正規化 CGRect
    /// - Returns: 左上原点に変換・クランプされた正規化 CGRect
    public static func convertVisionBoundingBoxToTopLeft(_ visionRect: CGRect) -> CGRect {
        let clampedX = min(max(visionRect.origin.x, 0.0), 1.0)
        let rawTopY = 1.0 - visionRect.origin.y - visionRect.size.height
        let clampedY = min(max(rawTopY, 0.0), 1.0)
        let clampedWidth = min(max(visionRect.size.width, 0.0), 1.0 - clampedX)
        let clampedHeight = min(max(visionRect.size.height, 0.0), 1.0 - clampedY)
        return CGRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
    }

    /// Vision フレームワークの並列競合および Swift 協調スレッドプールのブロッキングを防ぐための専用直列キュー
    private static let recognitionQueue = DispatchQueue(
        label: "com.sawarame.OCRft.visionOCR",
        qos: .userInitiated
    )

    /// 画像バイナリデータから文字認識を実行し、左上原点正規化済みのブロック配列を返す
    /// - Parameter imageData: PNG / JPEG / TIFF / WebP 等の画像バイナリデータ
    /// - Parameter overrideLanguages: 今回の認識で使用する優先言語リスト（省略時はインスタンス既定値を使用）
    /// - Returns: 認識された RecognizedBlock の配列
    public func recognizeText(
        from imageData: Data,
        recognitionLanguages overrideLanguages: [String]? = nil
    ) async throws -> [RecognizedBlock] {
        // 画像として妥当かを ImageIO で事前検証し、EXIF オリエンテーション反映済みの CGImage を生成する
        guard let cgImage = Self.decodeOrientedCGImage(from: imageData) else {
            throw VisionOCRError.invalidImage
        }

        let languages = effectiveRecognitionLanguages(override: overrideLanguages)
        return try await Self.enqueueRecognition(
            on: cgImage,
            recognitionLanguages: languages,
            usesLanguageCorrection: usesLanguageCorrection
        )
    }

    /// CGImage から文字認識を実行し、左上原点正規化済みのブロック配列を返す
    /// - Parameter cgImage: 認識対象の CGImage
    /// - Parameter overrideLanguages: 今回の認識で使用する優先言語リスト（省略時はインスタンス既定値を使用）
    /// - Returns: 認識された RecognizedBlock の配列
    public func recognizeText(
        in cgImage: CGImage,
        recognitionLanguages overrideLanguages: [String]? = nil
    ) async throws -> [RecognizedBlock] {
        let languages = effectiveRecognitionLanguages(override: overrideLanguages)
        return try await Self.enqueueRecognition(
            on: cgImage,
            recognitionLanguages: languages,
            usesLanguageCorrection: usesLanguageCorrection
        )
    }

    /// 専用の直列ディスパッチキュー上で Vision 文字認識を実行し、並列実行時のデッドロックと協調スレッドプール枯渇を防ぐ内部ヘルパー
    /// - Parameter cgImage: 認識およびピクセル解析対象の正立済み CGImage
    /// - Parameter recognitionLanguages: 認識言語コード配列
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効
    /// - Returns: 認識された RecognizedBlock の配列
    private static func enqueueRecognition(
        on cgImage: CGImage,
        recognitionLanguages: [String],
        usesLanguageCorrection: Bool
    ) async throws -> [RecognizedBlock] {
        try Task.checkCancellation()

        let sendableImage = UncheckedSendableImage(image: cgImage)
        // キュー待機中に親 Task がキャンセルされたかを安全に伝搬するためのロック保護フラグ
        let cancelledFlag = OSAllocatedUnfairLock(initialState: false)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                recognitionQueue.async {
                    if cancelledFlag.withLock({ $0 }) {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        let blocks = try Self.performRecognition(
                            on: sendableImage.image,
                            recognitionLanguages: recognitionLanguages,
                            usesLanguageCorrection: usesLanguageCorrection
                        )
                        continuation.resume(returning: blocks)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelledFlag.withLock { $0 = true }
        }
    }

    /// 正立済み CGImage に対して VNRecognizeTextRequest とオフライン太字判定を同期実行する内部ヘルパー
    /// - Parameter cgImage: 認識およびピクセル解析対象の正立済み CGImage
    /// - Parameter recognitionLanguages: 認識言語コード配列
    /// - Parameter usesLanguageCorrection: 言語補正の有効/無効
    /// - Returns: 太字スパン情報を含む RecognizedBlock の配列
    private static func performRecognition(
        on cgImage: CGImage,
        recognitionLanguages: [String],
        usesLanguageCorrection: Bool
    ) throws -> [RecognizedBlock] {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = recognitionLanguages
        request.usesLanguageCorrection = usesLanguageCorrection

        do {
            try handler.perform([request])
        } catch {
            throw VisionOCRError.recognitionFailed(error.localizedDescription)
        }

        guard let observations = request.results else {
            return []
        }

        // 有効な観測結果のみを抽出する
        var validEntries: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)] = []
        validEntries.reserveCapacity(observations.count)

        for observation in observations {
            guard let topCandidate = observation.topCandidates(1).first else {
                continue
            }
            let trimmed = topCandidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            validEntries.append((
                candidate: topCandidate,
                observationBox: observation.boundingBox,
                trimmedText: trimmed
            ))
        }

        guard !validEntries.isEmpty else {
            return []
        }

        // 同一行上で大きく重なり合う重複観測（例: 行全体ブロックと末尾部分重複ブロック）を事前に抑止する
        let deduplicatedEntries = deduplicateOverlappingEntries(validEntries)

        // 入力画像の背景チップ特徴から各ブロックのインラインコード範囲およびチップ水平ピクセル区間をオフライン判定する
        let inlineCodeDetector = InlineCodeDetector()
        let detectedInlineCodeDetails = inlineCodeDetector.detectInlineCodeDetails(
            in: cgImage,
            observations: deduplicatedEntries
        )
        let detectedInlineCodeRanges = detectedInlineCodeDetails.map(\.ranges)
        let detectedChipPixelXRuns = detectedInlineCodeDetails.map(\.chipPixelXRuns)

        // インラインコード文字範囲および背景チップピクセル区間を除外したうえで、各ブロックの太字範囲をオフライン判定する
        let boldDetector = BoldTextDetector()
        let detectedBoldRanges = boldDetector.detectBoldRanges(
            in: cgImage,
            observations: deduplicatedEntries,
            excludedRanges: detectedInlineCodeRanges,
            excludedPixelXRuns: detectedChipPixelXRuns
        )

        return deduplicatedEntries.enumerated().map { index, entry in
            let normalizedBox = convertVisionBoundingBoxToTopLeft(entry.observationBox)
            let boldRanges = index < detectedBoldRanges.count ? detectedBoldRanges[index] : []
            let inlineCodeRanges = index < detectedInlineCodeRanges.count ? detectedInlineCodeRanges[index] : []
            return RecognizedBlock(
                text: entry.trimmedText,
                boundingBox: normalizedBox,
                estimatedFontHeight: normalizedBox.height,
                confidence: entry.candidate.confidence,
                boldRanges: boldRanges,
                inlineCodeRanges: inlineCodeRanges
            )
        }
    }

    /// 同一行帯で垂直・水平方向に大きく重複する観測エントリを検出し、狭い側または低優先度の重複エントリを除外する
    /// - Parameter entries: Vision から取得した有効な観測エントリ配列
    /// - Returns: 重複観測を除外した観測エントリ配列
    private static func deduplicateOverlappingEntries(
        _ entries: [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)]
    ) -> [(candidate: VNRecognizedText, observationBox: CGRect, trimmedText: String)] {
        guard entries.count >= 2 else {
            return entries
        }

        let boxes = entries.map { convertVisionBoundingBoxToTopLeft($0.observationBox) }
        var isDropped = Array(repeating: false, count: entries.count)

        for i in 0..<entries.count {
            if isDropped[i] { continue }
            for j in (i + 1)..<entries.count {
                if isDropped[j] { continue }
                let boxA = boxes[i]
                let boxB = boxes[j]
                guard isSignificantlyOverlapping(boxA, boxB) else {
                    continue
                }

                // 広い領域をカバーするブロックを優先し、同等幅なら文字数・信頼度の高い方を残す
                if shouldPreferFirst(
                    boxA: boxA,
                    textCountA: entries[i].trimmedText.count,
                    confidenceA: entries[i].candidate.confidence,
                    boxB: boxB,
                    textCountB: entries[j].trimmedText.count,
                    confidenceB: entries[j].candidate.confidence
                ) {
                    isDropped[j] = true
                } else {
                    isDropped[i] = true
                    break
                }
            }
        }

        return entries.enumerated().compactMap { index, entry in
            isDropped[index] ? nil : entry
        }
    }

    /// 2 つのバウンディングボックスが同一行上で重複観測とみなせるほど大きく重なっているかを判定する
    /// - Parameter boxA: 比較対象 1 つ目の正規化矩形
    /// - Parameter boxB: 比較対象 2 つ目の正規化矩形
    /// - Returns: 垂直重なり 50% 以上かつ水平包含 70% 以上であれば true
    internal static func isSignificantlyOverlapping(_ boxA: CGRect, _ boxB: CGRect) -> Bool {
        let minHeight = min(boxA.height, boxB.height)
        let minWidth = min(boxA.width, boxB.width)
        guard minHeight > 0.0001, minWidth > 0.0001 else {
            return false
        }

        let verticalOverlap = min(boxA.maxY, boxB.maxY) - max(boxA.minY, boxB.minY)
        guard verticalOverlap / minHeight >= 0.50 else {
            return false
        }

        let horizontalOverlap = min(boxA.maxX, boxB.maxX) - max(boxA.minX, boxB.minX)
        return (horizontalOverlap / minWidth) >= 0.70
    }

    /// 重複する 2 つの観測のうち、1 つ目を優先して残すべきかを判定する
    /// - Parameter boxA: 1 つ目の正規化矩形
    /// - Parameter textCountA: 1 つ目のテキスト文字数
    /// - Parameter confidenceA: 1 つ目の認識信頼度
    /// - Parameter boxB: 2 つ目の正規化矩形
    /// - Parameter textCountB: 2 つ目のテキスト文字数
    /// - Parameter confidenceB: 2 つ目の認識信頼度
    /// - Returns: 1 つ目を残すべき場合は true、2 つ目を残すべき場合は false
    internal static func shouldPreferFirst(
        boxA: CGRect,
        textCountA: Int,
        confidenceA: Float,
        boxB: CGRect,
        textCountB: Int,
        confidenceB: Float
    ) -> Bool {
        if boxA.width >= boxB.width * 1.15 {
            return true
        }
        if boxB.width >= boxA.width * 1.15 {
            return false
        }
        if textCountA != textCountB {
            return textCountA > textCountB
        }
        if abs(confidenceA - confidenceB) > 0.001 {
            return confidenceA > confidenceB
        }
        return boxA.width >= boxB.width
    }

    /// 画像バイナリデータから EXIF オリエンテーションを適用した正立 CGImage をデコードする
    /// - Parameter imageData: PNG / JPEG / TIFF / WebP 等の画像バイナリデータ
    /// - Returns: デコードおよび正立化に成功した CGImage（不正データの場合は nil）
    private static func decodeOrientedCGImage(from imageData: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let baseImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        // EXIF オリエンテーションが未指定または通常（.up）であればコピーせずそのまま返す
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = (properties?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        guard let orientation = CGImagePropertyOrientation(rawValue: rawOrientation),
              orientation != .up else {
            return baseImage
        }

        return applyOrientation(orientation, to: baseImage) ?? baseImage
    }

    /// CGImage に EXIF オリエンテーション変換を適用して正立画像を生成する
    /// - Parameter orientation: 適用する CGImagePropertyOrientation
    /// - Parameter image: 変換元の CGImage
    /// - Returns: 正立化された CGImage（コンテキスト生成失敗時は nil）
    private static func applyOrientation(
        _ orientation: CGImagePropertyOrientation,
        to image: CGImage
    ) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let swapsDimensions = orientation == .left || orientation == .leftMirrored
            || orientation == .right || orientation == .rightMirrored
        let targetWidth = Int(swapsDimensions ? height : width)
        let targetHeight = Int(swapsDimensions ? width : height)
        guard targetWidth > 0, targetHeight > 0 else { return nil }

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        var transform = CGAffineTransform.identity
        switch orientation {
        case .up:
            break
        case .upMirrored:
            transform = transform.translatedBy(x: width, y: 0).scaledBy(x: -1, y: 1)
        case .down:
            transform = transform.translatedBy(x: width, y: height).rotated(by: .pi)
        case .downMirrored:
            transform = transform.translatedBy(x: 0, y: height).scaledBy(x: 1, y: -1)
        case .leftMirrored:
            transform = transform.translatedBy(x: height, y: width).scaledBy(x: -1, y: 1).rotated(by: -.pi / 2)
        case .left:
            transform = transform.translatedBy(x: 0, y: width).rotated(by: -.pi / 2)
        case .rightMirrored:
            transform = transform.scaledBy(x: -1, y: 1).rotated(by: .pi / 2)
        case .right:
            transform = transform.translatedBy(x: height, y: 0).rotated(by: .pi / 2)
        }

        context.concatenate(transform)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// Swift 6 の Sendable 制約下で不変オブジェクトである CGImage を安全に受け渡す内部ラッパー
private struct UncheckedSendableImage: @unchecked Sendable {
    /// ラップ対象の CGImage
    let image: CGImage
}
