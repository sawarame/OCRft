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

    /// クリップボードから画像（PNG / TIFF / NSImage / 画像ファイル URL）を読み取る
    /// - Returns: 読み取りに成功した場合は ClipboardImagePayload、画像が存在しない場合は nil
    func readImage() -> ClipboardImagePayload? {
        let changeCount = pasteboard.changeCount

        // 1. PNG または TIFF の生データを優先的に取得する
        let directTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("org.webmproject.webp")
        ]
        for type in directTypes {
            if let data = pasteboard.data(forType: type),
               let image = NSImage(data: data) {
                return ClipboardImagePayload(image: image, imageData: data, changeCount: changeCount)
            }
        }

        // 2. NSImage オブジェクトとして読み取り、TIFF 表現を取得する
        if let objects = pasteboard.readObjects(forClasses: [NSImage.self], options: nil),
           let image = objects.first as? NSImage,
           let tiffData = image.tiffRepresentation {
            return ClipboardImagePayload(image: image, imageData: tiffData, changeCount: changeCount)
        }

        // 3. Finder からコピーされた画像ファイル URL に対応する
        let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL] {
            for url in urls {
                if let data = try? Data(contentsOf: url),
                   let image = NSImage(data: data) {
                    return ClipboardImagePayload(image: image, imageData: data, changeCount: changeCount)
                }
            }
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
