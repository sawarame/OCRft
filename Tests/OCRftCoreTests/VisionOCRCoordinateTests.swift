import CoreGraphics
import Foundation
import Testing
@testable import OCRftCore

/// VisionOCRService の座標変換ロジックおよびエラーハンドリングを検証するテストスイート
@Suite("VisionOCRService 座標変換とエラー検証")
struct VisionOCRCoordinateTests {

    /// 左下原点（Vision 座標系）が左上原点（正規化 0.0〜1.0）へ正しく変換されることを検証する
    @Test("Vision 左下原点から左上原点への座標変換")
    func convertBottomLeftToTopLeft() {
        // Vision で上部にある矩形（y = 0.8, height = 0.1）は左上原点では y = 0.1 になる
        let visionTopRect = CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.1)
        let convertedTop = VisionOCRService.convertVisionBoundingBoxToTopLeft(visionTopRect)

        #expect(abs(convertedTop.origin.x - 0.1) < 0.0001)
        #expect(abs(convertedTop.origin.y - 0.1) < 0.0001)
        #expect(abs(convertedTop.size.width - 0.5) < 0.0001)
        #expect(abs(convertedTop.size.height - 0.1) < 0.0001)

        // Vision で最下部にある矩形（y = 0.0, height = 0.15）は左上原点では y = 0.85 になる
        let visionBottomRect = CGRect(x: 0.2, y: 0.0, width: 0.4, height: 0.15)
        let convertedBottom = VisionOCRService.convertVisionBoundingBoxToTopLeft(visionBottomRect)

        #expect(abs(convertedBottom.origin.y - 0.85) < 0.0001)
        #expect(abs(convertedBottom.size.height - 0.15) < 0.0001)
    }

    /// 範囲外の座標値が 0.0〜1.0 の範囲に安全にクランプされることを検証する
    @Test("境界外座標のクランプ処理")
    func clampOutOfBoundsCoordinates() {
        let outOfBounds = CGRect(x: -0.05, y: 0.95, width: 1.2, height: 0.2)
        let converted = VisionOCRService.convertVisionBoundingBoxToTopLeft(outOfBounds)

        #expect(converted.origin.x >= 0.0 && converted.origin.x <= 1.0)
        #expect(converted.origin.y >= 0.0 && converted.origin.y <= 1.0)
        #expect(converted.maxX <= 1.0001)
        #expect(converted.maxY <= 1.0001)
    }

    /// 不正な画像バイナリを渡した場合に invalidImage エラーが送出されることを検証する
    @Test("不正な画像データに対する invalidImage エラー")
    func invalidImageDataThrowsError() async {
        let service = VisionOCRService()
        let corruptedData = Data("not-an-image".utf8)

        await #expect(throws: VisionOCRError.invalidImage) {
            _ = try await service.recognizeText(from: corruptedData)
        }
    }

    /// 認識言語の上書き指定・空配列フォールバック・全 5 ロケール標準リストを検証する
    @Test("認識言語の上書き解決と既定値フォールバック")
    func effectiveRecognitionLanguagesOverrideAndFallback() {
        let service = VisionOCRService(recognitionLanguages: ["ja-JP", "en-US"])

        // 上書きなし・空配列ではインスタンス既定値が返ること
        #expect(service.effectiveRecognitionLanguages(override: nil) == ["ja-JP", "en-US"])
        #expect(service.effectiveRecognitionLanguages(override: []) == ["ja-JP", "en-US"])

        // 上書き指定がある場合は指定順序がそのまま採用されること
        let koreanPriority = ["ko-KR", "en-US", "ja-JP", "zh-Hans", "zh-Hant"]
        #expect(service.effectiveRecognitionLanguages(override: koreanPriority) == koreanPriority)

        // 全対応言語リストに日・英・簡体字・繁体字・韓国語が含まれること
        #expect(
            Set(VisionOCRService.allSupportedRecognitionLanguages)
                == Set(["ja-JP", "en-US", "zh-Hans", "zh-Hant", "ko-KR"])
        )
    }
}
