# OS・アプリ連携の対応表

方針（師匠の宣言 2026-11-28）: 「Mac os Nativeという以上、spotlight, siri,などの基本的なOSとアプリの連携機能には全て対応する。」

状態: ✅ 対応済み ／ 🟡 一部 ／ ⬜ 未着手。実装はすべてネイティブ（Swift）で行う。

| 連携 | 内容 | 使う仕組み | 状態 |
|---|---|---|---|
| Finder から開く | ダブルクリック・ドロップ・「このアプリで開く」 | CFBundleDocumentTypes・`application(_:openFiles:)` | 🟡 実装済み・未検証 |
| 最近使った項目 | Dock の右クリック・ファイル > 最近使った項目 | NSDocumentController.noteNewRecentDocumentURL | ⬜ |
| Dock メニュー | 開いているバッファ・新規 | `applicationDockMenu` | ⬜ |
| ドラッグ＆ドロップ | ファイル・テキストを窓へ／選択範囲を外へ | NSDraggingDestination・NSDraggingSource（`find-file`・`insert`・`drag-region`） | 🟡 実装済み・実機未検証 |
| タイトルバーのプロキシアイコン | 書類アイコンのドラッグ・⌘クリックでパス | representedURL | ✅ |
| 編集中の印 | 閉じるボタンの黒点 | isDocumentEdited | ✅ |
| クリップボード | 他アプリとのコピー・ペースト | NSPasteboard | ✅ |
| サービス | 選択範囲を他アプリのサービスへ／他アプリから nem へ | NSServices・validRequestor | ⬜ |
| 共有 | 共有メニュー（「編集 > 選択範囲を共有…」・`share-region`） | NSSharingServicePicker | 🟡 実装済み・実機未検証 |
| Spotlight（検索） | nem で書いたファイルのテキストが引ける | 通常のテキストは OS が索引。独自形式なら Spotlight importer | ⬜ 調査 |
| Spotlight（アクション） | Spotlight から nem のコマンドを実行 | App Intents（プラグイン） | ⬜ プラグイン |
| Siri | 「nem でメモを開いて」など | App Intents ＋ App Shortcuts（プラグイン） | ⬜ プラグイン |
| ショートカット.app | nem の操作をショートカットに組む | コア: AppleScript・URL ／ プラグイン: App Intents | ⬜ |
| AppleScript | `tell application "nem"`（プラグインの土台でもある） | sdef（スクリプト辞書） | ⬜ 優先 |
| URL スキーム | `nemac://open?path=...&line=&column=`（プラグインの土台でもある。いまは open だけ） | CFBundleURLTypes | ✅ open（起動の口 `nem` が使う） |
| Handoff | 他の Mac・iPhone と作業の受け渡し | NSUserActivity | ⬜ |
| 音声入力 | fn fn の音声入力 | NSTextInputClient（IME と同じ口） | 🟡 未検証 |
| Apple Intelligence（M-x siri） | 領域をモデルに渡し、応答で置き換える | FoundationModels（端末内。CLT でビルド可）。提供元 `apple` はコア、`siri` は同梱の JS の派生（`llm {provider: "apple"}`） | ✅ コア＋同梱の JS |
| 作文ツール（Apple Intelligence） | 書き直し・校正・要約 | NSServicesMenuRequestor・Writing Tools API | ⬜ |
| スペルチェック・辞書引き | 右クリック・3 本指タップで辞書 | NSSpellChecker・showDefinition | ⬜ |
| テキスト置換・絵文字 | システムのユーザ辞書・⌃⌘Space | NSTextInputClient | 🟡 未検証 |
| 日本語 IME | 変換・候補窓の位置 | NSTextInputClient | ✅ 実機で入力できた（端末内の Claude Code・agy。2026-11-28 師匠） |
| ダークモード・アクセントカラー | 外観の追従 | 動的な NSColor | ✅ |
| フルスクリーン・タブ・Stage Manager | 窓の標準機能 | NSWindow tabbingMode | 🟡 フルスクリーンのみ |
| 自動保存・バージョン | 版の履歴・クラッシュ後の復元 | NSDocument の autosave・NSFileVersion | ⬜ 方針要（Emacs の作法との兼ね合い） |
| 状態の復元 | 再起動で窓・バッファを戻す | NSWindowRestoration | ⬜ |
| iCloud Drive | iCloud 上のファイルの編集・競合 | NSFileCoordinator・NSFilePresenter | ⬜ |
| 外部での変更の検出 | 他のアプリが書き換えたら知らせる | NSFilePresenter / DispatchSource | ⬜ |
| 通知 | 長い処理（compile・grep・AI）の完了を非前面時に知らせる | `requestUserAttention`・UserNotifications | 🟡 実装済み・実機未検証 |
| アクセシビリティ | VoiceOver で読める | NSAccessibility（テキスト領域のロール） | ⬜ |
| 印刷・PDF 書き出し | ⌘P | NSPrintOperation | ⬜ |
| Quick Look | ファイルの下見 | QLPreviewPanel | ⬜ |
| メニューの検索 | ヘルプ > 検索でコマンドを引く | 標準メニュー（全コマンドをメニューに載せる） | ⬜ |

## MacMCP との関係（2026-11-28 検討）

表の連携は nem 本体に作る。`../MacMCP` は別プロセスなので、nem のビュー内の連携や nem 名義の登録は代われない。nem を外から操作する口は、nem を MCP サーバーにする形で後で作る（`docs/architecture.md` AD-3）。

## コアとプラグインの分離（2026-11-28 師匠の決定）

App Intents（Siri・ショートカット・Spotlight アクション）はビルド時に Xcode のツールチェーンが要る（`appintentsmetadataprocessor` は CommandLineTools に無い。2026-11-28 実測）。そこで次のように分ける。

```
nem.app/                          ← コア: CommandLineTools だけでビルド
  Contents/MacOS/ne                 機能の本体はすべてここ
  Contents/Resources/nem.sdef        外部操作の口 ①AppleScript（Apple Events）
  Info.plist: CFBundleURLTypes      外部操作の口 ②URL スキーム nemac://
  Contents/PlugIns/                ← プラグイン: Xcode でビルドして後から入れる（任意）
    neIntents.appex                 App Intents。①②を呼ぶだけの薄いつなぎ
```

- プラグインが無くても、コアは完全に動く。ショートカット.app からは「AppleScript を実行」「URL を開く」でコアの口を直接呼べる
- プラグインは別プロセスなので、エディタの状態に直接触れない。口を呼ぶ
- 組み込みの流れ: プラグインをビルド → `nem.app/Contents/PlugIns/` へコピー → `nem.app` を署名し直す → `pluginkit` で登録

### メモ: Siri そのものについて
アプリから Siri に文章を渡して答えを受け取る公開 API は無い（SiriKit・App Intents は Siri からアプリを呼ぶ向き）。M-x siri は Siri と同じ Apple Intelligence の端末内モデルを FoundationModels で直接呼ぶ（2026-11-28 実測: CLT でビルド・応答 約 2 秒）。

### 未検証（Xcode のライセンス同意後に探針で確かめる）
- ad-hoc 署名のコアに、後から入れた `.appex` を OS が拡張として認識するか（署名・登録の条件）
- App Intents Extension から Apple Events を送る権限（`com.apple.security.automation.apple-events` と同意の流れ）
