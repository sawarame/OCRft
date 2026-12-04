#!/usr/bin/env node
/**
 * OCRft Mac App Store 用スクリーンショット自動生成スクリプト
 *
 * Mac App Store 規定サイズ（2880×1800px / 16:10 Retina、不透明 PNG）の
 * 多言語プロモーションスクリーンショット（各言語 4 枚）を、
 * 外部 npm パッケージを使わず Node.js 標準モジュールとローカルの Google Chrome
 * （ヘッドレスモード）のみで生成します。
 *
 * 使い方:
 *   node scripts/generate_appstore_screenshots.mjs            # 日本語(ja)と英語(en)を生成
 *   node scripts/generate_appstore_screenshots.mjs --all      # 全5言語(ja, en, zh-Hans, zh-Hant, ko)を生成
 *   node scripts/generate_appstore_screenshots.mjs --lang ja  # 指定言語のみ生成
 */

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT_DIR = path.resolve(__dirname, "..");

/** Mac App Store スクリーンショットの論理ビューポート幅（2倍スケールで 2880px） */
const VIEWPORT_WIDTH = 1440;
/** Mac App Store スクリーンショットの論理ビューポート高さ（2倍スケールで 1800px） */
const VIEWPORT_HEIGHT = 900;
/** Retina レンダリング用のデバイスピクセル比 */
const DEVICE_SCALE_FACTOR = 2;

/** 既定の出力先ベースディレクトリ */
const DEFAULT_OUTPUT_DIR = path.join(ROOT_DIR, "appstore", "screenshots");

/** macOS 環境における Google Chrome 実行ファイル候補パス */
const CHROME_CANDIDATES = [
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Chromium.app/Contents/MacOS/Chromium",
  "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
];

/**
 * 各言語のローカライズ文言・サンプルデータ定義
 * アプリ内の Localizable.strings の表現と整合させています。
 */
const LOCALES = {
  ja: {
    htmlLang: "ja",
    brandTag: "macOS メニューバー常駐 OCR",
    menuTime: "12月4日(金) 14:20",
    slides: {
      structured: {
        badge: "STRUCTURED OCR",
        title: "表もレイアウトもそのまま。<br>画像を瞬時に Markdown へ",
        subtitle: "Apple Vision による高精度な端末内 OCR。表・見出し・リスト構造を保ったまま出力します。",
        highlights: [
          { icon: "table", title: "表・見出し・リストを自動構造化", desc: "行・列の配置を解析し、そのまま貼れる Markdown テーブルや HTML へ変換。" },
          { icon: "box", title: "バウンディングボックス確認", desc: "元画像の上に認識領域を重ねて表示。読み取り結果をひと目で検証できます。" },
          { icon: "copy", title: "コピーして閉じる (⏎)", desc: "Enter キーひとつでクリップボードへコピーしてパネルを閉じ、元の作業へ復帰。" },
        ],
      },
      preview: {
        badge: "RICH TEXT PREVIEW",
        title: "プレビューしながら直接編集、<br>そのままコピー",
        subtitle: "Markdown / HTML のソース編集とレンダリング済みプレビュー編集をワンクリックで切替。",
        highlights: [
          { icon: "eye", title: "見て整えるリッチテキスト編集", desc: "見出し・太字・斜体・取り消し線・インラインコード・リスト・引用・リンクに対応。" },
          { icon: "sync", title: "ソースと自動で双方向同期", desc: "プレビューでの修正は Markdown / HTML ソースへ自動反映されます。" },
          { icon: "format", title: "3 形式を ⌘1〜⌘3 で即切替", desc: "Markdown・HTML・Text をいつでも切り替え。書式変更の保持にも対応。" },
        ],
      },
      triggers: {
        badge: "QUICK WORKFLOW",
        title: "ドラッグ・スクショで即 OCR。<br>作業を止めない 3 つの起動",
        subtitle: "どのアプリで作業中でも、フォーカスを奪わずワンアクションで読み取りを開始できます。",
        cards: [
          { key: "⌥⇧O", title: "グローバルショートカット", desc: "どのアプリからでもドロワーを開き、クリップボードの最新画像を自動で OCR 解析。" },
          { key: "DRAG", title: "画面端ドロップタブ", desc: "Finder やブラウザから画像をドラッグすると画面端にタブが出現。落とすだけで即解析。" },
          { key: "⌘⌃⇧4", title: "クリップボード検知タブ", desc: "スクリーンショットや画像コピーを検知して 5 秒間タブを表示。ワンクリックで開始。" },
        ],
      },
      settings: {
        badge: "OFFLINE & MULTILINGUAL",
        title: "完全オフライン動作。<br>5 言語を再起動なしで切替",
        subtitle: "画像やテキストは一切外部送信せず、Mac 端末内で完結。権限設定も不要です。",
        highlights: [
          { icon: "shield", title: "100% オフライン・App Sandbox 準拠", desc: "外部サーバー通信なし・データ収集なし。アクセシビリティや画面収録権限も不要です。" },
          { icon: "globe", title: "5 言語 UI ＆ OCR 優先言語連動", desc: "日本語・英語・簡体字・繁体字・韓国語に対応。変更は再起動なしで即時反映。" },
          { icon: "sliders", title: "ショートカットも画面端タブも自在", desc: "キーレコーダーでのショートカット変更や、タブの左右配置・ON/OFF を細かく設定。" },
        ],
      },
    },
    ui: {
      source: "ソース",
      preview: "プレビュー",
      copyAndClose: "コピーして閉じる (⏎)",
      tableStatus: "表 1件 (4×3)",
      docStatus: "テキストブロック: 6",
      dropTabTargeted: "ドロップして\nOCR",
      dropTabClipboard: "クリックして\nOCR",
      dragFileName: "Q4_売上サマリー.png",
      desktopAppTitle: "資料 — Q4_レポート",
      settingsWindowTitle: "OCRft 設定",
      langTitle: "表示言語",
      langDesc: "アプリの表示言語と OCR 認識の優先言語を選択します。変更は再起動なしで即時反映されます。",
      langLabel: "言語",
      langValue: "日本語",
      hotkeyTitle: "グローバルショートカット",
      hotkeyDesc: "どのアプリで作業中でもショートカットを押すとドロワーを前面表示し、クリップボードの新しい画像を自動で OCR 解析します。",
      hotkeyAction: "ドロワー表示・自動解析",
      hotkeyReset: "デフォルトに戻す (⌥⇧O)",
      hotkeyClear: "クリア（無効化）",
      hotkeyHint: "ヒント: クリックして新しいショートカットを設定できます。⌘・⌥・⌃ のいずれか 1 つ以上の修飾キーが必要です。",
      dropTabTitle: "画面端タブ",
      dropTabDesc: "他アプリでの画像ドラッグ開始時や、スクリーンショット等の画像コピー検知時に画面端へタブを表示します。",
      dropTabEnableDrag: "画面端ドロップタブを有効にする",
      dropTabEnableClip: "クリップボード画像検知時に画面端タブを表示",
      dropTabClipDesc: "⌘⌃⇧4 での画面キャプチャや画像のコピーを検知すると、起動タブを 5 秒間表示し、クリックで OCR 解析を開始します。",
      dropTabPosition: "表示位置",
      edgeLeft: "左端",
      edgeRight: "右端",
      sampleTableTitle: "Q4 部門別実績サマリー",
      sampleCols: ["部門", "売上高", "前年比"],
      sampleRows: [
        ["プロダクト開発", "¥14,200万", "+18.4%"],
        ["エンタープライズ", "¥21,850万", "+24.1%"],
        ["グローバル展開", "¥8,640万", "+31.0%"],
      ],
      sampleMarkdown: `## Q4 部門別実績サマリー\n\n| 部門 | 売上高 | 前年比 |\n| --- | --- | --- |\n| プロダクト開発 | ¥14,200万 | +18.4% |\n| エンタープライズ | ¥21,850万 | +24.1% |\n| グローバル展開 | ¥8,640万 | +31.0% |`,
      previewDocTitle: "リリース確認チェックリスト",
      previewDocIntro: "オフライン OCR で抽出した議事録や仕様書を、<strong>プレビュー画面のまま</strong>見やすく整形してコピーできます。",
      previewBullets: [
        "Apple Vision による高精度な表・見出し・リスト認識",
        "見出し・太字・コード・リンクをツールバーで即編集",
        "<code>Markdown</code> と <code>HTML</code> のソースへ自動同期",
      ],
      previewQuote: "すべての解析処理は Mac 端末内で完結し、外部へ送信されません。",
      toolbarHeading: "H2",
    },
  },

  en: {
    htmlLang: "en",
    brandTag: "Offline macOS Menu Bar OCR",
    menuTime: "Fri Dec 4  2:20 PM",
    slides: {
      structured: {
        badge: "STRUCTURED OCR",
        title: "Keep Tables & Layouts.<br>Images to Markdown Instantly",
        subtitle: "On-device Apple Vision OCR that preserves tables, headings, lists, and paragraphs.",
        highlights: [
          { icon: "table", title: "Tables, Headings & Lists Preserved", desc: "Detects rows, columns, and document hierarchy to generate clean Markdown or HTML." },
          { icon: "box", title: "Bounding-Box Overlay", desc: "Inspect recognized text blocks directly over your source image for instant verification." },
          { icon: "copy", title: "Copy & Close (⏎)", desc: "Press Return to copy clean output to your clipboard and jump right back to work." },
        ],
      },
      preview: {
        badge: "RICH TEXT PREVIEW",
        title: "Edit Directly in Preview,<br>Copy Clean Output Instantly",
        subtitle: "Toggle between monospaced Source mode and interactive Rich-Text Preview for Markdown & HTML.",
        highlights: [
          { icon: "eye", title: "Visual Rich-Text Toolbar", desc: "Format headings, bold, italic, strikethrough, inline code, lists, quotes, and links." },
          { icon: "sync", title: "Automatic Source Sync", desc: "Every visual edit syncs cleanly back to Markdown or HTML before you copy." },
          { icon: "format", title: "Instant Format Switch (⌘1–3)", desc: "Switch between Markdown, HTML, and Plain Text anytime while keeping your edits." },
        ],
      },
      triggers: {
        badge: "QUICK WORKFLOW",
        title: "Drag, Screenshot, or Shortcut.<br>OCR Without Breaking Flow",
        subtitle: "Start recognizing text from any app in one motion—without losing window focus.",
        cards: [
          { key: "⌥⇧O", title: "Global Shortcut", desc: "Summon the floating drawer from any app and auto-analyze your latest clipboard image." },
          { key: "DRAG", title: "Screen Edge Drop Tab", desc: "Start dragging an image from Finder or a browser to reveal a sleek drop tab at the edge." },
          { key: "⌘⌃⇧4", title: "Clipboard Launch Tab", desc: "Captures screenshots or copied images and shows a discreet 5-second one-click tab." },
        ],
      },
      settings: {
        badge: "OFFLINE & MULTILINGUAL",
        title: "100% Offline & Private.<br>5 Languages Built Right In",
        subtitle: "Everything runs locally inside the macOS App Sandbox—no cloud uploads, no extra permissions.",
        highlights: [
          { icon: "shield", title: "On-Device Privacy by Design", desc: "Zero data collection and zero network uploads. No Accessibility or Screen Recording access needed." },
          { icon: "globe", title: "5 Languages + OCR Priority Sync", desc: "English, Japanese, Simplified & Traditional Chinese, and Korean—switch instantly without restarting." },
          { icon: "sliders", title: "Tailored to Your Workspace", desc: "Record custom shortcuts, toggle drag or clipboard tabs, and choose left or right screen edge." },
        ],
      },
    },
    ui: {
      source: "Source",
      preview: "Preview",
      copyAndClose: "Copy & Close (⏎)",
      tableStatus: "Table 4×3",
      docStatus: "Text Blocks: 6",
      dropTabTargeted: "Drop to\nOCR",
      dropTabClipboard: "Click to\nOCR",
      dragFileName: "Q4_Revenue_Summary.png",
      desktopAppTitle: "Reports — Q4 Overview",
      settingsWindowTitle: "OCRft Settings",
      langTitle: "Language",
      langDesc: "Choose the display language and preferred OCR recognition language. Changes apply immediately without restarting.",
      langLabel: "Language",
      langValue: "English",
      hotkeyTitle: "Global Shortcut",
      hotkeyDesc: "Press the shortcut from any app to bring the drawer to the front and automatically run OCR on a new clipboard image.",
      hotkeyAction: "Show Drawer & Auto-Analyze",
      hotkeyReset: "Reset to Default (⌥⇧O)",
      hotkeyClear: "Clear (Disable)",
      hotkeyHint: "Tip: Click to record a new shortcut. At least one of ⌘, ⌥, or ⌃ is required.",
      dropTabTitle: "Screen Edge Tab",
      dropTabDesc: "Shows a tab at the screen edge when you start dragging an image in another app or copy an image such as a screenshot.",
      dropTabEnableDrag: "Enable Screen Edge Drop Tab",
      dropTabEnableClip: "Show Edge Tab When Clipboard Image Is Detected",
      dropTabClipDesc: "When a screenshot (⌘⌃⇧4) or copied image is detected, shows a launch tab for 5 seconds; click it to start OCR.",
      dropTabPosition: "Position",
      edgeLeft: "Left",
      edgeRight: "Right",
      sampleTableTitle: "Q4 Revenue Summary",
      sampleCols: ["Division", "Revenue", "YoY"],
      sampleRows: [
        ["Product Core", "$1.42M", "+18.4%"],
        ["Enterprise", "$2.18M", "+24.1%"],
        ["Global Sales", "$864K", "+31.0%"],
      ],
      sampleMarkdown: `## Q4 Revenue Summary\n\n| Division | Revenue | YoY |\n| --- | --- | --- |\n| Product Core | $1.42M | +18.4% |\n| Enterprise | $2.18M | +24.1% |\n| Global Sales | $864K | +31.0% |`,
      previewDocTitle: "Release Readiness Checklist",
      previewDocIntro: "Refine extracted meeting notes or specs <strong>directly in the rendered preview</strong> before copying clean output.",
      previewBullets: [
        "Accurate on-device table, heading & list layout recognition",
        "Format headings, bold, code & links with one-click toolbar",
        "Auto-synced back to clean <code>Markdown</code> and <code>HTML</code>",
      ],
      previewQuote: "All OCR processing stays 100% offline on your Mac.",
      toolbarHeading: "H2",
    },
  },

  "zh-Hans": {
    htmlLang: "zh-Hans",
    brandTag: "macOS 菜单栏离线 OCR",
    menuTime: "12月4日 周五 14:20",
    slides: {
      structured: {
        badge: "STRUCTURED OCR",
        title: "表格与排版完整保留。<br>图片一键转为 Markdown",
        subtitle: "基于 Apple Vision 的本地高精度 OCR，自动还原表格、标题、列表与段落结构。",
        highlights: [
          { icon: "table", title: "智能识别表格与文档层级", desc: "精准解析行列与排版结构，生成整洁可直接粘贴的 Markdown 或 HTML。" },
          { icon: "box", title: "原图识别框叠加核对", desc: "在原图上直观显示文字识别区域，一眼确认提取是否完整。" },
          { icon: "copy", title: "复制并关闭 (⏎)", desc: "按下回车即复制到剪贴板并收起面板，丝滑回到当前工作。" },
        ],
      },
      preview: {
        badge: "RICH TEXT PREVIEW",
        title: "所见即所得预览编辑，<br>排版完成即刻复制",
        subtitle: "在 Markdown / HTML 源码模式与富文本预览模式之间一键切换。",
        highlights: [
          { icon: "eye", title: "便捷富文本工具栏", desc: "支持标题、粗体、斜体、删除线、行内代码、列表、引用与链接编辑。" },
          { icon: "sync", title: "与源码自动双向同步", desc: "预览中的修改会即时回写为干净的 Markdown 或 HTML 源码。" },
          { icon: "format", title: "⌘1–3 极速切换三种格式", desc: "随时在 Markdown、HTML 与纯文本间切换并保留编辑内容。" },
        ],
      },
      triggers: {
        badge: "QUICK WORKFLOW",
        title: "拖放、截图、快捷键。<br>不打断思路的极速 OCR",
        subtitle: "在任意应用中单步触发文字识别，无需频繁切换窗口。",
        cards: [
          { key: "⌥⇧O", title: "全局快捷键", desc: "随时唤出浮动面板，并自动识别剪贴板中的最新图片。" },
          { key: "DRAG", title: "屏幕边缘拖放标签", desc: "从访达或浏览器拖动图片时自动滑出，拖入即刻开始识别。" },
          { key: "⌘⌃⇧4", title: "剪贴板图片启动标签", desc: "检测到截图或图片复制时显示 5 秒启动标签，轻点即可识别。" },
        ],
      },
      settings: {
        badge: "OFFLINE & MULTILINGUAL",
        title: "100% 本地离线运行。<br>5 种语言免重启即时切换",
        subtitle: "所有处理均在 Mac 本地完成，符合 App Sandbox 规范，无需多余权限。",
        highlights: [
          { icon: "shield", title: "隐私优先，零数据上传", desc: "不收集任何数据、不上传图片，无需辅助功能或录屏权限。" },
          { icon: "globe", title: "5 种界面语言联动 OCR 优先级", desc: "支持简中、繁中、日语、英语与韩语，切换后无需重启立即生效。" },
          { icon: "sliders", title: "高度可定制的触发方式", desc: "自定义全局快捷键、独立开关拖放/剪贴板标签及左右屏幕位置。" },
        ],
      },
    },
    ui: {
      source: "源码",
      preview: "预览",
      copyAndClose: "复制并关闭 (⏎)",
      tableStatus: "表格 4×3",
      docStatus: "文本块: 6",
      dropTabTargeted: "拖放以\nOCR",
      dropTabClipboard: "点击以\nOCR",
      dragFileName: "Q4_季度营收汇总.png",
      desktopAppTitle: "文档 — Q4 季度报告",
      settingsWindowTitle: "OCRft 设置",
      langTitle: "显示语言",
      langDesc: "选择应用的显示语言和 OCR 识别优先语言。更改无需重启即可生效。",
      langLabel: "语言",
      langValue: "简体中文",
      hotkeyTitle: "全局快捷键",
      hotkeyDesc: "在任意应用中按下快捷键即可置顶显示抽屉，并自动识别剪贴板中的新图像。",
      hotkeyAction: "显示抽屉并自动解析",
      hotkeyReset: "恢复默认 (⌥⇧O)",
      hotkeyClear: "清除（停用）",
      hotkeyHint: "提示：点击以录制新快捷键，需包含 ⌘、⌥ 或 ⌃ 中的至少一个修饰键。",
      dropTabTitle: "屏幕边缘标签",
      dropTabDesc: "在其他应用开始拖动图片或检测到截图等图片复制时，在屏幕边缘显示标签。",
      dropTabEnableDrag: "启用屏幕边缘拖放标签",
      dropTabEnableClip: "检测到剪贴板图像时显示边缘标签",
      dropTabClipDesc: "检测到 ⌘⌃⇧4 截图或图片复制时显示启动标签 5 秒，点击即可开始 OCR。",
      dropTabPosition: "显示位置",
      edgeLeft: "左侧",
      edgeRight: "右侧",
      sampleTableTitle: "Q4 部门业绩汇总",
      sampleCols: ["部门", "营收", "同比"],
      sampleRows: [
        ["产品研发", "¥1,420万", "+18.4%"],
        ["企业服务", "¥2,185万", "+24.1%"],
        ["海外业务", "¥864万", "+31.0%"],
      ],
      sampleMarkdown: `## Q4 部门业绩汇总\n\n| 部门 | 营收 | 同比 |\n| --- | --- | --- |\n| 产品研发 | ¥1,420万 | +18.4% |\n| 企业服务 | ¥2,185万 | +24.1% |\n| 海外业务 | ¥864万 | +31.0% |`,
      previewDocTitle: "发布前核对清单",
      previewDocIntro: "可直接在<strong>渲染预览界面</strong>微调会议纪要或技术文档排版，完成后一键复制。",
      previewBullets: [
        "基于 Apple Vision 的本地表格、标题与列表识别",
        "通过工具栏快速调整标题、粗体、代码与链接",
        "自动同步生成整洁的 <code>Markdown</code> 与 <code>HTML</code>",
      ],
      previewQuote: "所有 OCR 处理均在您的 Mac 本地离线完成。",
      toolbarHeading: "H2",
    },
  },

  "zh-Hant": {
    htmlLang: "zh-Hant",
    brandTag: "macOS 選單列離線 OCR",
    menuTime: "12月4日 週五 14:20",
    slides: {
      structured: {
        badge: "STRUCTURED OCR",
        title: "表格與排版完整保留。<br>圖片一鍵轉為 Markdown",
        subtitle: "採用 Apple Vision 本機高精度 OCR，自動還原表格、標題、清單與段落結構。",
        highlights: [
          { icon: "table", title: "智慧辨識表格與文件層級", desc: "精準解析欄列與排版結構，輸出乾淨可直接貼上的 Markdown 或 HTML。" },
          { icon: "box", title: "原圖辨識框疊加檢視", desc: "於原圖上即時顯示文字辨識框，一眼確認辨識是否完整。" },
          { icon: "copy", title: "複製並關閉 (⏎)", desc: "按下 Return 立即複製到剪貼簿並收合面板，順暢回到工作流程。" },
        ],
      },
      preview: {
        badge: "RICH TEXT PREVIEW",
        title: "所見即所得預覽編輯，<br>整理完畢即刻複製",
        subtitle: "在 Markdown / HTML 原始碼模式與富文本預覽模式間一鍵切換。",
        highlights: [
          { icon: "eye", title: "直覺富文本工具列", desc: "支援標題、粗體、斜體、刪除線、行內程式碼、清單、引用與連結編輯。" },
          { icon: "sync", title: "與原始碼自動同步", desc: "預覽中的調整會自動同步回整潔的 Markdown 或 HTML 原始碼。" },
          { icon: "format", title: "⌘1–3 快速切換三種格式", desc: "隨時於 Markdown、HTML 與純文字間切換並保留編輯內容。" },
        ],
      },
      triggers: {
        badge: "QUICK WORKFLOW",
        title: "拖放、截圖、快速鍵。<br>不中斷工作流程的極速 OCR",
        subtitle: "在任意 App 中單一步驟即可開始辨識，不搶佔視窗焦點。",
        cards: [
          { key: "⌥⇧O", title: "全域快速鍵", desc: "隨時喚出浮動面板，並自動辨識剪貼簿中的最新圖片。" },
          { key: "DRAG", title: "螢幕邊緣拖放標籤", desc: "從 Finder 或瀏覽器拖曳圖片時自動滑出，放開立即辨識。" },
          { key: "⌘⌃⇧4", title: "剪貼簿圖片啟動標籤", desc: "偵測到截圖或拷貝圖片時顯示 5 秒啟動標籤，點擊立即辨識。" },
        ],
      },
      settings: {
        badge: "OFFLINE & MULTILINGUAL",
        title: "100% 本機離線運作。<br>5 種語言免重啟即時切換",
        subtitle: "所有運算皆於 Mac 本機完成，完整符合 App Sandbox 規範，無需額外權限。",
        highlights: [
          { icon: "shield", title: "隱私優先，零資料上傳", desc: "不收集資料、不上傳圖片，無需輔助使用或螢幕錄製權限。" },
          { icon: "globe", title: "5 種介面語言連動 OCR 優先序", desc: "支援繁中、簡中、日語、英語與韓語，切換後無需重新啟動即生效。" },
          { icon: "sliders", title: "彈性自訂操作方式", desc: "自訂全域快速鍵、分別開關拖放／剪貼簿標籤及左右螢幕位置。" },
        ],
      },
    },
    ui: {
      source: "原始碼",
      preview: "預覽",
      copyAndClose: "複製並關閉 (⏎)",
      tableStatus: "表格 4×3",
      docStatus: "文字區塊: 6",
      dropTabTargeted: "拖放以\nOCR",
      dropTabClipboard: "點擊以\nOCR",
      dragFileName: "Q4_季度營收摘要.png",
      desktopAppTitle: "文件 — Q4 季度報告",
      settingsWindowTitle: "OCRft 設定",
      langTitle: "顯示語言",
      langDesc: "選擇 App 的顯示語言與 OCR 辨識優先語言。變更無需重新啟動即可生效。",
      langLabel: "語言",
      langValue: "繁體中文",
      hotkeyTitle: "全域快速鍵",
      hotkeyDesc: "在任意 App 中按下快速鍵即可顯示面板，並自動辨識剪貼簿中的新圖片。",
      hotkeyAction: "顯示面板並自動解析",
      hotkeyReset: "重設為預設值 (⌥⇧O)",
      hotkeyClear: "清除（停用）",
      hotkeyHint: "提示：點擊以錄製新快速鍵，需包含 ⌘、⌥ 或 ⌃ 中至少一個修飾鍵。",
      dropTabTitle: "螢幕邊緣標籤",
      dropTabDesc: "在其他 App 開始拖曳圖片或偵測到截圖等圖片拷貝時，於螢幕邊緣顯示標籤。",
      dropTabEnableDrag: "啟用螢幕邊緣拖放標籤",
      dropTabEnableClip: "偵測到剪貼簿圖片時顯示邊緣標籤",
      dropTabClipDesc: "偵測到 ⌘⌃⇧4 截圖或圖片拷貝時顯示啟動標籤 5 秒，點擊即可開始 OCR。",
      dropTabPosition: "顯示位置",
      edgeLeft: "左側",
      edgeRight: "右側",
      sampleTableTitle: "Q4 部門業績摘要",
      sampleCols: ["部門", "營收", "年增率"],
      sampleRows: [
        ["產品研發", "NT$1,420萬", "+18.4%"],
        ["企業服務", "NT$2,185萬", "+24.1%"],
        ["海外業務", "NT$864萬", "+31.0%"],
      ],
      sampleMarkdown: `## Q4 部門業績摘要\n\n| 部門 | 營收 | 年增率 |\n| --- | --- | --- |\n| 產品研發 | NT$1,420萬 | +18.4% |\n| 企業服務 | NT$2,185萬 | +24.1% |\n| 海外業務 | NT$864萬 | +31.0% |`,
      previewDocTitle: "發佈前確認清單",
      previewDocIntro: "可直接在<strong>渲染預覽畫面</strong>微調會議紀錄或規格文件，完成後一鍵複製。",
      previewBullets: [
        "透過 Apple Vision 本機辨識表格、標題與清單結構",
        "使用工具列快速套用標題、粗體、程式碼與連結",
        "自動同步回乾淨的 <code>Markdown</code> 與 <code>HTML</code>",
      ],
      previewQuote: "所有 OCR 運算皆在您的 Mac 本機離線完成。",
      toolbarHeading: "H2",
    },
  },

  ko: {
    htmlLang: "ko",
    brandTag: "오프라인 macOS 메뉴 막대 OCR",
    menuTime: "12월 4일 (금) 14:20",
    slides: {
      structured: {
        badge: "STRUCTURED OCR",
        title: "표와 레이아웃 그대로.<br>이미지를 즉시 Markdown으로",
        subtitle: "Apple Vision 기반 온디바이스 OCR로 표·제목·목록·단락 구조를 깔끔하게 보존합니다.",
        highlights: [
          { icon: "table", title: "표·제목·목록 자동 구조화", desc: "행과 열의 배치를 분석해 바로 붙여넣을 수 있는 Markdown 표와 HTML로 변환." },
          { icon: "box", title: "바운딩 박스 오버레이 확인", desc: "원본 이미지 위에 인식 영역을 표시해 누락 없이 결과를 검증할 수 있습니다." },
          { icon: "copy", title: "복사 후 닫기 (⏎)", desc: "Enter 키 한 번으로 클립보드에 복사하고 패널을 닫아 바로 작업에 복귀." },
        ],
      },
      preview: {
        badge: "RICH TEXT PREVIEW",
        title: "미리보기에서 바로 편집하고<br>깔끔하게 복사",
        subtitle: "Markdown / HTML 소스 편집과 렌더링 미리보기 편집을 클릭 한 번으로 전환합니다.",
        highlights: [
          { icon: "eye", title: "직관적인 리치 텍스트 툴바", desc: "제목, 굵게, 기울임꼴, 취소선, 인라인 코드, 목록, 인용구, 링크 편집을 지원." },
          { icon: "sync", title: "소스 텍스트 자동 동기화", desc: "미리보기에서 수정한 내용이 Markdown / HTML 소스에 자동으로 반영됩니다." },
          { icon: "format", title: "⌘1–3으로 출력 형식 즉시 전환", desc: "Markdown, HTML, 일반 텍스트를 편집 내용을 유지한 채 언제든 전환." },
        ],
      },
      triggers: {
        badge: "QUICK WORKFLOW",
        title: "드래그·스크린샷·단축키로<br>흐름을 끊지 않는 즉시 OCR",
        subtitle: "어느 앱에서 작업 중이든 창 포커스를 뺏지 않고 한 번의 동작으로 분석을 시작합니다.",
        cards: [
          { key: "⌥⇧O", title: "전역 단축키", desc: "어느 앱에서든 단축키로 패널을 열고 클립보드의 최신 이미지를 자동 분석." },
          { key: "DRAG", title: "화면 가장자리 드롭 탭", desc: "Finder나 브라우저에서 이미지를 드래그하면 가장자리에 탭이 나타나 즉시 OCR." },
          { key: "⌘⌃⇧4", title: "클립보드 감지 실행 탭", desc: "스크린샷이나 이미지 복사 시 5초간 실행 탭이 표시되어 클릭 한 번으로 시작." },
        ],
      },
      settings: {
        badge: "OFFLINE & MULTILINGUAL",
        title: "100% 오프라인 동작.<br>5개 언어 재시작 없이 즉시 전환",
        subtitle: "모든 처리는 Mac 내부 App Sandbox에서 완결되며 별도의 권한이 필요하지 않습니다.",
        highlights: [
          { icon: "shield", title: "완전 오프라인 · 개인정보 보호", desc: "외부 서버 전송 없음, 데이터 수집 없음. 손쉬운 사용이나 화면 기록 권한 불필요." },
          { icon: "globe", title: "5개 언어 UI 및 OCR 우선 언어 연동", desc: "한국어·일본어·영어·중국어(간체/번체) 지원. 설정 변경 시 재시작 없이 즉시 반영." },
          { icon: "sliders", title: "작업 환경에 맞춘 세밀한 설정", desc: "단축키 녹화 변경, 드롭/클립보드 탭 개별 ON/OFF, 좌우 표시 위치 설정 가능." },
        ],
      },
    },
    ui: {
      source: "소스",
      preview: "미리보기",
      copyAndClose: "복사 후 닫기 (⏎)",
      tableStatus: "표 4×3",
      docStatus: "텍스트 블록: 6",
      dropTabTargeted: "놓아서\nOCR",
      dropTabClipboard: "클릭하여\nOCR",
      dragFileName: "Q4_실적요약.png",
      desktopAppTitle: "문서 — Q4 분기 보고서",
      settingsWindowTitle: "OCRft 설정",
      langTitle: "표시 언어",
      langDesc: "앱 표시 언어와 OCR 인식 우선 언어를 선택합니다. 변경 사항은 재시작 없이 즉시 적용됩니다.",
      langLabel: "언어",
      langValue: "한국어",
      hotkeyTitle: "전역 단축키",
      hotkeyDesc: "어떤 앱에서 작업 중이든 단축키를 누르면 패널이 나타나고 클립보드의 새 이미지를 자동으로 OCR 분석합니다.",
      hotkeyAction: "패널 표시 및 자동 분석",
      hotkeyReset: "기본값으로 복원 (⌥⇧O)",
      hotkeyClear: "지우기 (비활성화)",
      hotkeyHint: "팁: 클릭하여 새 단축키를 설정하세요. ⌘, ⌥, ⌃ 중 하나 이상의 보조 키가 필요합니다.",
      dropTabTitle: "화면 가장자리 탭",
      dropTabDesc: "다른 앱에서 이미지 드래그를 시작하거나 스크린샷 등 이미지 복사가 감지되면 화면 가장자리에 탭을 표시합니다.",
      dropTabEnableDrag: "화면 가장자리 드롭 탭 활성화",
      dropTabEnableClip: "클립보드 이미지 감지 시 가장자리 탭 표시",
      dropTabClipDesc: "⌘⌃⇧4 캡처나 이미지 복사가 감지되면 5초간 실행 탭을 표시하며 클릭 시 OCR을 시작합니다.",
      dropTabPosition: "표시 위치",
      edgeLeft: "왼쪽",
      edgeRight: "오른쪽",
      sampleTableTitle: "Q4 부문별 실적 요약",
      sampleCols: ["부문", "매출", "전년 대비"],
      sampleRows: [
        ["제품 개발", "₩14.2억", "+18.4%"],
        ["엔터프라이즈", "₩21.8억", "+24.1%"],
        ["글로벌 사업", "₩8.6억", "+31.0%"],
      ],
      sampleMarkdown: `## Q4 부문별 실적 요약\n\n| 부문 | 매출 | 전년 대비 |\n| --- | --- | --- |\n| 제품 개발 | ₩14.2억 | +18.4% |\n| 엔터프라이즈 | ₩21.8억 | +24.1% |\n| 글로벌 사업 | ₩8.6억 | +31.0% |`,
      previewDocTitle: "릴리스 점검 체크리스트",
      previewDocIntro: "오프라인 OCR로 추출한 회의록이나 문서를 <strong>미리보기 화면에서 바로</strong> 다듬어 복사할 수 있습니다.",
      previewBullets: [
        "Apple Vision 기반 고정밀 표·제목·목록 구조 인식",
        "툴바로 제목·굵게·코드·링크를 즉시 편집",
        "<code>Markdown</code> 및 <code>HTML</code> 소스에 자동 동기화",
      ],
      previewQuote: "모든 문자 인식 처리는 사용자의 Mac 내부에서만 오프라인으로 실행됩니다.",
      toolbarHeading: "H2",
    },
  },
};

/**
 * インストール済みの Google Chrome / Chromium 実行ファイルパスを検出する
 * @returns 見つかった実行ファイルの絶対パス
 */
function resolveChromeBinary() {
  for (const candidate of CHROME_CANDIDATES) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  throw new Error(
    "Google Chrome が見つかりませんでした。/Applications/Google Chrome.app をインストールしてください。"
  );
}

/**
 * アプリアイコン PNG を Base64 data URI 文字列として読み込む
 * @returns data:image/png;base64,... 形式の文字列
 */
function loadAppIconDataURI() {
  const iconPath = path.join(
    ROOT_DIR,
    "OCRft",
    "Assets.xcassets",
    "AppIcon.appiconset",
    "icon_256x256.png"
  );
  const buffer = fs.readFileSync(iconPath);
  return `data:image/png;base64,${buffer.toString("base64")}`;
}

/**
 * HTML エスケープ処理を行う
 * @param value - エスケープ対象の文字列
 * @returns エスケープ済み文字列
 */
function escapeHTML(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

/**
 * 特徴カード用のインライン SVG アイコンを返す
 * @param name - アイコン識別子
 * @returns SVG マークアップ文字列
 */
function featureIconSVG(name) {
  const icons = {
    table: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M3 10h18M9 10v10M15 10v10"/></svg>`,
    box: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8V6a2 2 0 0 1 2-2h2M4 16v2a2 2 0 0 0 2 2h2M16 4h2a2 2 0 0 1 2 2v2M16 20h2a2 2 0 0 0 2-2v-2"/><rect x="8" y="8.5" width="8" height="3" rx="1"/><rect x="8" y="13.5" width="5.5" height="2.5" rx="1"/></svg>`,
    copy: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>`,
    eye: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.8-6.5 10-6.5S22 12 22 12s-3.8 6.5-10 6.5S2 12 2 12Z"/><circle cx="12" cy="12" r="3"/></svg>`,
    sync: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 0 0-15.4-6.3L3 8"/><path d="M3 3v5h5"/><path d="M3 12a9 9 0 0 0 15.4 6.3L21 16"/><path d="M16 16h5v5"/></svg>`,
    format: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M7 8l-4 4 4 4"/><path d="M17 8l4 4-4 4"/><path d="M14 4l-4 16"/></svg>`,
    shield: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l7 3v5c0 4.6-3 8.5-7 10-4-1.5-7-5.4-7-10V6l7-3Z"/><path d="M9 12.2l2 2 4-4.2"/></svg>`,
    globe: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/></svg>`,
    sliders: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16M4 17h16"/><circle cx="9" cy="7" r="2.2" fill="white"/><circle cx="15" cy="17" r="2.2" fill="white"/></svg>`,
  };
  return icons[name] ?? icons.table;
}

/**
 * 全スライド共通のベース CSS を返す
 * @returns CSS スタイル文字列
 */
function buildBaseCSS() {
  return `
    * { box-sizing: border-box; }
    html, body {
      margin: 0;
      padding: 0;
      width: ${VIEWPORT_WIDTH}px;
      height: ${VIEWPORT_HEIGHT}px;
      overflow: hidden;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", "Hiragino Sans", "PingFang SC", "PingFang TC", "Apple SD Gothic Neo", sans-serif;
      color: #0f172a;
      -webkit-font-smoothing: antialiased;
    }

    /* 背景キャンバス（コバルトブルー基調の上品なグラデーション） */
    .canvas {
      position: relative;
      width: 100%;
      height: 100%;
      background:
        radial-gradient(circle at 86% 14%, rgba(37, 99, 235, 0.22) 0%, rgba(37, 99, 235, 0) 44%),
        radial-gradient(circle at 12% 88%, rgba(56, 189, 248, 0.20) 0%, rgba(56, 189, 248, 0) 48%),
        linear-gradient(135deg, #eef4ff 0%, #f8fbff 48%, #e4eeff 100%);
      display: flex;
      flex-direction: column;
    }

    /* macOS トップメニューバー再現 */
    .macos-menubar {
      height: 30px;
      padding: 0 18px;
      background: rgba(255, 255, 255, 0.72);
      backdrop-filter: blur(18px);
      border-bottom: 1px solid rgba(15, 23, 42, 0.08);
      display: flex;
      align-items: center;
      justify-content: space-between;
      font-size: 12.5px;
      font-weight: 500;
      color: #1e293b;
      z-index: 20;
      flex-shrink: 0;
    }
    .menubar-left, .menubar-right {
      display: flex;
      align-items: center;
      gap: 16px;
    }
    .apple-mark {
      font-size: 14px;
      font-weight: 700;
      letter-spacing: -0.02em;
    }
    .menubar-app-name {
      font-weight: 700;
    }
    .menubar-muted {
      color: #475569;
    }
    .ocrft-status-item {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 28px;
      height: 22px;
      border-radius: 5px;
      background: rgba(27, 90, 224, 0.14);
      border: 1px solid rgba(27, 90, 224, 0.28);
      color: #154cc6;
    }
    .ocrft-status-item svg {
      width: 15px;
      height: 15px;
    }

    /* 2カラムメインレイアウト（左：コピー＋特徴、右：実物UIステージ） */
    .layout {
      flex: 1;
      display: grid;
      grid-template-columns: 560px 1fr;
      gap: 36px;
      padding: 46px 64px 44px;
      align-items: center;
      position: relative;
    }

    .copy-column {
      display: flex;
      flex-direction: column;
      gap: 20px;
      z-index: 5;
    }

    .brand-pill {
      display: inline-flex;
      align-items: center;
      gap: 10px;
      align-self: flex-start;
      padding: 6px 14px 6px 8px;
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.85);
      border: 1px solid rgba(27, 90, 224, 0.16);
      box-shadow: 0 4px 16px rgba(15, 23, 42, 0.05);
    }
    .brand-pill img {
      width: 26px;
      height: 26px;
      border-radius: 6px;
    }
    .brand-pill-name {
      font-size: 13.5px;
      font-weight: 700;
      color: #0f172a;
    }
    .brand-pill-sep {
      color: #cbd5e1;
    }
    .brand-pill-tag {
      font-size: 12.5px;
      font-weight: 600;
      color: #1b5ae0;
    }

    .slide-title {
      margin: 0;
      font-size: 38px;
      line-height: 1.24;
      font-weight: 800;
      letter-spacing: -0.025em;
      color: #0b132b;
    }

    .slide-subtitle {
      margin: 0;
      font-size: 17px;
      line-height: 1.6;
      color: #475569;
      font-weight: 500;
    }

    /* 左側のハイライトカード一覧 */
    .highlight-list {
      display: flex;
      flex-direction: column;
      gap: 14px;
      margin-top: 8px;
    }
    .highlight-card {
      display: flex;
      align-items: flex-start;
      gap: 14px;
      padding: 15px 18px;
      border-radius: 16px;
      background: rgba(255, 255, 255, 0.82);
      border: 1px solid rgba(15, 23, 42, 0.08);
      box-shadow: 0 8px 24px rgba(15, 23, 42, 0.04);
    }
    .highlight-icon {
      width: 38px;
      height: 38px;
      border-radius: 10px;
      background: linear-gradient(135deg, #2264ec 0%, #154cc6 100%);
      color: #ffffff;
      display: flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
      box-shadow: 0 4px 12px rgba(27, 90, 224, 0.25);
    }
    .highlight-icon svg {
      width: 20px;
      height: 20px;
    }
    .highlight-key {
      min-width: 66px;
      height: 36px;
      padding: 0 10px;
      border-radius: 10px;
      background: linear-gradient(135deg, #2264ec 0%, #154cc6 100%);
      color: #ffffff;
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 13px;
      font-weight: 700;
      display: flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
      box-shadow: 0 4px 12px rgba(27, 90, 224, 0.25);
    }
    .highlight-title {
      font-size: 15px;
      font-weight: 700;
      color: #0f172a;
      margin: 0 0 3px;
    }
    .highlight-desc {
      font-size: 13px;
      line-height: 1.5;
      color: #475569;
      margin: 0;
    }

    /* 右側のアプリ UI ステージ */
    .stage-column {
      position: relative;
      display: flex;
      align-items: center;
      justify-content: center;
      height: 100%;
    }

    /* 背景のうっすらしたダミーワークスペースウィンドウ */
    .bg-workspace-window {
      position: absolute;
      left: 6px;
      top: 46px;
      width: 500px;
      height: 580px;
      border-radius: 14px;
      background: rgba(255, 255, 255, 0.65);
      border: 1px solid rgba(15, 23, 42, 0.09);
      box-shadow: 0 24px 60px rgba(15, 23, 42, 0.08);
      overflow: hidden;
      backdrop-filter: blur(12px);
    }
    .window-titlebar {
      height: 36px;
      padding: 0 14px;
      background: rgba(248, 250, 252, 0.92);
      border-bottom: 1px solid rgba(15, 23, 42, 0.08);
      display: flex;
      align-items: center;
      gap: 8px;
      position: relative;
    }
    .traffic-lights {
      display: flex;
      gap: 7px;
    }
    .dot { width: 11px; height: 11px; border-radius: 50%; }
    .dot.red { background: #ff5f57; }
    .dot.yellow { background: #febc2e; }
    .dot.green { background: #28c840; }
    .window-title-text {
      position: absolute;
      left: 50%;
      transform: translateX(-50%);
      font-size: 12.5px;
      font-weight: 600;
      color: #334155;
    }

    /* OCRft メインドロワー（実寸比率 440x640 を基準に少し拡大して見やすく配置） */
    .ocrft-drawer {
      position: relative;
      width: 520px;
      height: 736px;
      background: #f5f6f8;
      border-radius: 16px;
      border: 1px solid rgba(15, 23, 42, 0.14);
      box-shadow:
        0 32px 72px rgba(15, 23, 42, 0.22),
        0 8px 20px rgba(15, 23, 42, 0.08),
        inset 0 1px 0 rgba(255, 255, 255, 0.9);
      padding: 14px 16px 16px;
      display: flex;
      flex-direction: column;
      gap: 13px;
      z-index: 10;
    }

    .drawer-header {
      display: flex;
      align-items: center;
      justify-content: flex-end;
      gap: 10px;
      height: 24px;
      color: #475569;
    }
    .drawer-header-btn {
      width: 24px;
      height: 24px;
      border-radius: 6px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      color: #475569;
    }
    .drawer-header-btn svg { width: 15px; height: 15px; }
    .drawer-header-sep {
      width: 1px;
      height: 14px;
      background: rgba(15, 23, 42, 0.14);
      margin: 0 2px;
    }

    /* ImageOverlayPreview 再現 */
    .image-overlay-box {
      height: 246px;
      border-radius: 11px;
      background: #ffffff;
      border: 1px solid rgba(15, 23, 42, 0.12);
      padding: 12px;
      display: flex;
      align-items: center;
      justify-content: center;
      position: relative;
      overflow: hidden;
    }
    .scanned-sheet {
      width: 100%;
      height: 100%;
      background: #fcfdff;
      border: 1px solid #e2e8f0;
      border-radius: 7px;
      padding: 14px 16px;
      position: relative;
      display: flex;
      flex-direction: column;
      gap: 10px;
      box-shadow: 0 2px 8px rgba(15, 23, 42, 0.04);
    }
    .bbox {
      position: relative;
      background: rgba(27, 90, 224, 0.08);
      border: 1.2px solid rgba(27, 90, 224, 0.68);
      border-radius: 2px;
      padding: 2px 6px;
    }
    .sheet-title {
      font-size: 14px;
      font-weight: 700;
      color: #0f172a;
      display: inline-block;
      align-self: flex-start;
    }
    .sheet-table {
      width: 100%;
      border-collapse: separate;
      border-spacing: 5px 5px;
      font-size: 11.5px;
    }
    .sheet-table th {
      text-align: left;
      font-weight: 700;
      color: #1e293b;
      background: rgba(27, 90, 224, 0.11);
      border: 1.2px solid rgba(27, 90, 224, 0.72);
      padding: 5px 8px;
      border-radius: 2px;
    }
    .sheet-table td {
      color: #334155;
      background: rgba(27, 90, 224, 0.06);
      border: 1.1px solid rgba(27, 90, 224, 0.58);
      padding: 5px 8px;
      border-radius: 2px;
    }
    .sheet-table td:last-child, .sheet-table th:last-child {
      text-align: right;
    }
    .plain-sheet-table {
      width: 100%;
      border-collapse: collapse;
      font-size: 11.5px;
    }
    .plain-sheet-table th {
      text-align: left;
      font-weight: 700;
      color: #1e293b;
      background: #f1f5f9;
      border-bottom: 1.5px solid #cbd5e1;
      padding: 6px 8px;
    }
    .plain-sheet-table td {
      color: #334155;
      border-bottom: 1px solid #e2e8f0;
      padding: 6px 8px;
    }
    .plain-sheet-table td:last-child, .plain-sheet-table th:last-child {
      text-align: right;
    }

    /* 出力フォーマットセグメント（Markdown / HTML / Text） */
    .format-row {
      display: flex;
      align-items: center;
      gap: 10px;
    }
    .segmented {
      flex: 1;
      background: rgba(15, 23, 42, 0.07);
      border-radius: 8px;
      padding: 2.5px;
      display: grid;
      grid-template-columns: repeat(3, 1fr);
      gap: 2px;
    }
    .seg-item {
      text-align: center;
      font-size: 12.5px;
      font-weight: 600;
      color: #475569;
      padding: 5px 0;
      border-radius: 6px;
    }
    .seg-item.active {
      background: #ffffff;
      color: #0f172a;
      box-shadow: 0 1px 3px rgba(15, 23, 42, 0.12);
    }
    .shortcut-hint {
      font-size: 11px;
      color: #94a3b8;
      font-weight: 600;
    }

    /* 出力コード / プレビューカード */
    .output-box {
      flex: 1;
      background: #ffffff;
      border-radius: 10px;
      border: 1px solid rgba(15, 23, 42, 0.13);
      display: flex;
      flex-direction: column;
      overflow: hidden;
    }
    .mode-bar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 7px 10px;
      background: rgba(15, 23, 42, 0.025);
      border-bottom: 1px solid rgba(15, 23, 42, 0.09);
    }
    .mode-bar-label {
      font-size: 12px;
      font-weight: 600;
      color: #64748b;
    }
    .mode-btn-group {
      display: flex;
      gap: 6px;
    }
    .mode-btn {
      display: inline-flex;
      align-items: center;
      gap: 5px;
      padding: 4px 10px;
      border-radius: 6px;
      font-size: 11.5px;
      font-weight: 600;
      background: #ffffff;
      color: #334155;
      border: 1px solid rgba(15, 23, 42, 0.18);
      box-shadow: 0 1px 2px rgba(15, 23, 42, 0.05);
    }
    .mode-btn.active {
      background: #1b5ae0;
      color: #ffffff;
      border-color: #1b5ae0;
      box-shadow: none;
    }
    .mode-btn svg { width: 12px; height: 12px; }

    /* ソースエディタ */
    .source-editor {
      flex: 1;
      padding: 14px 16px;
      font-family: ui-monospace, "SF Mono", Menlo, Monaco, monospace;
      font-size: 12.5px;
      line-height: 1.72;
      color: #1e293b;
      white-space: pre-wrap;
      overflow: hidden;
    }
    .md-h { color: #1b5ae0; font-weight: 700; }
    .md-pipe { color: #94a3b8; }

    /* リッチテキスト書式ツールバー */
    .rt-toolbar {
      display: flex;
      align-items: center;
      gap: 4px;
      padding: 5px 10px;
      background: rgba(15, 23, 42, 0.018);
      border-bottom: 1px solid rgba(15, 23, 42, 0.09);
      font-size: 12px;
      color: #334155;
    }
    .rt-btn {
      height: 24px;
      min-width: 24px;
      padding: 0 6px;
      border-radius: 5px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      font-weight: 600;
    }
    .rt-btn.active {
      background: rgba(27, 90, 224, 0.14);
      color: #1b5ae0;
    }
    .rt-sep {
      width: 1px;
      height: 14px;
      background: rgba(15, 23, 42, 0.12);
      margin: 0 3px;
    }

    /* リッチテキストプレビュー本文 */
    .rt-body {
      flex: 1;
      padding: 14px 18px;
      font-size: 13px;
      line-height: 1.65;
      color: #1e293b;
      overflow: hidden;
    }
    .rt-body h2 {
      margin: 0 0 8px;
      font-size: 16.5px;
      font-weight: 700;
      color: #0f172a;
      padding-bottom: 5px;
      border-bottom: 1px solid #e2e8f0;
    }
    .rt-body p { margin: 0 0 10px; }
    .rt-body ul { margin: 0 0 10px; padding-left: 18px; }
    .rt-body li { margin-bottom: 4px; }
    .rt-body code {
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 11.5px;
      padding: 1px 5px;
      border-radius: 4px;
      background: #f1f5f9;
      border: 1px solid #e2e8f0;
      color: #1b5ae0;
    }
    .rt-body blockquote {
      margin: 8px 0 0;
      padding: 6px 12px;
      border-left: 3px solid #1b5ae0;
      background: #f8fafc;
      color: #475569;
      border-radius: 0 6px 6px 0;
      font-size: 12px;
    }

    /* フッター（ステータス＋コピーして閉じるボタン） */
    .drawer-footer {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding-top: 2px;
    }
    .footer-status {
      font-size: 12px;
      font-weight: 500;
      color: #64748b;
    }
    .primary-btn {
      padding: 7px 14px;
      border-radius: 7px;
      background: linear-gradient(180deg, #2b6ef3 0%, #1b5ae0 100%);
      color: #ffffff;
      font-size: 13px;
      font-weight: 600;
      box-shadow: 0 2px 6px rgba(27, 90, 224, 0.32);
    }

    /* スライド3：画面端ドロップタブのデスクトップ演出 */
    .desktop-stage {
      width: 720px;
      height: 670px;
      border-radius: 18px;
      background:
        radial-gradient(circle at 80% 25%, rgba(59, 130, 246, 0.25) 0%, transparent 50%),
        linear-gradient(145deg, #dce8ff 0%, #eff5ff 55%, #d6e4ff 100%);
      border: 1px solid rgba(15, 23, 42, 0.14);
      box-shadow: 0 28px 68px rgba(15, 23, 42, 0.18);
      position: relative;
      overflow: hidden;
    }
    .desktop-inner-menubar {
      height: 28px;
      background: rgba(255, 255, 255, 0.78);
      border-bottom: 1px solid rgba(15, 23, 42, 0.08);
      padding: 0 14px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      font-size: 11px;
      font-weight: 600;
      color: #334155;
    }
    .finder-mock {
      position: absolute;
      left: 34px;
      top: 66px;
      width: 470px;
      height: 410px;
      background: #ffffff;
      border-radius: 12px;
      border: 1px solid rgba(15, 23, 42, 0.12);
      box-shadow: 0 20px 44px rgba(15, 23, 42, 0.12);
      overflow: hidden;
    }
    .finder-body {
      padding: 18px;
      display: flex;
      flex-direction: column;
      gap: 12px;
    }
    .drag-ghost {
      position: absolute;
      left: 318px;
      top: 230px;
      width: 245px;
      background: rgba(255, 255, 255, 0.94);
      border-radius: 12px;
      border: 1.5px solid #1b5ae0;
      box-shadow: 0 20px 42px rgba(27, 90, 224, 0.26);
      padding: 12px;
      transform: rotate(-3deg);
      z-index: 12;
    }
    .drag-badge {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      font-size: 11px;
      font-weight: 700;
      color: #1b5ae0;
      margin-bottom: 6px;
    }
    .drag-path-svg {
      position: absolute;
      inset: 0;
      pointer-events: none;
      z-index: 11;
    }

    /* DropTabView.swift 忠実再現（右端配置・左側角丸16px） */
    .drop-tab {
      position: absolute;
      right: 0;
      width: 96px;
      height: 188px;
      border-radius: 20px 0 0 20px;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      gap: 11px;
      padding: 14px 10px;
      z-index: 15;
    }
    .drop-tab.targeted {
      top: 148px;
      background: linear-gradient(180deg, rgba(226, 238, 255, 0.96) 0%, rgba(212, 229, 255, 0.96) 100%);
      border: 2.5px solid #1b5ae0;
      border-right: none;
      box-shadow: -10px 14px 36px rgba(27, 90, 224, 0.26);
    }
    .drop-tab.clipboard {
      top: 392px;
      background: rgba(255, 255, 255, 0.92);
      border: 1.2px solid rgba(15, 23, 42, 0.16);
      border-right: none;
      box-shadow: -8px 12px 28px rgba(15, 23, 42, 0.12);
    }
    .drop-tab-circle {
      width: 46px;
      height: 46px;
      border-radius: 50%;
      display: flex;
      align-items: center;
      justify-content: center;
    }
    .drop-tab.targeted .drop-tab-circle {
      background: #1b5ae0;
      color: #ffffff;
    }
    .drop-tab.clipboard .drop-tab-circle {
      background: rgba(27, 90, 224, 0.14);
      color: #1b5ae0;
    }
    .drop-tab-circle svg { width: 22px; height: 22px; }
    .drop-tab-title {
      font-size: 12px;
      font-weight: 700;
      text-align: center;
      line-height: 1.3;
      white-space: pre-line;
      color: #1b5ae0;
    }
    .drop-tab.clipboard .drop-tab-title {
      color: #0f172a;
    }
    .drop-tab-sub {
      font-size: 10.5px;
      font-weight: 600;
      text-align: center;
      line-height: 1.3;
      white-space: pre-line;
      color: #64748b;
    }
    .hotkey-hud {
      position: absolute;
      left: 34px;
      bottom: 34px;
      padding: 12px 18px;
      border-radius: 14px;
      background: rgba(15, 23, 42, 0.86);
      color: #ffffff;
      display: flex;
      align-items: center;
      gap: 12px;
      box-shadow: 0 16px 36px rgba(15, 23, 42, 0.25);
      z-index: 15;
    }
    .hud-kbd {
      padding: 4px 10px;
      border-radius: 7px;
      background: rgba(255, 255, 255, 0.16);
      border: 1px solid rgba(255, 255, 255, 0.25);
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 14px;
      font-weight: 700;
    }
    .hud-text {
      font-size: 13px;
      font-weight: 600;
      color: #e2e8f0;
    }

    /* スライド4：SettingsView.swift 忠実再現（480x600 基準を 560x690 で表示） */
    .settings-window {
      width: 560px;
      background: #f5f6f8;
      border-radius: 16px;
      border: 1px solid rgba(15, 23, 42, 0.15);
      box-shadow:
        0 32px 72px rgba(15, 23, 42, 0.2),
        0 6px 18px rgba(15, 23, 42, 0.08);
      overflow: hidden;
      z-index: 10;
    }
    .settings-content {
      padding: 22px 24px 24px;
      display: flex;
      flex-direction: column;
      gap: 16px;
    }
    .settings-sec-title {
      font-size: 14.5px;
      font-weight: 700;
      color: #0f172a;
      margin: 0 0 4px;
    }
    .settings-sec-desc {
      font-size: 12px;
      line-height: 1.5;
      color: #64748b;
      margin: 0;
    }
    .settings-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      margin-top: 10px;
    }
    .settings-label {
      font-size: 13px;
      font-weight: 500;
      color: #1e293b;
    }
    .mac-select {
      width: 210px;
      height: 30px;
      padding: 0 12px;
      border-radius: 7px;
      background: #ffffff;
      border: 1px solid rgba(15, 23, 42, 0.18);
      box-shadow: 0 1px 2px rgba(15, 23, 42, 0.06);
      display: flex;
      align-items: center;
      justify-content: space-between;
      font-size: 13px;
      font-weight: 500;
      color: #0f172a;
    }
    .mac-select-arrows {
      width: 18px;
      height: 18px;
      border-radius: 4px;
      background: #1b5ae0;
      color: #ffffff;
      font-size: 10px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      font-weight: 700;
    }
    .recorder-box {
      min-width: 174px;
      height: 32px;
      padding: 0 14px;
      border-radius: 8px;
      background: #ffffff;
      border: 1.2px solid rgba(27, 90, 224, 0.45);
      box-shadow: 0 0 0 3px rgba(27, 90, 224, 0.1);
      display: flex;
      align-items: center;
      justify-content: center;
      font-family: ui-monospace, "SF Mono", Menlo, monospace;
      font-size: 14px;
      font-weight: 700;
      color: #0f172a;
    }
    .settings-btn-row {
      display: flex;
      justify-content: flex-end;
      gap: 10px;
      margin-top: 8px;
    }
    .mac-btn {
      padding: 5px 12px;
      border-radius: 6px;
      background: #ffffff;
      border: 1px solid rgba(15, 23, 42, 0.16);
      font-size: 12px;
      font-weight: 500;
      color: #334155;
      box-shadow: 0 1px 2px rgba(15, 23, 42, 0.05);
    }
    .mac-btn.disabled {
      color: #94a3b8;
      background: #f8fafc;
    }
    .settings-divider {
      height: 1px;
      background: rgba(15, 23, 42, 0.1);
      margin: 2px 0;
    }
    .mac-switch {
      width: 38px;
      height: 22px;
      border-radius: 999px;
      background: #1b5ae0;
      padding: 2px;
      display: flex;
      justify-content: flex-end;
      align-items: center;
      flex-shrink: 0;
    }
    .mac-switch-knob {
      width: 18px;
      height: 18px;
      border-radius: 50%;
      background: #ffffff;
      box-shadow: 0 1px 3px rgba(0, 0, 0, 0.25);
    }
    .edge-segmented {
      width: 164px;
      background: rgba(15, 23, 42, 0.08);
      border-radius: 7px;
      padding: 2px;
      display: grid;
      grid-template-columns: 1fr 1fr;
    }
    .edge-seg-item {
      text-align: center;
      font-size: 12px;
      font-weight: 600;
      padding: 4px 0;
      border-radius: 5px;
      color: #475569;
    }
    .edge-seg-item.active {
      background: #ffffff;
      color: #0f172a;
      box-shadow: 0 1px 2px rgba(15, 23, 42, 0.14);
    }
    .lang-chips {
      display: flex;
      flex-wrap: wrap;
      gap: 7px;
      margin-top: 6px;
    }
    .lang-chip {
      padding: 4px 10px;
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.85);
      border: 1px solid rgba(27, 90, 224, 0.22);
      font-size: 12px;
      font-weight: 600;
      color: #154cc6;
    }
  `;
}

/**
 * 共通の macOS メニューバー HTML を生成する
 * @param locale - 対象言語のローカライズオブジェクト
 * @returns メニューバーの HTML 文字列
 */
function buildMenuBarHTML(locale) {
  return `
    <div class="macos-menubar">
      <div class="menubar-left">
        <span class="apple-mark"></span>
        <span class="menubar-app-name">OCRft</span>
        <span class="menubar-muted">File</span>
        <span class="menubar-muted">Edit</span>
        <span class="menubar-muted">View</span>
        <span class="menubar-muted">Window</span>
      </div>
      <div class="menubar-right">
        <span class="ocrft-status-item" aria-label="OCRft">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">
            <path d="M5 7V5.5A1.5 1.5 0 0 1 6.5 4H9M5 17v1.5A1.5 1.5 0 0 0 6.5 20H9M15 4h2.5A1.5 1.5 0 0 1 19 5.5V7M15 20h2.5a1.5 1.5 0 0 0 1.5-1.5V17"/>
            <path d="M8.5 9.5h7M8.5 12.5h7M8.5 15.5h4.5"/>
          </svg>
        </span>
        <span class="menubar-muted">Wi-Fi</span>
        <span class="menubar-muted">100%</span>
        <span>${escapeHTML(locale.menuTime)}</span>
      </div>
    </div>
  `;
}

/**
 * ドロワー上部ヘッダー（5アイコン＋区切り線＋閉じるボタン）の HTML を生成する
 * @returns ドロワーヘッダー HTML
 */
function buildDrawerHeaderHTML() {
  return `
    <div class="drawer-header">
      <span class="drawer-header-btn">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z"/></svg>
      </span>
      <span class="drawer-header-btn">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="8" y="4" width="8" height="4" rx="1"/><path d="M8 6H6a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-2"/></svg>
      </span>
      <span class="drawer-header-btn">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18M8 6V4h8v2M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/></svg>
      </span>
      <span class="drawer-header-btn">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3h.1A1.7 1.7 0 0 0 10 3.1V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8v.1a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z"/></svg>
      </span>
      <span class="drawer-header-sep"></span>
      <span class="drawer-header-btn">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round"><path d="M18 6 6 18M6 6l12 12"/></svg>
      </span>
    </div>
  `;
}

/**
 * 表認識サンプルのバウンディングボックス付き画像プレビュー HTML を生成する
 * @param ui - 言語別の UI 文言オブジェクト
 * @returns 画像プレビュー HTML
 */
function buildTableOverlayHTML(ui) {
  const ths = ui.sampleCols.map((c) => `<th>${escapeHTML(c)}</th>`).join("");
  const trs = ui.sampleRows
    .map((row) => `<tr>${row.map((cell) => `<td>${escapeHTML(cell)}</td>`).join("")}</tr>`)
    .join("");
  return `
    <div class="image-overlay-box">
      <div class="scanned-sheet">
        <div class="bbox sheet-title">${escapeHTML(ui.sampleTableTitle)}</div>
        <table class="sheet-table">
          <thead><tr>${ths}</tr></thead>
          <tbody>${trs}</tbody>
        </table>
      </div>
    </div>
  `;
}

/**
 * 文書サンプルのバウンディングボックス付き画像プレビュー HTML を生成する
 * @param ui - 言語別の UI 文言オブジェクト
 * @returns 文書プレビュー HTML
 */
function buildDocumentOverlayHTML(ui) {
  const bullets = ui.previewBullets
    .map((item) => {
      const plain = item.replace(/<[^>]+>/g, "");
      return `<div class="bbox" style="font-size:11.5px; color:#334155;">• ${escapeHTML(plain)}</div>`;
    })
    .join("");
  return `
    <div class="image-overlay-box">
      <div class="scanned-sheet" style="gap:8px;">
        <div class="bbox sheet-title">${escapeHTML(ui.previewDocTitle)}</div>
        <div class="bbox" style="font-size:11.5px; color:#475569; line-height:1.45;">
          ${escapeHTML(ui.previewDocIntro.replace(/<[^>]+>/g, ""))}
        </div>
        ${bullets}
      </div>
    </div>
  `;
}

/**
 * スライド 1（構造化 OCR ＆ Markdown テーブル出力）の HTML を生成する
 * @param locale - 対象言語オブジェクト
 * @param iconURI - アプリアイコンの Base64 data URI
 * @returns 完全な HTML ドキュメント文字列
 */
function renderSlide1(locale, iconURI) {
  const slide = locale.slides.structured;
  const ui = locale.ui;
  const formattedMarkdown = escapeHTML(ui.sampleMarkdown)
    .replace(/^(## .+)$/m, '<span class="md-h">$1</span>')
    .replaceAll("|", '<span class="md-pipe">|</span>');

  const highlightsHTML = slide.highlights
    .map(
      (h) => `
      <div class="highlight-card">
        <div class="highlight-icon">${featureIconSVG(h.icon)}</div>
        <div>
          <p class="highlight-title">${escapeHTML(h.title)}</p>
          <p class="highlight-desc">${escapeHTML(h.desc)}</p>
        </div>
      </div>`
    )
    .join("");

  return wrapHTML(
    locale,
    `
    <div class="layout">
      <div class="copy-column">
        <div class="brand-pill">
          <img src="${iconURI}" alt="OCRft">
          <span class="brand-pill-name">OCRft</span>
          <span class="brand-pill-sep">|</span>
          <span class="brand-pill-tag">${escapeHTML(locale.brandTag)}</span>
        </div>
        <h1 class="slide-title">${slide.title}</h1>
        <p class="slide-subtitle">${escapeHTML(slide.subtitle)}</p>
        <div class="highlight-list">${highlightsHTML}</div>
      </div>

      <div class="stage-column">
        <div class="bg-workspace-window">
          <div class="window-titlebar">
            <div class="traffic-lights"><span class="dot red"></span><span class="dot yellow"></span><span class="dot green"></span></div>
            <span class="window-title-text">${escapeHTML(ui.desktopAppTitle)}</span>
          </div>
          <div style="padding:26px 24px; opacity:0.45;">
            <div style="height:18px; width:55%; background:#cbd5e1; border-radius:6px; margin-bottom:18px;"></div>
            <div style="height:11px; width:92%; background:#e2e8f0; border-radius:5px; margin-bottom:10px;"></div>
            <div style="height:11px; width:84%; background:#e2e8f0; border-radius:5px; margin-bottom:24px;"></div>
            <div style="height:160px; border-radius:10px; border:1px solid #cbd5e1; background:#f8fafc;"></div>
          </div>
        </div>

        <div class="ocrft-drawer" style="margin-left:140px;">
          ${buildDrawerHeaderHTML()}
          ${buildTableOverlayHTML(ui)}
          <div class="format-row">
            <div class="segmented">
              <div class="seg-item active">Markdown</div>
              <div class="seg-item">HTML</div>
              <div class="seg-item">Text</div>
            </div>
            <span class="shortcut-hint">⌘1-3</span>
          </div>
          <div class="output-box">
            <div class="mode-bar">
              <span class="mode-bar-label">Markdown</span>
              <div class="mode-btn-group">
                <span class="mode-btn active">
                  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 9l-3 3 3 3M16 9l3 3-3 3M14 6l-4 12"/></svg>
                  ${escapeHTML(ui.source)}
                </span>
                <span class="mode-btn">
                  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.8-6.5 10-6.5S22 12 22 12s-3.8 6.5-10 6.5S2 12 2 12Z"/><circle cx="12" cy="12" r="2.5"/></svg>
                  ${escapeHTML(ui.preview)}
                </span>
              </div>
            </div>
            <div class="source-editor">${formattedMarkdown}</div>
          </div>
          <div class="drawer-footer">
            <span class="footer-status">${escapeHTML(ui.tableStatus)}</span>
            <span class="primary-btn">${escapeHTML(ui.copyAndClose)}</span>
          </div>
        </div>
      </div>
    </div>
    `
  );
}

/**
 * スライド 2（リッチテキストプレビュー編集）の HTML を生成する
 * @param locale - 対象言語オブジェクト
 * @param iconURI - アプリアイコンの Base64 data URI
 * @returns 完全な HTML ドキュメント文字列
 */
function renderSlide2(locale, iconURI) {
  const slide = locale.slides.preview;
  const ui = locale.ui;

  const highlightsHTML = slide.highlights
    .map(
      (h) => `
      <div class="highlight-card">
        <div class="highlight-icon">${featureIconSVG(h.icon)}</div>
        <div>
          <p class="highlight-title">${escapeHTML(h.title)}</p>
          <p class="highlight-desc">${escapeHTML(h.desc)}</p>
        </div>
      </div>`
    )
    .join("");

  const bulletsHTML = ui.previewBullets.map((b) => `<li>${b}</li>`).join("");

  return wrapHTML(
    locale,
    `
    <div class="layout">
      <div class="copy-column">
        <div class="brand-pill">
          <img src="${iconURI}" alt="OCRft">
          <span class="brand-pill-name">OCRft</span>
          <span class="brand-pill-sep">|</span>
          <span class="brand-pill-tag">${escapeHTML(locale.brandTag)}</span>
        </div>
        <h1 class="slide-title">${slide.title}</h1>
        <p class="slide-subtitle">${escapeHTML(slide.subtitle)}</p>
        <div class="highlight-list">${highlightsHTML}</div>
      </div>

      <div class="stage-column">
        <div class="ocrft-drawer" style="width:556px;">
          ${buildDrawerHeaderHTML()}
          ${buildDocumentOverlayHTML(ui)}
          <div class="format-row">
            <div class="segmented">
              <div class="seg-item active">Markdown</div>
              <div class="seg-item">HTML</div>
              <div class="seg-item">Text</div>
            </div>
            <span class="shortcut-hint">⌘1-3</span>
          </div>
          <div class="output-box">
            <div class="mode-bar">
              <span class="mode-bar-label">Markdown</span>
              <div class="mode-btn-group">
                <span class="mode-btn">
                  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 9l-3 3 3 3M16 9l3 3-3 3M14 6l-4 12"/></svg>
                  ${escapeHTML(ui.source)}
                </span>
                <span class="mode-btn active">
                  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.8-6.5 10-6.5S22 12 22 12s-3.8 6.5-10 6.5S2 12 2 12Z"/><circle cx="12" cy="12" r="2.5"/></svg>
                  ${escapeHTML(ui.preview)}
                </span>
              </div>
            </div>
            <div class="rt-toolbar">
              <span class="rt-btn active" style="padding:0 8px;">${escapeHTML(ui.toolbarHeading)} ▾</span>
              <span class="rt-sep"></span>
              <span class="rt-btn active" style="font-weight:800;">B</span>
              <span class="rt-btn" style="font-style:italic; font-family:Georgia, serif;">I</span>
              <span class="rt-btn" style="text-decoration:line-through;">S</span>
              <span class="rt-btn" style="font-family:ui-monospace, monospace; font-size:11px;">&lt;/&gt;</span>
              <span class="rt-sep"></span>
              <span class="rt-btn">•≡</span>
              <span class="rt-btn">1.≡</span>
              <span class="rt-btn">❝</span>
              <span class="rt-sep"></span>
              <span class="rt-btn">🔗</span>
            </div>
            <div class="rt-body">
              <h2>${escapeHTML(ui.previewDocTitle)}</h2>
              <p>${ui.previewDocIntro}</p>
              <ul>${bulletsHTML}</ul>
              <blockquote>${escapeHTML(ui.previewQuote)}</blockquote>
            </div>
          </div>
          <div class="drawer-footer">
            <span class="footer-status">${escapeHTML(ui.docStatus)}</span>
            <span class="primary-btn">${escapeHTML(ui.copyAndClose)}</span>
          </div>
        </div>
      </div>
    </div>
    `
  );
}

/**
 * スライド 3（3 つのクイック起動・画面端ドロップタブ）の HTML を生成する
 * @param locale - 対象言語オブジェクト
 * @param iconURI - アプリアイコンの Base64 data URI
 * @returns 完全な HTML ドキュメント文字列
 */
function renderSlide3(locale, iconURI) {
  const slide = locale.slides.triggers;
  const ui = locale.ui;

  const cardsHTML = slide.cards
    .map(
      (c) => `
      <div class="highlight-card">
        <div class="highlight-key">${escapeHTML(c.key)}</div>
        <div>
          <p class="highlight-title">${escapeHTML(c.title)}</p>
          <p class="highlight-desc">${escapeHTML(c.desc)}</p>
        </div>
      </div>`
    )
    .join("");

  const ths = ui.sampleCols.map((c) => `<th>${escapeHTML(c)}</th>`).join("");
  const trs = ui.sampleRows
    .slice(0, 2)
    .map((row) => `<tr>${row.map((cell) => `<td>${escapeHTML(cell)}</td>`).join("")}</tr>`)
    .join("");

  return wrapHTML(
    locale,
    `
    <div class="layout">
      <div class="copy-column">
        <div class="brand-pill">
          <img src="${iconURI}" alt="OCRft">
          <span class="brand-pill-name">OCRft</span>
          <span class="brand-pill-sep">|</span>
          <span class="brand-pill-tag">${escapeHTML(locale.brandTag)}</span>
        </div>
        <h1 class="slide-title">${slide.title}</h1>
        <p class="slide-subtitle">${escapeHTML(slide.subtitle)}</p>
        <div class="highlight-list">${cardsHTML}</div>
      </div>

      <div class="stage-column">
        <div class="desktop-stage">
          <div class="desktop-inner-menubar">
            <span>  Finder  File  Edit  View</span>
            <span>OCRft · ${escapeHTML(locale.menuTime)}</span>
          </div>

          <div class="finder-mock">
            <div class="window-titlebar">
              <div class="traffic-lights"><span class="dot red"></span><span class="dot yellow"></span><span class="dot green"></span></div>
              <span class="window-title-text">${escapeHTML(ui.desktopAppTitle)}</span>
            </div>
            <div class="finder-body">
              <div style="font-size:14px; font-weight:700; color:#0f172a;">${escapeHTML(ui.sampleTableTitle)}</div>
              <table class="plain-sheet-table">
                <thead><tr>${ths}</tr></thead>
                <tbody>${trs}</tbody>
              </table>
              <div style="height:10px; width:82%; background:#e2e8f0; border-radius:5px; margin-top:6px;"></div>
              <div style="height:10px; width:64%; background:#e2e8f0; border-radius:5px;"></div>
            </div>
          </div>

          <!-- ドラッグ軌跡を示す破線矢印 -->
          <svg class="drag-path-svg" viewBox="0 0 720 670" fill="none">
            <path d="M 520 278 C 568 265, 586 248, 616 240" stroke="#1b5ae0" stroke-width="3" stroke-dasharray="7 6" stroke-linecap="round"/>
            <path d="M 606 232 L 620 239 L 610 251" stroke="#1b5ae0" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
          </svg>

          <!-- ドラッグ中の画像カード -->
          <div class="drag-ghost">
            <div class="drag-badge">
              <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2.5"/><circle cx="8.5" cy="9.5" r="1.5"/><path d="m21 15-4.5-4.5L7 20"/></svg>
              <span>${escapeHTML(ui.dragFileName)}</span>
            </div>
            <div style="background:#f8fafc; border:1px solid #e2e8f0; border-radius:6px; padding:8px; font-size:10.5px; color:#334155;">
              <div style="font-weight:700; margin-bottom:5px;">${escapeHTML(ui.sampleTableTitle)}</div>
              <div style="display:grid; grid-template-columns:1.2fr 1fr 0.8fr; gap:4px; color:#64748b;">
                <span>${escapeHTML(ui.sampleRows[0][0])}</span>
                <span>${escapeHTML(ui.sampleRows[0][1])}</span>
                <span style="text-align:right; color:#1b5ae0; font-weight:700;">${escapeHTML(ui.sampleRows[0][2])}</span>
              </div>
            </div>
          </div>

          <!-- DropTabView 再現（ドラッグホバー強調状態） -->
          <div class="drop-tab targeted">
            <div class="drop-tab-circle">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11M7.5 11.5 12 16l4.5-4.5"/><path d="M5 19h14"/></svg>
            </div>
            <div class="drop-tab-title">${escapeHTML(ui.dropTabTargeted)}</div>
          </div>

          <!-- DropTabView 再現（クリップボード検知タブ） -->
          <div class="drop-tab clipboard">
            <div class="drop-tab-circle">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">
                <path d="M5 7V5.5A1.5 1.5 0 0 1 6.5 4H9M5 17v1.5A1.5 1.5 0 0 0 6.5 20H9M15 4h2.5A1.5 1.5 0 0 1 19 5.5V7M15 20h2.5a1.5 1.5 0 0 0 1.5-1.5V17"/>
                <path d="M8.5 9.5h7M8.5 12.5h7M8.5 15.5h4.5"/>
              </svg>
            </div>
            <div class="drop-tab-title">OCRft</div>
            <div class="drop-tab-sub">${escapeHTML(ui.dropTabClipboard)}</div>
          </div>

          <div class="hotkey-hud">
            <span class="hud-kbd">⌥ ⇧ O</span>
            <span class="hud-text">${escapeHTML(ui.hotkeyAction)}</span>
          </div>
        </div>
      </div>
    </div>
    `
  );
}

/**
 * スライド 4（設定画面・完全オフライン・5言語対応）の HTML を生成する
 * @param locale - 対象言語オブジェクト
 * @param iconURI - アプリアイコンの Base64 data URI
 * @returns 完全な HTML ドキュメント文字列
 */
function renderSlide4(locale, iconURI) {
  const slide = locale.slides.settings;
  const ui = locale.ui;

  const highlightsHTML = slide.highlights
    .map(
      (h) => `
      <div class="highlight-card">
        <div class="highlight-icon">${featureIconSVG(h.icon)}</div>
        <div>
          <p class="highlight-title">${escapeHTML(h.title)}</p>
          <p class="highlight-desc">${escapeHTML(h.desc)}</p>
        </div>
      </div>`
    )
    .join("");

  return wrapHTML(
    locale,
    `
    <div class="layout">
      <div class="copy-column">
        <div class="brand-pill">
          <img src="${iconURI}" alt="OCRft">
          <span class="brand-pill-name">OCRft</span>
          <span class="brand-pill-sep">|</span>
          <span class="brand-pill-tag">${escapeHTML(locale.brandTag)}</span>
        </div>
        <h1 class="slide-title">${slide.title}</h1>
        <p class="slide-subtitle">${escapeHTML(slide.subtitle)}</p>
        <div class="highlight-list">${highlightsHTML}</div>
        <div class="lang-chips">
          <span class="lang-chip">日本語</span>
          <span class="lang-chip">English</span>
          <span class="lang-chip">简体中文</span>
          <span class="lang-chip">繁體中文</span>
          <span class="lang-chip">한국어</span>
        </div>
      </div>

      <div class="stage-column">
        <div class="settings-window">
          <div class="window-titlebar">
            <div class="traffic-lights"><span class="dot red"></span><span class="dot yellow"></span><span class="dot green"></span></div>
            <span class="window-title-text">${escapeHTML(ui.settingsWindowTitle)}</span>
          </div>

          <div class="settings-content">
            <!-- 表示言語セクション -->
            <div>
              <p class="settings-sec-title">${escapeHTML(ui.langTitle)}</p>
              <p class="settings-sec-desc">${escapeHTML(ui.langDesc)}</p>
              <div class="settings-row">
                <span class="settings-label">${escapeHTML(ui.langLabel)}</span>
                <div class="mac-select">
                  <span>${escapeHTML(ui.langValue)}</span>
                  <span class="mac-select-arrows">
                    <svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 4.5 6 2l2.5 2.5M3.5 7.5 6 10l2.5-2.5"/></svg>
                  </span>
                </div>
              </div>
            </div>

            <div class="settings-divider"></div>

            <!-- グローバルショートカットセクション -->
            <div>
              <p class="settings-sec-title">${escapeHTML(ui.hotkeyTitle)}</p>
              <p class="settings-sec-desc">${escapeHTML(ui.hotkeyDesc)}</p>
              <div class="settings-row">
                <span class="settings-label">${escapeHTML(ui.hotkeyAction)}</span>
                <div class="recorder-box">⌥⇧O</div>
              </div>
              <div class="settings-btn-row">
                <span class="mac-btn disabled">${escapeHTML(ui.hotkeyReset)}</span>
                <span class="mac-btn">${escapeHTML(ui.hotkeyClear)}</span>
              </div>
              <p class="settings-sec-desc" style="margin-top:8px;">${escapeHTML(ui.hotkeyHint)}</p>
            </div>

            <div class="settings-divider"></div>

            <!-- 画面端タブセクション -->
            <div>
              <p class="settings-sec-title">${escapeHTML(ui.dropTabTitle)}</p>
              <p class="settings-sec-desc">${escapeHTML(ui.dropTabDesc)}</p>

              <div class="settings-row">
                <span class="settings-label">${escapeHTML(ui.dropTabEnableDrag)}</span>
                <div class="mac-switch"><div class="mac-switch-knob"></div></div>
              </div>

              <div class="settings-row" style="margin-top:12px;">
                <span class="settings-label">${escapeHTML(ui.dropTabEnableClip)}</span>
                <div class="mac-switch"><div class="mac-switch-knob"></div></div>
              </div>
              <p class="settings-sec-desc" style="margin-top:4px;">${escapeHTML(ui.dropTabClipDesc)}</p>

              <div class="settings-row" style="margin-top:12px;">
                <span class="settings-label">${escapeHTML(ui.dropTabPosition)}</span>
                <div class="edge-segmented">
                  <div class="edge-seg-item">${escapeHTML(ui.edgeLeft)}</div>
                  <div class="edge-seg-item active">${escapeHTML(ui.edgeRight)}</div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    `
  );
}

/**
 * 共通 HTML シェルで各スライド本体をラップする
 * @param locale - 対象言語オブジェクト
 * @param bodyHTML - スライド内部の HTML
 * @returns 完全な HTML ドキュメント
 */
function wrapHTML(locale, bodyHTML) {
  return `<!DOCTYPE html>
<html lang="${escapeHTML(locale.htmlLang)}">
<head>
  <meta charset="UTF-8">
  <style>${buildBaseCSS()}</style>
</head>
<body>
  <div class="canvas">
    ${buildMenuBarHTML(locale)}
    ${bodyHTML}
  </div>
</body>
</html>`;
}

/**
 * Headless Chrome を使って HTML 文字列を 2880×1800px の PNG 画像として書き出す
 * @param chromeBin - Chrome 実行ファイルパス
 * @param htmlContent - 描画する HTML 文字列
 * @param outputPath - 出力先 PNG ファイルパス
 * @param tempDir - 一時 HTML 保存用ディレクトリ
 */
function renderHTMLToPNG(chromeBin, htmlContent, outputPath, tempDir) {
  const tempHTMLPath = path.join(tempDir, `${path.basename(outputPath, ".png")}.html`);
  fs.writeFileSync(tempHTMLPath, htmlContent, "utf8");

  execFileSync(
    chromeBin,
    [
      "--headless=new",
      "--disable-gpu",
      "--hide-scrollbars",
      "--no-first-run",
      "--no-default-browser-check",
      `--window-size=${VIEWPORT_WIDTH},${VIEWPORT_HEIGHT}`,
      `--force-device-scale-factor=${DEVICE_SCALE_FACTOR}`,
      `--screenshot=${outputPath}`,
      `file://${tempHTMLPath}`,
    ],
    { stdio: "pipe" }
  );
}

/**
 * コマンドライン引数から対象言語リストと出力先ディレクトリを解決する
 * @param argv - process.argv.slice(2)
 * @returns 実行オプションオブジェクト
 */
function parseArgs(argv) {
  const availableLangs = Object.keys(LOCALES);
  let langs = ["ja", "en"];
  let outputDir = DEFAULT_OUTPUT_DIR;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--all") {
      langs = availableLangs;
    } else if (arg === "--lang" && argv[i + 1]) {
      langs = argv[i + 1].split(",").map((s) => s.trim());
      i += 1;
    } else if (arg === "--output" && argv[i + 1]) {
      outputDir = path.resolve(argv[i + 1]);
      i += 1;
    }
  }

  for (const lang of langs) {
    if (!LOCALES[lang]) {
      throw new Error(`未対応の言語です: ${lang}（指定可能: ${availableLangs.join(", ")}）`);
    }
  }

  return { langs, outputDir };
}

/**
 * メイン処理：対象言語ごとに 4 枚の Mac App Store 用スクリーンショットを生成する
 */
function main() {
  const { langs, outputDir } = parseArgs(process.argv.slice(2));
  const chromeBin = resolveChromeBinary();
  const iconURI = loadAppIconDataURI();
  const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "ocrft-screenshots-"));

  const slideDefs = [
    { filename: "01_structured_ocr.png", renderer: renderSlide1 },
    { filename: "02_rich_preview.png", renderer: renderSlide2 },
    { filename: "03_quick_triggers.png", renderer: renderSlide3 },
    { filename: "04_offline_settings.png", renderer: renderSlide4 },
  ];

  try {
    for (const lang of langs) {
      const locale = LOCALES[lang];
      const langDir = path.join(outputDir, lang);
      fs.mkdirSync(langDir, { recursive: true });

      for (const slide of slideDefs) {
        const html = slide.renderer(locale, iconURI);
        const outPath = path.join(langDir, slide.filename);
        renderHTMLToPNG(chromeBin, html, outPath, tempDir);
        const stat = fs.statSync(outPath);
        console.log(`Generated: ${path.relative(ROOT_DIR, outPath)} (${Math.round(stat.size / 1024)} KB)`);
      }
    }
  } finally {
    fs.rmSync(tempDir, { recursive: true, force: true });
  }
}

main();
