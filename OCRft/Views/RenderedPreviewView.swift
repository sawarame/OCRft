import AppKit
import SwiftUI
import WebKit

/// オフライン HTML プレビューを JavaScript 無効・外部遷移禁止の安全な設定で描画する WKWebView ラッパー
struct RenderedPreviewView: NSViewRepresentable {
    /// 描画する完全な HTML ドキュメント文字列
    let htmlDocument: String

    /// オフラインプレビュー用に安全設定（JavaScript 無効・透過背景）を適用した WKWebView を生成する
    /// - Parameter navigationDelegate: ナビゲーション制御を行うデリゲート
    /// - Parameter uiDelegate: 新規ウィンドウ生成などを抑止する UI デリゲート
    /// - Returns: プレビュー用に構成された WKWebView インスタンス
    @MainActor
    static func makeConfiguredWebView(
        navigationDelegate: WKNavigationDelegate? = nil,
        uiDelegate: WKUIDelegate? = nil
    ) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webpagePreferences = WKWebpagePreferences()
        // セキュリティおよびオフライン制約のため JavaScript 実行を完全に無効化する
        webpagePreferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = webpagePreferences

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = navigationDelegate
        webView.uiDelegate = uiDelegate
        // SwiftUI 側の背景色（textBackgroundColor）と自然に馴染ませるため背景を透過にする
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        return webView
    }

    /// ナビゲーション制御と重複ロード抑止を担当する Coordinator を生成する
    /// - Returns: 新しい Coordinator インスタンス
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// SwiftUI 表示用の WKWebView を生成して初期 HTML を読み込む
    /// - Parameter context: NSViewRepresentable のコンテキスト
    /// - Returns: 構成済みの WKWebView
    func makeNSView(context: Context) -> WKWebView {
        let webView = Self.makeConfiguredWebView(
            navigationDelegate: context.coordinator,
            uiDelegate: context.coordinator
        )
        context.coordinator.loadIfNeeded(htmlDocument, into: webView)
        return webView
    }

    /// HTML ドキュメント内容が変化した場合のみ WKWebView を再描画する
    /// - Parameter nsView: 更新対象の WKWebView
    /// - Parameter context: NSViewRepresentable のコンテキスト
    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(htmlDocument, into: nsView)
    }

    /// ローカル HTML ロード以外の外部ナビゲーションやリンク遷移をすべて遮断するデリゲート兼キャッシュ管理クラス
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// 直前に読み込んだ HTML ドキュメント文字列（同一内容の不要な再ロードを防止）
        private(set) var lastLoadedHTML: String?
        /// ロード完了通知を受け取るコールバック（主にテスト検証用）
        var onNavigationFinished: (() -> Void)?
        /// ロード失敗・WebContent プロセス終了通知を受け取るコールバック（主にテスト検証用）
        var onNavigationFailed: ((String) -> Void)?

        /// HTML 内容が前回と異なる場合のみローカル文字列として WKWebView へ読み込む
        /// - Parameter html: 読み込む HTML ドキュメント文字列
        /// - Parameter webView: 読み込み対象の WKWebView
        func loadIfNeeded(_ html: String, into webView: WKWebView) {
            guard lastLoadedHTML != html else { return }
            lastLoadedHTML = html
            webView.loadHTMLString(html, baseURL: nil)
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
}
