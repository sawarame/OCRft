import AppKit

/// メニューバー常駐ライフサイクルと標準編集メニュー・PanelWindowController を管理する AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// メニューバーおよびフローティングパネル制御コントローラ
    private var panelWindowController: PanelWindowController?

    /// アプリ起動完了時に Dock 非表示設定・編集メニュー・メニューバー常駐パネルを初期化する
    /// - Parameter notification: 起動完了通知
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock にアイコンを表示しないメニューバー専用アプリとして動作させる
        NSApp.setActivationPolicy(.accessory)
        setupMinimalEditMenu()
        panelWindowController = PanelWindowController()
    }

    /// LSUIElement アプリでも TextEditor の Cmd+C / Cmd+X / Cmd+A / Cmd+Z 等が機能するよう標準編集メニューを構築する
    private func setupMinimalEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "編集")

        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }
}
