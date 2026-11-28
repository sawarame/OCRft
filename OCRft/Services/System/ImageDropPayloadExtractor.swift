import AppKit
import Foundation
import os
import UniformTypeIdentifiers

/// ドロップされた画像の抽出・受信時に発生する構造化エラー種別
enum DropImageError: Sendable, Equatable {
    /// ドロップされたアイテムに読み込める画像が含まれていない
    case noReadableImage
    /// 非画像ファイル等で画像を読み込めなかった（ファイル名）
    case unreadableFile(String)
    /// ファイルプロミス受信時の一時ディレクトリ作成に失敗した（理由）
    case tempDirectoryCreationFailed(String)
    /// ファイルプロミスからの画像受信に失敗した（理由）
    case receiveFailed(String)

    /// 指定した言語マネージャを用いてローカライズ済みエラーメッセージを生成する
    /// - Parameter languageManager: ローカライズに使用する言語マネージャ
    /// - Returns: 現在言語のエラー説明文字列
    @MainActor
    func localizedMessage(using languageManager: AppLanguageManager) -> String {
        switch self {
        case .noReadableImage:
            return languageManager.localizedString("error.drop_no_readable_image")
        case .unreadableFile(let fileName):
            return languageManager.localizedString("error.image_load_failed", fileName)
        case .tempDirectoryCreationFailed(let reason):
            return languageManager.localizedString("error.drop_temp_dir_failed", reason)
        case .receiveFailed(let reason):
            return languageManager.localizedString("error.drop_receive_failed", reason)
        }
    }
}

/// ドロップ操作から抽出された画像ソースを表す列挙型
enum DroppedImageSource: Sendable {
    /// ローカルの画像ファイル URL（ユーザー所有の通常ファイル）
    case fileURL(URL)
    /// ファイルプロミス受信で一時ディレクトリへ保存された画像ファイル URL（読み込み後に削除対象）
    case temporaryFileURL(URL)
    /// メモリ上に展開された画像バイナリデータ
    case data(Data)
    /// 読み込めない画像または非対応データだった場合の構造化エラー
    case unsupportedError(DropImageError)
    /// 読み込めない画像または非対応データだった場合のカスタムエラーメッセージ
    case unsupported(String)
}

/// ドラッグペーストボード・NSItemProvider から対応画像を判定および抽出する共通ユーティリティ
enum ImageDropPayloadExtractor {
    /// ファイルプロミスの非同期受信に使用する専用オペレーションキュー
    private static let filePromiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.sawarame.OCRft.filePromiseQueue"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// ファイルプロミスのコンテンツ型を格納する標準ペーストボードタイプ
    private static let promisedFileContentType = NSPasteboard.PasteboardType(
        "com.apple.pasteboard.promised-file-content-type"
    )

    /// 優先順にチェックする画像バイナリ系 UTType 一覧
    static let prioritizedImageTypes: [UTType] = [
        .png,
        .jpeg,
        .tiff,
        .webP,
        .heic,
        .gif,
        .bmp,
        .image
    ]

    /// SwiftUI の onDrop で受け付ける UTType 一覧
    static let supportedDropUTTypes: [UTType] = [
        .fileURL,
        .image,
        .png,
        .jpeg,
        .tiff,
        .webP,
        .heic,
        .gif,
        .bmp
    ]

    /// AppKit の registerForDraggedTypes に登録するペーストボードタイプ一覧
    /// - Returns: ファイルプロミス・ファイル URL・各種画像型を含む配列
    static func supportedDraggedPasteboardTypes() -> [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        }
        types.append(.fileURL)
        types.append(.png)
        types.append(.tiff)
        types.append(contentsOf: prioritizedImageTypes.map { NSPasteboard.PasteboardType($0.identifier) })
        types.append(promisedFileContentType)
        return types
    }

    /// 指定された UTI 文字列が画像型（UTType.image に適合）かどうかを判定する
    /// - Parameter identifier: 判定対象の UTI 文字列
    /// - Returns: UTType.image に適合する場合は true
    static func isImageTypeIdentifier(_ identifier: String) -> Bool {
        guard let utType = UTType(identifier) else { return false }
        return utType.conforms(to: .image)
    }

    /// 指定された URL がローカルの画像ファイル（ディレクトリ・非画像・リモート URL を除外）かどうかを判定する
    /// - Parameter url: 判定対象の URL
    /// - Returns: 画像ファイルを表すローカル URL であれば true
    static func isImageFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }

        // Finder の file reference URL（file:///.file/id=...）でも実パスを解決できるように標準化する
        let resolvedURL = url.standardizedFileURL

        if let values = try? resolvedURL.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey]) {
            if values.isDirectory == true {
                return false
            }
            if let contentType = values.contentType {
                return contentType.conforms(to: .image)
            }
        }

        // ディレクトリパス形式や拡張子なしファイルは画像ではないものとして除外する
        if resolvedURL.hasDirectoryPath {
            return false
        }

        let ext = resolvedURL.pathExtension
        guard !ext.isEmpty, let inferredType = UTType(filenameExtension: ext) else {
            return false
        }
        return inferredType.conforms(to: .image)
    }

    /// ドラッグ中のペーストボードにドロップ対象となる画像（バイナリ／ローカル画像 URL／画像ファイルプロミス）が含まれるかを判定する
    /// - Parameter pasteboard: 検査対象の NSPasteboard
    /// - Returns: 対応画像が 1 つ以上含まれている場合は true
    static func containsSupportedImage(in pasteboard: NSPasteboard) -> Bool {
        let items = pasteboard.pasteboardItems ?? []

        // 1. ペーストボードアイテムごとの型（画像バイナリ・プロミスコンテンツ型・ファイル URL）を確認する
        for item in items {
            for type in item.types {
                if isImageTypeIdentifier(type.rawValue) {
                    return true
                }
            }

            if let promisedUTI = item.string(forType: promisedFileContentType),
               isImageTypeIdentifier(promisedUTI) {
                return true
            }

            if let urlString = item.string(forType: .fileURL),
               let url = URL(string: urlString),
               isImageFileURL(url) {
                return true
            }
        }

        // 2. ローカルファイル URL オブジェクトとして読み取れる画像ファイルを確認する
        if firstImageFileURL(in: pasteboard) != nil {
            return true
        }

        // 3. ブラウザ等からの NSFilePromiseReceiver に画像型が含まれるか確認する
        if firstImageFilePromiseReceiver(in: pasteboard) != nil {
            return true
        }

        return false
    }

    /// ペーストボードから先頭の対応画像（ローカル画像 URL → 画像ファイルプロミス → 画像バイナリ）を抽出する
    /// - Parameter pasteboard: ドロップされた NSPasteboard
    /// - Parameter completion: 抽出結果をメインアクター上で受け取るコールバック
    /// - Returns: 有効な抽出処理を開始できた場合は true、非対応データのみだった場合は false
    @discardableResult
    static func extractFirstImage(
        from pasteboard: NSPasteboard,
        completion: @escaping @MainActor (DroppedImageSource) -> Void
    ) -> Bool {
        // 1. ローカル画像ファイル URL を優先する（複数時は先頭の対応画像 1 枚）
        if let imageURL = firstImageFileURL(in: pasteboard) {
            Task { @MainActor in
                completion(.fileURL(imageURL))
            }
            return true
        }

        // 2. ブラウザからのドラッグ等で渡される画像ファイルプロミスを受信する
        if let promiseReceiver = firstImageFilePromiseReceiver(in: pasteboard) {
            receiveFilePromise(promiseReceiver, completion: completion)
            return true
        }

        // 3. 画像バイナリデータを優先型順または UTType.image 適合型から取得する
        if let imageData = firstImageBinaryData(in: pasteboard) {
            Task { @MainActor in
                completion(.data(imageData))
            }
            return true
        }

        Task { @MainActor in
            completion(.unsupportedError(.noReadableImage))
        }
        return false
    }

    /// SwiftUI の onDrop から渡された NSItemProvider 配列より先頭の対応画像を読み込む
    /// - Parameter providers: ドロップされた NSItemProvider 配列
    /// - Parameter completion: 抽出結果をメインアクター上で受け取るコールバック
    /// - Returns: 読み込み処理を受け付けた場合は true
    @MainActor
    @discardableResult
    static func loadFirstImage(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor (DroppedImageSource) -> Void
    ) -> Bool {
        let candidateProviders = providers.filter { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || firstMatchingImageTypeIdentifier(in: provider) != nil
        }
        guard !candidateProviders.isEmpty else { return false }

        // メインアクター上で先頭から順に非同期読み込みを進め、非画像ファイル URL の場合は次のプロバイダへ進む
        Task { @MainActor in
            var fallbackNonImageURL: URL?

            for provider in candidateProviders {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    let resolvedURL = await loadFileURL(from: provider)
                    if let url = resolvedURL, isImageFileURL(url) {
                        completion(.fileURL(url))
                        return
                    }
                    if fallbackNonImageURL == nil {
                        fallbackNonImageURL = resolvedURL
                    }
                }

                if let matchingTypeId = firstMatchingImageTypeIdentifier(in: provider),
                   let data = await loadData(from: provider, typeIdentifier: matchingTypeId) {
                    completion(.data(data))
                    return
                }
            }

            if let fallbackNonImageURL {
                completion(.unsupportedError(.unreadableFile(fallbackNonImageURL.lastPathComponent)))
            } else {
                completion(.unsupportedError(.noReadableImage))
            }
        }
        return true
    }

    /// ペーストボード内のローカルファイル URL から先頭の画像ファイル URL を返す
    /// - Parameter pasteboard: 検索対象の NSPasteboard
    /// - Returns: 最初に見つかったローカル画像ファイル URL（なければ nil）
    static func firstImageFileURL(in pasteboard: NSPasteboard) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] {
            for url in urls where isImageFileURL(url) {
                return url.standardizedFileURL
            }
        }

        // readObjects で取得できないケース向けに pasteboardItems からも確認する
        for item in pasteboard.pasteboardItems ?? [] {
            if let urlString = item.string(forType: .fileURL),
               let url = URL(string: urlString),
               isImageFileURL(url) {
                return url.standardizedFileURL
            }
        }

        return nil
    }

    /// ペーストボードから画像型を宣言している先頭の NSFilePromiseReceiver を返す
    /// - Parameter pasteboard: 検索対象の NSPasteboard
    /// - Returns: 画像型を含む先頭の NSFilePromiseReceiver（なければ nil）
    private static func firstImageFilePromiseReceiver(in pasteboard: NSPasteboard) -> NSFilePromiseReceiver? {
        guard let receivers = pasteboard.readObjects(
            forClasses: [NSFilePromiseReceiver.self],
            options: nil
        ) as? [NSFilePromiseReceiver] else {
            return nil
        }

        for receiver in receivers {
            if receiver.fileTypes.contains(where: { isImageTypeIdentifier($0) }) {
                return receiver
            }
        }
        return nil
    }

    /// ペーストボードから先頭の画像バイナリデータを抽出する
    /// - Parameter pasteboard: 検索対象の NSPasteboard
    /// - Returns: 抽出された画像データ（なければ nil）
    private static func firstImageBinaryData(in pasteboard: NSPasteboard) -> Data? {
        let items = pasteboard.pasteboardItems ?? []

        // 優先画像型（PNG / JPEG / TIFF / WebP / HEIC / GIF / BMP）を順に探索する
        for item in items {
            for utType in prioritizedImageTypes {
                let pbType = NSPasteboard.PasteboardType(utType.identifier)
                if let data = item.data(forType: pbType), !data.isEmpty {
                    return data
                }
            }
            // 上記以外の UTType.image 適合型も拾う
            for type in item.types where isImageTypeIdentifier(type.rawValue) {
                if let data = item.data(forType: type), !data.isEmpty {
                    return data
                }
            }
        }

        // NSImage オブジェクトとして保持されている場合は TIFF 表現へ変換して返す
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let firstImage = images.first,
           let tiffData = firstImage.tiffRepresentation {
            return tiffData
        }

        return nil
    }

    /// NSFilePromiseReceiver を一時ディレクトリへ非同期受信し、先頭の画像ファイル URL を通知する
    /// - Parameter receiver: 受信対象の NSFilePromiseReceiver
    /// - Parameter completion: 受信結果をメインアクター上で受け取るコールバック
    private static func receiveFilePromise(
        _ receiver: NSFilePromiseReceiver,
        completion: @escaping @MainActor (DroppedImageSource) -> Void
    ) {
        let destinationDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRftDropPromises", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            try FileManager.default.createDirectory(
                at: destinationDir,
                withIntermediateDirectories: true
            )
        } catch {
            Task { @MainActor in
                completion(.unsupportedError(.tempDirectoryCreationFailed(error.localizedDescription)))
            }
            return
        }

        // 複数プロミスが連続コールバックされても先頭 1 件のみを通知するための排他フラグ
        let deliveredLock = OSAllocatedUnfairLock(initialState: false)

        receiver.receivePromisedFiles(
            atDestination: destinationDir,
            options: [:],
            operationQueue: filePromiseQueue
        ) { fileURL, error in
            let shouldDeliver = deliveredLock.withLock { alreadyDelivered -> Bool in
                if alreadyDelivered {
                    return false
                }
                alreadyDelivered = true
                return true
            }

            if !shouldDeliver {
                // 2 件目以降の一時ファイルは不要なため即座に削除する
                try? FileManager.default.removeItem(at: fileURL)
                return
            }

            if let error {
                try? FileManager.default.removeItem(at: destinationDir)
                Task { @MainActor in
                    completion(.unsupportedError(.receiveFailed(error.localizedDescription)))
                }
                return
            }

            Task { @MainActor in
                completion(.temporaryFileURL(fileURL))
            }
        }
    }

    /// NSItemProvider からファイル URL を非同期で読み込む
    /// - Parameter provider: 読み込み対象の NSItemProvider
    /// - Returns: 解決された URL（取得できない場合は nil）
    @MainActor
    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let path = item as? String {
                    resolvedURL = URL(string: path)
                } else {
                    resolvedURL = nil
                }
                continuation.resume(returning: resolvedURL)
            }
        }
    }

    /// NSItemProvider から指定 UTI のバイナリデータを非同期で読み込む
    /// - Parameter provider: 読み込み対象の NSItemProvider
    /// - Parameter typeIdentifier: 読み込むデータの UTI 文字列
    /// - Returns: 取得されたバイナリデータ（取得できない場合は nil）
    @MainActor
    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    /// NSItemProvider が適合している最初の画像型 UTI を返す
    /// - Parameter provider: 検査対象の NSItemProvider
    /// - Returns: 適合する画像型 UTI（なければ nil）
    private static func firstMatchingImageTypeIdentifier(in provider: NSItemProvider) -> String? {
        for utType in prioritizedImageTypes where provider.hasItemConformingToTypeIdentifier(utType.identifier) {
            return utType.identifier
        }
        return nil
    }
}
