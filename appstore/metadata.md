# OCRft Mac App Store 掲載テキスト・審査情報

このドキュメントには、App Store Connect へそのままコピー＆ペーストして使える 5 言語（日本語・英語・簡体字中国語・繁体字中国語・韓国語）のストア掲載テキスト、共通設定値、および審査担当者向けメモをまとめています。

---

## 1. 共通メタデータ（App Store Connect 入力早見表）

| 項目 | 入力値 |
| :--- | :--- |
| **プライマリ言語** | 日本語 (`ja`) |
| **プライマリカテゴリ** | ユーティリティ (`Utilities`) |
| **セカンダリカテゴリ** | 仕事効率化 (`Productivity`) |
| **年齢制限指定** | `4+`（すべての項目で「なし」） |
| **著作権 (Copyright)** | `© 2026 sawarame` |
| **プライバシーポリシー URL** | `https://ocrft.sawara.me/privacy-policy.html` |
| **サポート URL** | `https://github.com/sawarame/OCRft` |
| **マーケティング URL（任意）** | `https://ocrft.sawara.me/` |
| **App のプライバシー** | データは収集しません（Data Not Collected） |
| **輸出コンプライアンス** | 暗号化なし（`Info.plist` で `ITSAppUsesNonExemptEncryption = false` 設定済み） |

---

## 2. 日本語（`ja`）

### アプリ名（30文字以内）
```text
OCRft
```

### サブタイトル（30文字以内 / 17文字）
```text
表も構造もそのまま。オフラインOCR
```

### プロモーションテキスト（170文字以内 / 118文字）
```text
メニューバー常駐・完全オフラインの macOS 向け OCR ユーティリティ。表・見出し・リスト構造を保ったまま Markdown / HTML / テキストへ変換し、プレビュー上でそのまま編集・コピーできます。
```

### キーワード（100文字以内 / 81文字）
```text
OCR,文字認識,文字起こし,画像テキスト化,Markdown,HTML,表認識,テーブル,メニューバー,クリップボード,スクリーンショット,オフライン,ショートカット
```

### 概要（4,000文字以内）
```text
OCRft は、macOS のメニューバーに常駐する完全オフラインの OCR（文字認識）ユーティリティです。
Apple の Vision フレームワークを使い、スクリーンショットや画像ファイル内の文字だけでなく、表（テーブル）・見出し・リスト・段落といったレイアウト構造を解析。そのままドキュメントに貼り付けられるきれいな Markdown / HTML / プレーンテキストに変換します。

■ 主な特長

【表もドキュメント構造もきれいに変換】
単なるテキスト抽出にとどまらず、表の行・列構造や見出し、箇条書き・番号付きリスト、段落を自動で判別して構造化します。資料の表データや議事録キャプチャの転記作業を大幅に短縮します。

【ソース編集 ＆ リッチテキストプレビュー編集】
Markdown / HTML 出力時は、等幅フォントの「ソース編集」とレンダリング表示の「プレビュー編集」をワンクリックで切替可能。プレビュー画面上で太字・斜体・見出し・リスト・引用・リンクを直感的に整えてからコピーできます。

【作業の流れを止めない 3 つのクイック起動】
・グローバルショートカット（既定 ⌥⇧O）：どのアプリで作業中でもワンアクションでパネルを開き、クリップボードの最新画像を自動で OCR 解析。
・画面端ドロップタブ：Finder やブラウザから画像をドラッグ開始すると画面端にタブが出現。そのままドロップするだけで即座に解析します。
・クリップボード画像検知タブ：⌘⌃⇧4 のスクリーンショットや画像コピーを検知し、画面端のタブをクリックするだけで OCR を開始できます（設定で ON/OFF・左右位置変更可能）。

【元画像と見比べやすいバウンディングボックス表示】
読み込んだ画像上に認識ブロックの枠線を重ねて表示するため、読み取り漏れやレイアウトの対応関係をひと目で確認できます。

【完全オフライン・プライバシー重視】
OCR 解析からプレビュー描画まですべて Mac 端末内で完結します。画像データや認識テキストが外部サーバーへ送信されることはありません。アクセシビリティ権限や画面収録権限も不要で、App Sandbox 準拠で安心してご利用いただけます。

【5 言語対応・OCR 優先言語を自動連動】
日本語・英語・中国語（簡体字）・中国語（繁体字）・韓国語に対応。設定画面から再起動なしで表示言語と OCR の優先認識言語を切り替えられます。

■ 対応形式・環境
・対応画像：PNG / JPEG / TIFF / WebP / HEIC / GIF / BMP ほか macOS 標準対応画像形式
・出力形式：Markdown / HTML / Text
・動作環境：macOS 14.0 以降（Apple Silicon / Intel 両対応）
```

### このバージョンの最新情報（初回リリース）
```text
OCRft を Mac App Store 向けに公開しました。
・表・見出し・リスト構造を保った完全オフライン OCR（Markdown / HTML / Text 出力）
・Markdown / HTML のソース編集とリッチテキストプレビュー編集
・グローバルショートカット（⌥⇧O）、画面端ドロップタブ、クリップボード画像検知タブ
・日本語 / 英語 / 簡体字中国語 / 繁体字中国語 / 韓国語の 5 言語対応
```

---

## 3. 英語（`en-US`）

### アプリ名（30文字以内）
```text
OCRft
```

### サブタイトル（30文字以内 / 29文字）
```text
Offline OCR for Tables & Text
```

### プロモーションテキスト（170文字以内 / 151文字）
```text
A fully offline macOS menu bar OCR utility. Turn screenshots and images into structured Markdown, HTML, or plain text—complete with rich-text preview.
```

### キーワード（100文字以内 / 91文字）
```text
ocr,text recognition,image to text,markdown,html,table,menubar,clipboard,screenshot,offline
```

### 概要（4,000文字以内）
```text
OCRft is a fast, fully offline OCR utility that lives quietly in your macOS menu bar.
Powered by Apple's Vision framework, OCRft recognizes not just raw text, but also document structure—automatically converting tables, headings, lists, and paragraphs from images and screenshots into clean Markdown, HTML, or plain text ready to paste into your notes or docs.

KEY FEATURES

• Structured OCR for Tables & Documents
Go beyond plain text extraction. OCRft analyzes layout geometry to preserve tables, headings, bulleted/numbered lists, and paragraphs so you spend less time reformatting.

• Source Mode & Interactive Rich-Text Preview
Switch seamlessly between monospaced source editing and a live rendered preview for Markdown and HTML. Fine-tune headings, bold, italic, lists, quotes, and links directly in the preview before copying.

• Three Effortless Ways to Trigger OCR
- Global Shortcut (default ⌥⇧O): Open the floating panel from any app and automatically analyze the latest clipboard image.
- Screen Edge Drop Tab: Start dragging an image from Finder or a browser and drop it onto the slide-in edge tab for instant OCR.
- Clipboard Launch Tab: Copy an image or capture a screenshot (⌘⌃⇧4) and click the discreet 5-second launch tab at the screen edge to recognize it immediately.

• Visual Bounding-Box Overlay
Inspect recognized text blocks overlaid directly on your source image to verify accuracy at a glance.

• 100% Offline & Privacy-First
All OCR recognition and HTML preview rendering happen strictly on your Mac. No images, text, or analytics are ever uploaded. Built for macOS App Sandbox with no Accessibility or Screen Recording permissions required.

• 5 Languages with Automatic OCR Priority
Localized in English, Japanese, Simplified Chinese, Traditional Chinese, and Korean. Switch the interface and preferred OCR language on the fly without restarting.

SUPPORTED FORMATS & REQUIREMENTS
• Input: PNG, JPEG, TIFF, WebP, HEIC, GIF, BMP, and standard macOS image formats
• Output: Markdown, HTML, Plain Text
• Requires macOS 14.0 or later (Universal app for Apple Silicon & Intel)
```

### このバージョンの最新情報（初回リリース）
```text
Initial Mac App Store release of OCRft.
• Fully offline structured OCR with table, heading, list, and paragraph recognition (Markdown / HTML / Text)
• Source editor and interactive rich-text preview editor for Markdown & HTML
• Global shortcut (⌥⇧O), screen-edge drop tab, and clipboard image launch tab
• 5-language support (English, Japanese, Simplified Chinese, Traditional Chinese, Korean)
```

---

## 4. 中国語 簡体字（`zh-Hans`）

### アプリ名（30文字以内）
```text
OCRft
```

### サブタイトル（30文字以内 / 21文字）
```text
离线OCR：表格与排版一键转Markdown
```

### プロモーションテキスト（170文字以内 / 77文字）
```text
常驻 macOS 菜单栏的完全离线 OCR 工具。保留表格、标题与列表结构，快速转换为 Markdown / HTML / 纯文本，并支持所见即所得的富文本预览编辑。
```

### キーワード（100文字以内 / 58文字）
```text
OCR,文字识别,图片转文字,表格识别,Markdown,HTML,菜单栏,剪贴板,截图,离线,结构化,富文本,快捷键
```

### 概要（4,000文字以内）
```text
OCRft 是一款常驻 macOS 菜单栏的完全离线 OCR（文字识别）效率工具。
基于 Apple Vision 框架在本地完成高速识别，不仅提取文字，还能智能还原表格、标题、列表与段落结构，一键输出整洁的 Markdown、HTML 或纯文本。

主要特性：

• 保留表格与文档结构
自动识别表格行列、标题、项目符号/编号列表与段落布局，省去手动重新排版的繁琐步骤。

• 源码编辑 & 富文本预览双模式
在 Markdown / HTML 输出下，可随时切换等宽源码视图与渲染预览视图，并直接在预览中调整标题、粗体、斜体、列表、引用与链接。

• 三种快捷启动方式
- 全局快捷键（默认 ⌥⇧O）：在任意应用中一键唤出面板，并自动识别剪贴板中的最新图片。
- 屏幕边缘拖放标签：从访达或浏览器拖动图片时自动滑出，直接拖放即可开始识别。
- 剪贴板图片检测标签：截图（⌘⌃⇧4）或复制图片后在屏幕边缘显示启动标签，点击即可识别。

• 识别区域边框预览
在原图上叠加显示文字识别框，方便快速核对结果。

• 完全离线，保护隐私
所有 OCR 识别与预览渲染均在您的 Mac 本地完成，绝不上传图片或文本，无需辅助功能或录屏权限，全面符合 App Sandbox 规范。

• 支持 5 种语言并自动联动 OCR 优先语言
支持简体中文、繁体中文、日语、英语和韩语，在设置中切换后无需重启即刻生效。
```

### このバージョンの最新情報（初回リリース）
```text
OCRft 首次登陆 Mac App Store：
• 支持表格、标题、列表结构化输出的完全离线 OCR（Markdown / HTML / 纯文本）
• Markdown / HTML 源码编辑与富文本预览编辑
• 全局快捷键（⌥⇧O）、屏幕边缘拖放标签及剪贴板图片启动标签
• 支持简体中文、繁体中文、日语、英语、韩语 5 种语言
```

---

## 5. 中国語 繁体字（`zh-Hant`）

### アプリ名（30文字以内）
```text
OCRft
```

### サブタイトル（30文字以内 / 21文字）
```text
離線OCR：表格與排版一鍵轉Markdown
```

### プロモーションテキスト（170文字以内 / 77文字）
```text
常駐 macOS 選單列的完全離線 OCR 工具。保留表格、標題與清單結構，快速轉換為 Markdown / HTML / 純文字，並支援所見即所得的富文本預覽編輯。
```

### キーワード（100文字以内 / 58文字）
```text
OCR,文字辨識,圖片轉文字,表格辨識,Markdown,HTML,選單列,剪貼簿,截圖,離線,結構化,富文本,快速鍵
```

### 概要（4,000文字以内）
```text
OCRft 是一款常駐 macOS 選單列的完全離線 OCR（文字辨識）效率工具。
透過 Apple Vision 框架於本機高速辨識，不僅擷取文字，還能智慧還原表格、標題、清單與段落結構，一鍵輸出整潔的 Markdown、HTML 或純文字。

主要特色：

• 保留表格與文件結構
自動辨識表格行列、標題、項目符號／編號清單與段落版面，大幅減少手動重新排版的時間。

• 原始碼編輯 ＆ 富文本預覽雙模式
在 Markdown / HTML 輸出下，可隨時切換等寬原始碼檢視與渲染預覽檢視，並直接在預覽中微調標題、粗體、斜體、清單、引用與連結。

• 三種快速啟動方式
- 全域快速鍵（預設 ⌥⇧O）：在任意 App 中一鍵喚出面板，並自動辨識剪貼簿中的最新圖片。
- 螢幕邊緣拖放標籤：從 Finder 或瀏覽器拖曳圖片時自動滑出，直接拖放即可開始辨識。
- 剪貼簿圖片偵測標籤：截圖（⌘⌃⇧4）或拷貝圖片後於螢幕邊緣顯示啟動標籤，點擊即可立即辨識。

• 辨識區域邊框預覽
在原圖上疊加顯示文字辨識框，方便快速核對內容。

• 完全離線，重視隱私
所有 OCR 辨識與預覽渲染均於您的 Mac 本機完成，絕不上傳任何圖片或文字；無需輔助使用或螢幕錄製權限，完整符合 App Sandbox 規範。

• 支援 5 種語言並自動連動 OCR 優先語言
支援繁體中文、簡體中文、日語、英語與韓語，於設定中切換後無需重新啟動即可生效。
```

### このバージョンの最新情報（初回リリース）
```text
OCRft 首次於 Mac App Store 推出：
• 支援表格、標題、清單結構化輸出的完全離線 OCR（Markdown / HTML / 純文字）
• Markdown / HTML 原始碼編輯與富文本預覽編輯
• 全域快速鍵（⌥⇧O）、螢幕邊緣拖放標籤與剪貼簿圖片啟動標籤
• 支援繁體中文、簡體中文、日語、英語、韓語 5 種語言
```

---

## 6. 韓国語（`ko`）

### アプリ名（30文字以内）
```text
OCRft
```

### サブタイトル（30文字以内 / 20文字）
```text
표·문서 구조 그대로, 오프라인 OCR
```

### プロモーションテキスト（170文字以内 / 94文字）
```text
macOS 메뉴 막대에 상주하는 완전 오프라인 OCR 유틸리티. 표·제목·목록 구조를 유지한 채 Markdown / HTML / 텍스트로 변환하고 미리보기에서 바로 편집·복사하세요.
```

### キーワード（100文字以内 / 61文字）
```text
OCR,문자인식,텍스트추출,이미지텍스트,Markdown,HTML,표인식,메뉴막대,클립보드,스크린샷,오프라인,단축키
```

### 概要（4,000文字以内）
```text
OCRft는 macOS 메뉴 막대에 가볍게 상주하는 완전 오프라인 OCR(문자 인식) 유틸리티입니다.
Apple의 Vision 프레임워크를 사용해 기기 내에서 스크린샷과 이미지를 분석하고, 표(테이블)·제목·목록·단락 같은 레이아웃 구조를 유지한 깔끔한 Markdown, HTML, 일반 텍스트로 변환합니다.

주요 기능

• 표와 문서 구조를 유지하는 스마트 OCR
단순 텍스트 추출을 넘어 표의 행·열, 제목, 글머리 기호/번호 매기기 목록, 단락을 자동으로 판별하여 구조화합니다.

• 소스 편집 & 리치 텍스트 미리보기 편집
Markdown / HTML 출력 시 고정폭 소스 편집과 렌더링 미리보기 편집을 클릭 한 번으로 전환할 수 있습니다. 미리보기 화면에서 굵게, 기울임꼴, 제목, 목록, 인용구, 링크를 바로 다듬은 뒤 복사할 수 있습니다.

• 작업 흐름을 끊지 않는 3가지 빠른 실행
- 전역 단축키(기본 ⌥⇧O): 어떤 앱에서 작업 중이든 단축키로 패널을 열고 클립보드의 최신 이미지를 자동 분석합니다.
- 화면 가장자리 드롭 탭: Finder나 브라우저에서 이미지를 드래그하면 화면 가장자리에 탭이 나타나며, 그대로 놓기만 하면 즉시 OCR이 실행됩니다.
- 클립보드 이미지 감지 탭: 스크린샷(⌘⌃⇧4)이나 이미지 복사 시 화면 가장자리에 실행 탭이 나타나 클릭 한 번으로 분석을 시작합니다.

• 바운딩 박스 이미지 미리보기
원본 이미지 위에 인식된 텍스트 영역을 겹쳐 표시해 인식 결과를 한눈에 확인할 수 있습니다.

• 100% 오프라인 & 개인정보 보호
모든 문자 인식과 미리보기 렌더링은 사용자의 Mac 내부에서만 처리되며 어떠한 이미지나 텍스트도 외부로 전송되지 않습니다. 손쉬운 사용이나 화면 기록 권한 없이 App Sandbox 환경에서 안전하게 동작합니다.

• 5개 언어 지원 및 OCR 우선 언어 자동 연동
한국어, 일본어, 영어, 중국어(간체/번체)를 지원하며 설정에서 재시작 없이 즉시 언어를 전환할 수 있습니다.
```

### このバージョンの最新情報（初回リリース）
```text
OCRft Mac App Store 첫 출시:
• 표·제목·목록 구조를 유지하는 완전 오프라인 OCR(Markdown / HTML / 일반 텍스트 출력)
• Markdown / HTML 소스 편집 및 리치 텍스트 미리보기 편집
• 전역 단축키(⌥⇧O), 화면 가장자리 드롭 탭, 클립보드 이미지 실행 탭
• 5개 언어 지원(한국어, 일본어, 영어, 중국어 간체/번체)
```

---

## 7. App Review 情報（審査担当者向け英語メモ）

App Store Connect の **App Review 情報 → メモ（Notes）** にそのまま貼り付けられます。

```text
Thank you for reviewing OCRft.

1. Menu Bar Utility (LSUIElement = true)
OCRft is a menu bar-only macOS utility and intentionally does not show a Dock icon or open a main window automatically on launch.
After launching OCRft, please click the OCRft icon in the top-right macOS menu bar (or press the default global shortcut Option+Shift+O) to open the floating OCR drawer.

2. How to Test Core Features
- Click the folder icon (Cmd+O) or drag and drop any image containing text or tables into the panel, or copy an image to the clipboard and press Cmd+V.
- Switch output formats between Markdown, HTML, and Text (Cmd+1 / Cmd+2 / Cmd+3).
- For Markdown and HTML, toggle between "Source" and "Preview" to test the offline rich-text preview editor and formatting toolbar.
- Click "Copy & Close" (Return) to copy the result to the clipboard.
- Open Settings (Cmd+, or the gear icon) to customize the display/OCR language (5 languages), global shortcut, and Screen Edge Tabs (drag-drop tab and clipboard image detection tab).

3. Entitlement Note (com.apple.security.network.client)
OCRft operates 100% offline and does not collect data or make external network requests. The `com.apple.security.network.client` entitlement is included solely as a technical requirement so that macOS `WKWebView` can render local offline HTML previews reliably inside the App Sandbox (external resource loading and content scripts are blocked via CSP and WKNavigationDelegate).

No account or sign-in is required.
```
