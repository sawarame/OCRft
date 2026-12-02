import AppKit
import SwiftUI
import WebKit

/// リッチテキストエディタのブロック種別（本文・見出し 1〜3）を表す列挙型
enum RichTextBlockStyle: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// 標準段落（p）
    case paragraph
    /// 見出し 1（h1）
    case heading1
    /// 見出し 2（h2）
    case heading2
    /// 見出し 3（h3）
    case heading3

    /// Identifiable 準拠のための一意識別子
    /// - Returns: rawValue 文字列
    var id: String { rawValue }

    /// ツールバーのコンパクト表示に用いる短縮ラベル
    /// - Returns: 短縮ラベル文字列（T / H1 / H2 / H3）
    var shortLabel: String {
        switch self {
        case .paragraph: return "T"
        case .heading1: return "H1"
        case .heading2: return "H2"
        case .heading3: return "H3"
        }
    }

    /// HTML の `formatBlock` へ渡すタグ名
    /// - Returns: HTML タグ名（p / h1 / h2 / h3）
    var htmlTagName: String {
        switch self {
        case .paragraph: return "p"
        case .heading1: return "h1"
        case .heading2: return "h2"
        case .heading3: return "h3"
        }
    }
}

/// リッチテキストエディタ内の現在のカーソル・選択位置におけるアクティブ書式状態を表す構造体
struct RichTextFormatState: Equatable, Sendable {
    /// 現在カーソルがあるブロック要素の種別
    var blockStyle: RichTextBlockStyle = .paragraph
    /// 太字が適用されているか
    var isBold: Bool = false
    /// 斜体が適用されているか
    var isItalic: Bool = false
    /// 取り消し線が適用されているか
    var isStrikethrough: Bool = false
    /// インラインコードが適用されているか
    var isInlineCode: Bool = false
    /// 箇条書きリスト内にあるか
    var isUnorderedList: Bool = false
    /// 番号付きリスト内にあるか
    var isOrderedList: Bool = false
    /// 引用ブロック内にあるか
    var isBlockquote: Bool = false
    /// カーソル・選択位置にある既存リンクの URL（リンク外なら nil）
    var activeLinkURL: String?
    /// 非空のテキスト選択があるか
    var hasSelection: Bool = false
    /// リッチテキストエディタが現在フォーカス中か
    var isFocused: Bool = false

    /// 既存リンク上にカーソルまたは選択範囲があるかどうかを返す
    /// - Returns: `activeLinkURL` が非空であれば true
    var hasActiveLink: Bool {
        guard let activeLinkURL else { return false }
        return !activeLinkURL.isEmpty
    }

    /// JS ブリッジから受信した辞書ペイロードを `RichTextFormatState` へ変換する
    /// - Parameter dictionary: `WKScriptMessage` の `state` 辞書
    /// - Returns: 変換された書式状態
    static func from(dictionary: [String: Any]) -> RichTextFormatState {
        let blockRaw = dictionary["blockStyle"] as? String ?? "paragraph"
        let blockStyle = RichTextBlockStyle(rawValue: blockRaw) ?? .paragraph
        let rawLink = (dictionary["activeLinkURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let activeLinkURL = (rawLink?.isEmpty == false) ? rawLink : nil

        return RichTextFormatState(
            blockStyle: blockStyle,
            isBold: (dictionary["isBold"] as? Bool) ?? false,
            isItalic: (dictionary["isItalic"] as? Bool) ?? false,
            isStrikethrough: (dictionary["isStrikethrough"] as? Bool) ?? false,
            isInlineCode: (dictionary["isInlineCode"] as? Bool) ?? false,
            isUnorderedList: (dictionary["isUnorderedList"] as? Bool) ?? false,
            isOrderedList: (dictionary["isOrderedList"] as? Bool) ?? false,
            isBlockquote: (dictionary["isBlockquote"] as? Bool) ?? false,
            activeLinkURL: activeLinkURL,
            hasSelection: (dictionary["hasSelection"] as? Bool) ?? false,
            isFocused: (dictionary["isFocused"] as? Bool) ?? false
        )
    }
}

/// SwiftUI ツールバーからリッチテキストエディタへ送信する編集コマンド列挙型
enum RichTextEditorCommand: Equatable, Sendable {
    /// ブロック種別（本文 / H1〜H3）を変更する
    case setBlock(RichTextBlockStyle)
    /// 太字をトグルする
    case toggleBold
    /// 斜体をトグルする
    case toggleItalic
    /// 取り消し線をトグルする
    case toggleStrikethrough
    /// インラインコードをトグルする
    case toggleInlineCode
    /// 箇条書きリストをトグルする
    case toggleUnorderedList
    /// 番号付きリストをトグルする
    case toggleOrderedList
    /// 引用ブロックをトグルする
    case toggleBlockquote
    /// 指定 URL でリンクを作成または更新する
    case applyLink(url: String)
    /// カーソルまたは選択位置のリンクを解除する
    case removeLink

    /// JS ブリッジへ渡す JSON ペイロード辞書を生成する
    /// - Returns: JSON シリアライズ可能なコマンド辞書
    var jsPayload: [String: String] {
        switch self {
        case .setBlock(let style):
            return ["type": "setBlock", "tag": style.htmlTagName]
        case .toggleBold:
            return ["type": "toggleBold"]
        case .toggleItalic:
            return ["type": "toggleItalic"]
        case .toggleStrikethrough:
            return ["type": "toggleStrikethrough"]
        case .toggleInlineCode:
            return ["type": "toggleInlineCode"]
        case .toggleUnorderedList:
            return ["type": "toggleUnorderedList"]
        case .toggleOrderedList:
            return ["type": "toggleOrderedList"]
        case .toggleBlockquote:
            return ["type": "toggleBlockquote"]
        case .applyLink(let url):
            return ["type": "applyLink", "url": url]
        case .removeLink:
            return ["type": "removeLink"]
        }
    }
}

/// SwiftUI 側と `WKWebView` 内の隔離スクリプトワールド（`WKContentWorld.defaultClient`）を仲介するコントローラ
@MainActor
final class RichTextEditorController {
    /// 制御対象の WKWebView（弱参照）
    weak var webView: WKWebView?
    /// 最新 HTML を反映するコールバック
    var onHTMLFlushed: ((String) -> Void)?

    /// RichTextEditorController を初期化する
    /// - Returns: 初期化された RichTextEditorController インスタンス
    init() {}

    /// ツールバーから指定された書式コマンドを `WKContentWorld.defaultClient` 上で実行する
    /// - Parameter command: 実行するリッチテキスト編集コマンド
    func execute(_ command: RichTextEditorCommand) {
        guard let webView,
              let jsonData = try? JSONSerialization.data(withJSONObject: command.jsPayload),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            return
        }
        let script = "window.__ocrftEditor && window.__ocrftEditor.applyCommand(\(jsonString));"
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard case .success(let value) = result,
                  let html = value as? String else {
                return
            }
            Task { @MainActor [weak self] in
                self?.onHTMLFlushed?(html)
            }
        }
    }

    /// リンク入力ポップオーバー表示前に、現在の選択範囲を JS 側へ明示退避する
    func captureSelectionForPopover() {
        guard let webView else { return }
        let script = "window.__ocrftEditor && window.__ocrftEditor.saveSelection();"
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// 未反映のデバウンス変更を即座に確定し、最新のエディタ本文 HTML を取得する
    /// - Returns: 取得できた最新 HTML 断片（エディタ未準備の場合は nil）
    func flushPendingChanges() async -> String? {
        guard let webView else { return nil }
        let script = "window.__ocrftEditor ? window.__ocrftEditor.flushContent() : null;"
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let value):
                    continuation.resume(returning: value as? String)
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// `WKUserContentController` による循環参照を防ぐための弱参照スクリプトメッセージプロキシ
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    /// 実処理を行う移譲先ハンドラ（弱参照）
    weak var target: (any WKScriptMessageHandler)?

    /// WeakScriptMessageHandler を初期化する
    /// - Parameter target: メッセージを移譲するハンドラ
    /// - Returns: 初期化された WeakScriptMessageHandler インスタンス
    init(target: any WKScriptMessageHandler) {
        self.target = target
    }

    /// 受信したスクリプトメッセージを移譲先へ転送する
    /// - Parameter userContentController: メッセージ送信元のコントローラ
    /// - Parameter message: 受信した WKScriptMessage
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// オフライン HTML プレビューおよびリッチテキスト編集を安全な設定で描画する WKWebView ラッパー
struct RenderedPreviewView: NSViewRepresentable {
    /// `WKContentWorld.defaultClient` と Swift 間のメッセージ通信チャネル名
    static let editorMessageHandlerName = "ocrftEditor"

    /// 描画する完全な HTML ドキュメント文字列
    let htmlDocument: String
    /// 現在描画対象となっているソース文字列（自己更新時の不要リロード判定に使用）
    let sourceText: String
    /// リッチテキスト編集による自己更新とみなして再ロードを抑止するソース文字列
    let reloadExcludedSourceText: String?
    /// リッチテキスト編集ブリッジを有効化するかどうか
    let isEditable: Bool
    /// ツールバー操作およびフラッシュ同期に用いるコントローラ
    let controller: RichTextEditorController?
    /// リッチ編集後の HTML 断片が変化した際に呼ばれるコールバック
    let onHTMLChanged: ((String) -> Void)?
    /// カーソル位置・選択範囲の書式状態が変化した際に呼ばれるコールバック
    let onFormatStateChanged: ((RichTextFormatState) -> Void)?

    /// RenderedPreviewView を初期化する
    /// - Parameter htmlDocument: 描画する完全な HTML ドキュメント文字列
    /// - Parameter sourceText: 対応する元ソース文字列
    /// - Parameter reloadExcludedSourceText: 自己更新リロード抑止対象のソース文字列
    /// - Parameter isEditable: リッチテキスト編集ブリッジを有効化する場合は true
    /// - Parameter controller: コマンド送信用コントローラ
    /// - Parameter onHTMLChanged: HTML 変更通知コールバック
    /// - Parameter onFormatStateChanged: 書式状態変更通知コールバック
    /// - Returns: 初期化された RenderedPreviewView インスタンス
    init(
        htmlDocument: String,
        sourceText: String = "",
        reloadExcludedSourceText: String? = nil,
        isEditable: Bool = false,
        controller: RichTextEditorController? = nil,
        onHTMLChanged: ((String) -> Void)? = nil,
        onFormatStateChanged: ((RichTextFormatState) -> Void)? = nil
    ) {
        self.htmlDocument = htmlDocument
        self.sourceText = sourceText
        self.reloadExcludedSourceText = reloadExcludedSourceText
        self.isEditable = isEditable
        self.controller = controller
        self.onHTMLChanged = onHTMLChanged
        self.onFormatStateChanged = onFormatStateChanged
    }

    /// オフラインプレビュー用に安全設定（コンテンツ側 JS 無効・透過背景・隔離ワールドの編集ブリッジ）を適用した WKWebView を生成する
    /// - Parameter navigationDelegate: ナビゲーション制御を行うデリゲート
    /// - Parameter uiDelegate: 新規ウィンドウ生成などを抑止する UI デリゲート
    /// - Parameter scriptMessageHandler: `WKContentWorld.defaultClient` から編集通知を受け取るハンドラ（閲覧専用時は nil）
    /// - Returns: プレビュー用に構成された WKWebView インスタンス
    @MainActor
    static func makeConfiguredWebView(
        navigationDelegate: WKNavigationDelegate? = nil,
        uiDelegate: WKUIDelegate? = nil,
        scriptMessageHandler: (any WKScriptMessageHandler)? = nil
    ) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webpagePreferences = WKWebpagePreferences()
        // セキュリティおよびオフライン制約のため HTML コンテンツ側の JavaScript 実行は完全に無効化する
        webpagePreferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = webpagePreferences

        if let scriptMessageHandler {
            let userContentController = WKUserContentController()
            let proxy = WeakScriptMessageHandler(target: scriptMessageHandler)
            userContentController.add(
                proxy,
                contentWorld: .defaultClient,
                name: Self.editorMessageHandlerName
            )
            // アプリ内蔵の編集制御スクリプトはページと隔離された defaultClient ワールドのみで実行する
            let editorScript = WKUserScript(
                source: Self.editorBridgeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            )
            userContentController.addUserScript(editorScript)
            configuration.userContentController = userContentController
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = navigationDelegate
        webView.uiDelegate = uiDelegate
        // SwiftUI 側の背景色（textBackgroundColor）と自然に馴染ませるため背景を透過にする
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        return webView
    }

    /// ナビゲーション制御・重複ロード抑止・リッチ編集メッセージ受信を担当する Coordinator を生成する
    /// - Returns: 新しい Coordinator インスタンス
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// SwiftUI 表示用の WKWebView を生成して初期 HTML を読み込む
    /// - Parameter context: NSViewRepresentable のコンテキスト
    /// - Returns: 構成済みの WKWebView
    func makeNSView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        coordinator.onHTMLChanged = onHTMLChanged
        coordinator.onFormatStateChanged = onFormatStateChanged

        let webView = Self.makeConfiguredWebView(
            navigationDelegate: coordinator,
            uiDelegate: coordinator,
            scriptMessageHandler: isEditable ? coordinator : nil
        )
        controller?.webView = webView
        controller?.onHTMLFlushed = onHTMLChanged

        coordinator.loadIfNeeded(
            htmlDocument,
            sourceText: sourceText,
            reloadExcludedSourceText: reloadExcludedSourceText,
            into: webView
        )
        return webView
    }

    /// HTML ドキュメント内容が外部から変化した場合のみ WKWebView を再描画する
    /// - Parameter nsView: 更新対象の WKWebView
    /// - Parameter context: NSViewRepresentable のコンテキスト
    func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onHTMLChanged = onHTMLChanged
        coordinator.onFormatStateChanged = onFormatStateChanged
        controller?.webView = nsView
        controller?.onHTMLFlushed = onHTMLChanged

        coordinator.loadIfNeeded(
            htmlDocument,
            sourceText: sourceText,
            reloadExcludedSourceText: reloadExcludedSourceText,
            into: nsView
        )
    }

    /// ビュー破棄時にメッセージハンドラおよびコントローラ参照をクリーンアップする
    /// - Parameter nsView: 破棄対象の WKWebView
    /// - Parameter coordinator: 紐づく Coordinator
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(
            forName: Self.editorMessageHandlerName,
            contentWorld: .defaultClient
        )
    }

    /// ローカル HTML ロード以外の外部ナビゲーションやリンク遷移をすべて遮断し、編集ブリッジ通知を中継するデリゲート兼キャッシュ管理クラス
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        /// 直前に読み込んだ HTML ドキュメント文字列（同一内容の不要な再ロードを防止）
        private(set) var lastLoadedHTML: String?
        /// ロード完了通知を受け取るコールバック（主にテスト検証用）
        var onNavigationFinished: (() -> Void)?
        /// ロード失敗・WebContent プロセス終了通知を受け取るコールバック（主にテスト検証用）
        var onNavigationFailed: ((String) -> Void)?
        /// リッチ編集後の HTML 変更を受け取るコールバック
        var onHTMLChanged: ((String) -> Void)?
        /// 書式状態変更を受け取るコールバック
        var onFormatStateChanged: ((RichTextFormatState) -> Void)?

        /// HTML 内容が前回と異なる場合のみローカル文字列として WKWebView へ読み込む
        /// - Parameter html: 読み込む HTML ドキュメント文字列
        /// - Parameter webView: 読み込み対象の WKWebView
        func loadIfNeeded(_ html: String, into webView: WKWebView) {
            loadIfNeeded(
                html,
                sourceText: "",
                reloadExcludedSourceText: nil,
                into: webView
            )
        }

        /// 自己更新による不要リロードを抑止しつつ、外部変化があった場合のみ HTML を WKWebView へ読み込む
        /// - Parameter html: 読み込む HTML ドキュメント文字列
        /// - Parameter sourceText: 現在のソース文字列
        /// - Parameter reloadExcludedSourceText: プレビュー側からの直近同期済みソース文字列
        /// - Parameter webView: 読み込み対象の WKWebView
        func loadIfNeeded(
            _ html: String,
            sourceText: String,
            reloadExcludedSourceText: String?,
            into webView: WKWebView
        ) {
            // プレビュー編集による自己更新で editableText が変化した場合はリロードをスキップし、キャレットと Undo 履歴を維持する
            if lastLoadedHTML != nil,
               let excluded = reloadExcludedSourceText,
               sourceText == excluded {
                lastLoadedHTML = html
                return
            }
            guard lastLoadedHTML != html else { return }
            lastLoadedHTML = html
            webView.loadHTMLString(html, baseURL: nil)
        }

        /// `WKContentWorld.defaultClient` の編集ブリッジから送信されたメッセージを処理する
        /// - Parameter userContentController: 送信元の WKUserContentController
        /// - Parameter message: 受信したメッセージ
        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == RenderedPreviewView.editorMessageHandlerName,
                  let payload = message.body as? [String: Any],
                  let type = payload["type"] as? String else {
                return
            }

            switch type {
            case "contentChanged":
                if let html = payload["html"] as? String {
                    onHTMLChanged?(html)
                }
            case "selectionChanged":
                if let stateDict = payload["state"] as? [String: Any] {
                    onFormatStateChanged?(RichTextFormatState.from(dictionary: stateDict))
                }
            default:
                break
            }
        }

        /// ナビゲーション要求を許可すべきかどうかを判定する（初期ローカル HTML ロードのみ許可）
        /// - Parameter navigationType: 発生したナビゲーション種別
        /// - Parameter url: 遷移先 URL
        /// - Returns: 許可する場合は `.allow`、遮断する場合は `.cancel`
        static func navigationPolicy(
            for navigationType: WKNavigationType,
            url: URL?
        ) -> WKNavigationActionPolicy {
            // loadHTMLString(_:baseURL: nil) による初期描画（.other かつ about:blank または nil/空 URL）のみ許可する
            if navigationType == .other {
                let rawURL = url?.absoluteString ?? ""
                if rawURL.isEmpty || rawURL == "about:blank" {
                    return .allow
                }
            }
            return .cancel
        }

        /// リンククリックや外部リソースへのナビゲーションをすべて遮断する
        /// - Parameter webView: 対象の WKWebView
        /// - Parameter navigationAction: ナビゲーションアクション情報
        /// - Parameter decisionHandler: 許可／拒否結果を返すコールバック
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let policy = Self.navigationPolicy(
                for: navigationAction.navigationType,
                url: navigationAction.request.url
            )
            decisionHandler(policy)
        }

        /// ローカル HTML の読み込み完了時にコールバックを通知する
        /// - Parameter webView: 対象の WKWebView
        /// - Parameter navigation: 完了したナビゲーション
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onNavigationFinished?()
        }

        /// 暫定ナビゲーション失敗時にエラー情報を通知する
        /// - Parameter webView: 対象の WKWebView
        /// - Parameter navigation: 失敗したナビゲーション
        /// - Parameter error: 発生したエラー
        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            onNavigationFailed?(error.localizedDescription)
        }

        /// ナビゲーション失敗時にエラー情報を通知する
        /// - Parameter webView: 対象の WKWebView
        /// - Parameter navigation: 失敗したナビゲーション
        /// - Parameter error: 発生したエラー
        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            onNavigationFailed?(error.localizedDescription)
        }

        /// WebContent プロセスが予期せず終了した場合にエラーを通知する
        /// - Parameter webView: 対象の WKWebView
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onNavigationFailed?("WebContent process terminated")
        }

        /// target="_blank" 等による新規 WebView 生成を拒否する
        /// - Parameter webView: 対象の WKWebView
        /// - Parameter configuration: 新規 WebView 設定
        /// - Parameter navigationAction: ナビゲーションアクション情報
        /// - Parameter windowFeatures: ウィンドウ特性
        /// - Returns: 常に nil（新規ウィンドウを開かない）
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }
    }

    // MARK: - 隔離ワールド（WKContentWorld.defaultClient）用ローカル制御スクリプト

    /// リッチテキスト編集・選択状態通知・プレーンテキストペースト・コマンド実行を担う内蔵ローカルスクリプト
    static let editorBridgeScript: String = #"""
    (function() {
        'use strict';

        // 対象エディタコンテナを取得する（閲覧専用ドキュメントでは何もしない）
        const editor = document.getElementById('ocrft-editor');
        if (!editor) {
            return;
        }

        // Swift 側メッセージハンドラへ安全に通知するヘルパー
        function postMessage(payload) {
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ocrftEditor) {
                    window.webkit.messageHandlers.ocrftEditor.postMessage(payload);
                }
            } catch (_) {
                // メッセージ送信失敗時は無視して編集を継続する
            }
        }

        let savedRange = null;
        let debounceTimer = null;

        // ノードがエディタ内部に含まれるか判定する
        function isInsideEditor(node) {
            if (!node) return false;
            return node === editor || editor.contains(node);
        }

        // ノードから最も近い指定タグ群の祖先要素をエディタ内で検索する
        function closestInEditor(node, tagNames) {
            let current = node && node.nodeType === Node.TEXT_NODE ? node.parentElement : node;
            while (current && current !== editor) {
                if (current.tagName && tagNames.includes(current.tagName.toLowerCase())) {
                    return current;
                }
                current = current.parentElement;
            }
            return null;
        }

        // 現在の選択範囲がエディタ内にあれば退避する
        function saveSelection() {
            const sel = window.getSelection();
            if (!sel || sel.rangeCount === 0) {
                return false;
            }
            const range = sel.getRangeAt(0);
            if (isInsideEditor(range.startContainer) && isInsideEditor(range.endContainer)) {
                savedRange = range.cloneRange();
                return true;
            }
            return false;
        }

        // 退避済みの選択範囲を復元してエディタへフォーカスを戻す
        function restoreSelection() {
            editor.focus();
            const sel = window.getSelection();
            if (!sel) return null;

            if (sel.rangeCount > 0) {
                const current = sel.getRangeAt(0);
                if (isInsideEditor(current.startContainer) && isInsideEditor(current.endContainer)) {
                    savedRange = current.cloneRange();
                    return current;
                }
            }

            if (savedRange && isInsideEditor(savedRange.startContainer) && isInsideEditor(savedRange.endContainer)) {
                sel.removeAllRanges();
                sel.addRange(savedRange);
                return savedRange;
            }

            // 選択がない場合はエディタ末尾へキャレットを配置する
            const fallbackRange = document.createRange();
            fallbackRange.selectNodeContents(editor);
            fallbackRange.collapse(false);
            sel.removeAllRanges();
            sel.addRange(fallbackRange);
            savedRange = fallbackRange.cloneRange();
            return fallbackRange;
        }

        // 要素タグのみを取り除き、子ノードを親へ展開する
        function unwrapElement(el) {
            const parent = el.parentNode;
            if (!parent) return;
            while (el.firstChild) {
                parent.insertBefore(el.firstChild, el);
            }
            parent.removeChild(el);
        }

        // 現在のカーソル・選択位置からアクティブ書式状態を算出する
        function computeSelectionState() {
            const sel = window.getSelection();
            let activeNode = null;
            let hasSelection = false;
            if (sel && sel.rangeCount > 0) {
                const r = sel.getRangeAt(0);
                if (isInsideEditor(r.startContainer)) {
                    activeNode = r.startContainer;
                    hasSelection = !r.collapsed;
                }
            } else if (savedRange && isInsideEditor(savedRange.startContainer)) {
                activeNode = savedRange.startContainer;
                hasSelection = !savedRange.collapsed;
            }

            let blockStyle = 'paragraph';
            const heading = closestInEditor(activeNode, ['h1', 'h2', 'h3']);
            if (heading) {
                const hTag = heading.tagName.toLowerCase();
                if (hTag === 'h1') blockStyle = 'heading1';
                else if (hTag === 'h2') blockStyle = 'heading2';
                else if (hTag === 'h3') blockStyle = 'heading3';
            }

            const codeEl = closestInEditor(activeNode, ['code']);
            const isInlineCode = Boolean(codeEl && (!codeEl.parentElement || codeEl.parentElement.tagName.toLowerCase() !== 'pre'));

            const listEl = closestInEditor(activeNode, ['ul', 'ol']);
            const isUnorderedList = listEl ? listEl.tagName.toLowerCase() === 'ul' : safeQueryCommandState('insertUnorderedList');
            const isOrderedList = listEl ? listEl.tagName.toLowerCase() === 'ol' : safeQueryCommandState('insertOrderedList');

            const linkEl = closestInEditor(activeNode, ['a']);
            const activeLinkURL = linkEl ? (linkEl.getAttribute('href') || '') : '';

            const isFocused = document.activeElement === editor || isInsideEditor(document.activeElement);

            return {
                blockStyle: blockStyle,
                isBold: Boolean(closestInEditor(activeNode, ['strong', 'b'])) || safeQueryCommandState('bold'),
                isItalic: Boolean(closestInEditor(activeNode, ['em', 'i'])) || safeQueryCommandState('italic'),
                isStrikethrough: Boolean(closestInEditor(activeNode, ['del', 's', 'strike'])) || safeQueryCommandState('strikeThrough'),
                isInlineCode: isInlineCode,
                isUnorderedList: isUnorderedList,
                isOrderedList: isOrderedList,
                isBlockquote: Boolean(closestInEditor(activeNode, ['blockquote'])),
                activeLinkURL: activeLinkURL,
                hasSelection: hasSelection,
                isFocused: isFocused
            };
        }

        // queryCommandState の例外を抑止して安全に真偽値を返す
        function safeQueryCommandState(command) {
            try {
                return Boolean(document.queryCommandState(command));
            } catch (_) {
                return false;
            }
        }

        // 書式状態を Swift 側へ送信する
        function postSelectionState() {
            postMessage({ type: 'selectionChanged', state: computeSelectionState() });
        }

        // エディタ本文 HTML の変更を Swift 側へ送信する（デバウンスまたは即時）
        function postContentChanged(immediate) {
            if (debounceTimer) {
                clearTimeout(debounceTimer);
                debounceTimer = null;
            }
            if (immediate) {
                postMessage({ type: 'contentChanged', html: editor.innerHTML });
            } else {
                debounceTimer = setTimeout(function() {
                    debounceTimer = null;
                    postMessage({ type: 'contentChanged', html: editor.innerHTML });
                }, 120);
            }
        }

        // 未反映の変更を即時確定して最新の innerHTML を返す
        function flushContent() {
            if (debounceTimer) {
                clearTimeout(debounceTimer);
                debounceTimer = null;
            }
            const html = editor.innerHTML;
            postMessage({ type: 'contentChanged', html: html });
            return html;
        }

        // インラインコード（<code>）をトグルする
        function toggleInlineCode(range) {
            if (!range) return;
            const existingCode = closestInEditor(range.startContainer, ['code']);
            if (existingCode && (!existingCode.parentElement || existingCode.parentElement.tagName.toLowerCase() !== 'pre')) {
                const parent = existingCode.parentNode;
                const firstChild = existingCode.firstChild;
                unwrapElement(existingCode);
                if (firstChild && parent) {
                    const sel = window.getSelection();
                    const newRange = document.createRange();
                    newRange.selectNodeContents(firstChild);
                    newRange.collapse(false);
                    sel.removeAllRanges();
                    sel.addRange(newRange);
                }
                return;
            }

            if (!range.collapsed) {
                const selectedText = range.toString();
                if (!selectedText) return;
                const codeEl = document.createElement('code');
                codeEl.textContent = selectedText;
                range.deleteContents();
                range.insertNode(codeEl);

                const sel = window.getSelection();
                const newRange = document.createRange();
                newRange.selectNodeContents(codeEl);
                sel.removeAllRanges();
                sel.addRange(newRange);
            }
        }

        // 引用ブロック（<blockquote>）をトグルする
        function toggleBlockquote(range) {
            if (!range) return;
            const existingQuote = closestInEditor(range.startContainer, ['blockquote']);
            if (existingQuote) {
                unwrapElement(existingQuote);
                return;
            }
            // テーブルセル内ではテーブル構造が壊れるため引用ブロック化をスキップする
            if (closestInEditor(range.startContainer, ['td', 'th'])) {
                return;
            }
            document.execCommand('formatBlock', false, 'blockquote');
        }

        // リンクを作成または更新する
        function applyLink(range, url) {
            if (!range || !url) return;
            const existingLink = closestInEditor(range.startContainer, ['a']);
            if (existingLink && range.collapsed) {
                existingLink.setAttribute('href', url);
                return;
            }
            if (!range.collapsed) {
                if (existingLink && existingLink.contains(range.endContainer)) {
                    existingLink.setAttribute('href', url);
                } else {
                    document.execCommand('createLink', false, url);
                }
                return;
            }
            // 選択範囲が空かつ既存リンク外の場合は URL をテキストとした新規リンクを挿入する
            const anchor = document.createElement('a');
            anchor.setAttribute('href', url);
            anchor.textContent = url;
            range.insertNode(anchor);

            const sel = window.getSelection();
            const afterRange = document.createRange();
            afterRange.setStartAfter(anchor);
            afterRange.collapse(true);
            sel.removeAllRanges();
            sel.addRange(afterRange);
        }

        // カーソルまたは選択範囲のリンクを解除する
        function removeLink(range) {
            if (!range) return;
            const existingLink = closestInEditor(range.startContainer, ['a']);
            if (existingLink) {
                unwrapElement(existingLink);
                return;
            }
            document.execCommand('unlink', false, null);
        }

        // プレーンテキストを現在位置へ安全に挿入する
        function insertPlainText(text) {
            if (typeof text !== 'string') return;
            let inserted = false;
            try {
                inserted = document.execCommand('insertText', false, text);
            } catch (_) {
                inserted = false;
            }
            if (!inserted) {
                const sel = window.getSelection();
                if (!sel || sel.rangeCount === 0) return;
                const range = sel.getRangeAt(0);
                range.deleteContents();
                const textNode = document.createTextNode(text);
                range.insertNode(textNode);
                range.setStartAfter(textNode);
                range.collapse(true);
                sel.removeAllRanges();
                sel.addRange(range);
            }
        }

        // Swift ツールバーおよびショートカットから編集コマンドを実行する
        function applyCommand(cmd) {
            if (!cmd || !cmd.type) return editor.innerHTML;
            const range = restoreSelection();

            switch (cmd.type) {
                case 'setBlock':
                    // テーブルセル内では見出し化によるテーブル破損を防ぐ
                    if (!closestInEditor(range ? range.startContainer : null, ['td', 'th'])) {
                        const tag = cmd.tag || 'p';
                        document.execCommand('formatBlock', false, tag);
                    }
                    break;
                case 'toggleBold':
                    document.execCommand('bold', false, null);
                    break;
                case 'toggleItalic':
                    document.execCommand('italic', false, null);
                    break;
                case 'toggleStrikethrough':
                    document.execCommand('strikeThrough', false, null);
                    break;
                case 'toggleInlineCode':
                    toggleInlineCode(range);
                    break;
                case 'toggleUnorderedList':
                    document.execCommand('insertUnorderedList', false, null);
                    break;
                case 'toggleOrderedList':
                    document.execCommand('insertOrderedList', false, null);
                    break;
                case 'toggleBlockquote':
                    toggleBlockquote(range);
                    break;
                case 'applyLink':
                    applyLink(range, cmd.url);
                    break;
                case 'removeLink':
                    removeLink(range);
                    break;
                default:
                    break;
            }

            saveSelection();
            postSelectionState();
            postContentChanged(true);
            return editor.innerHTML;
        }

        // 入力イベント監視
        editor.addEventListener('input', function() {
            saveSelection();
            postSelectionState();
            postContentChanged(false);
        });

        // ペースト時は外部スタイル混入を防ぐため常にプレーンテキストとして挿入する
        editor.addEventListener('paste', function(event) {
            event.preventDefault();
            const text = event.clipboardData ? event.clipboardData.getData('text/plain') : '';
            if (text) {
                insertPlainText(text);
                saveSelection();
                postSelectionState();
                postContentChanged(true);
            }
        });

        // 編集中のリンククリックによる誤遷移を抑止する
        editor.addEventListener('click', function(event) {
            const link = closestInEditor(event.target, ['a']);
            if (link) {
                event.preventDefault();
            }
            saveSelection();
            postSelectionState();
        });

        // 基本書式ショートカットおよびテーブルセル内改行を制御する
        editor.addEventListener('keydown', function(event) {
            if (event.metaKey && !event.ctrlKey && !event.altKey) {
                const key = (event.key || '').toLowerCase();
                if (!event.shiftKey && key === 'b') {
                    event.preventDefault();
                    applyCommand({ type: 'toggleBold' });
                    return;
                }
                if (!event.shiftKey && key === 'i') {
                    event.preventDefault();
                    applyCommand({ type: 'toggleItalic' });
                    return;
                }
                if (event.shiftKey && key === 'x') {
                    event.preventDefault();
                    applyCommand({ type: 'toggleStrikethrough' });
                    return;
                }
                if (!event.shiftKey && key === 'e') {
                    event.preventDefault();
                    applyCommand({ type: 'toggleInlineCode' });
                    return;
                }
            }

            // テーブルセル内での Enter はセル内改行（<br>）として安全に挿入する
            if (event.key === 'Enter' && !event.metaKey && !event.ctrlKey && !event.altKey) {
                const sel = window.getSelection();
                const node = sel && sel.rangeCount > 0 ? sel.getRangeAt(0).startContainer : null;
                if (closestInEditor(node, ['td', 'th'])) {
                    event.preventDefault();
                    document.execCommand('insertLineBreak', false, null);
                    postContentChanged(false);
                }
            }
        });

        editor.addEventListener('focus', function() {
            saveSelection();
            postSelectionState();
        });

        editor.addEventListener('blur', function() {
            postContentChanged(true);
            postSelectionState();
        });

        document.addEventListener('selectionchange', function() {
            if (saveSelection()) {
                postSelectionState();
            }
        });

        // Swift 側の evaluateJavaScript から参照する制御 API を defaultClient ワールドへ公開する
        window.__ocrftEditor = {
            applyCommand: applyCommand,
            saveSelection: saveSelection,
            flushContent: flushContent,
            getState: computeSelectionState
        };

        postSelectionState();
    })();
    """#
}
