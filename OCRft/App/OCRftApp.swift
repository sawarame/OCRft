import SwiftUI

/// OCRft macOS アプリケーションのエントリポイント
@main
struct OCRftApp: App {
    /// AppKit 側のメニューバー常駐・パネル制御を担当する AppDelegate
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// アプリのシーン定義（メニューバー専用のため通常ウィンドウは生成しない）
    /// - Returns: 空の Settings シーン
    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
