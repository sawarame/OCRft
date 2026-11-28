import AppKit
import Foundation

/// クリップボードから取得した画像ペイロードを保持する構造体
struct ClipboardImagePayload {
    /// プレビュー表示用の NSImage
    let image: NSImage
    /// Vision OCR へ渡す元画像データ
    let imageData: Data
    /// 読み取り時点のクリップボード changeCount
    let changeCount: Int
}

/// NSPasteboard.general を通じて画像の読み取りとテキスト書き込みを行うサービス
@MainActor
final class ClipboardService {
    /// 利用対象のペーストボード
    private let pasteboard: NSPasteboard

    /// ClipboardService を初期化する
    /// - Parameter pasteboard: 対象ペーストボード（デフォルトは .general）
    /// - Returns: 初期化された ClipboardService インスタンス
    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// 現在のクリップボード変更カウンタ（changeCount）を返す
    /// - Returns: 現在の changeCount 整数値
    func currentChangeCount() -> Int {
        pasteboard.changeCount
    }

    /// クリップボードに画像データが含まれているかを判定する
    /// - Returns: 画像が含まれている場合は true
    func hasImage() -> Bool {
        readImage() != nil
    }

    /// クリップボードから画像（ローカル画像ファイル URL / PNG / TIFF / JPEG / WebP / NSImage）を読み取る
    /// - Returns: 読み取りに成功した場合は ClipboardImagePayload、画像が存在しない場合は nil
    func readImage() -> ClipboardImagePayload? {
        let changeCount = pasteboard.changeCount

        // 1. Finder 等からコピーされたローカルファイル URL がある場合は実ファイル本体を優先して検証・読み込む
        //    （非画像ファイルのアイコン TIFF 誤読み取りおよび画像ファイルの低解像度アイコン読み込みを防ぐ）
        let localFileURLs = ClipboardImageMonitor.extractLocalFileURLs(from: pasteboard)
        if !localFileURLs.isEmpty {
            for url in localFileURLs where ImageDropPayloadExtractor.isImageFileURL(url) {
                if let data = try? Data(contentsOf: url),
                   let image = NSImage(data: data) {
                    return ClipboardImagePayload(image: image, imageData: data, changeCount: changeCount)
                }
            }
            return nil
        }

        // 2. PNG・TIFF・JPEG・WebP 等の生画像データを優先的に取得する
        let directTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("org.webmproject.webp"),
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("com.compuserve.gif"),
            NSPasteboard.PasteboardType("com.microsoft.bmp")
        ]
        for type in directTypes {
            if let data = pasteboard.data(forType: type),
               !data.isEmpty,
               let image = NSImage(data: data) {
                return ClipboardImagePayload(image: image, imageData: data, changeCount: changeCount)
            }
        }

        // 3. NSImage オブジェクトとして読み取り、TIFF 表現を取得する
        if let objects = pasteboard.readObjects(forClasses: [NSImage.self], options: nil),
           let image = objects.first as? NSImage,
           let tiffData = image.tiffRepresentation {
            return ClipboardImagePayload(image: image, imageData: tiffData, changeCount: changeCount)
        }

        return nil
    }

    /// 生成・編集されたテキストをクリップボードへ書き込む
    /// - Parameter text: クリップボードへコピーする文字列
    func writeText(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
