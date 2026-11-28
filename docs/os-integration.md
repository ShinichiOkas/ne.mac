# OS・アプリ連携の対応表

方針（師匠の宣言 2026-11-28）: 「Mac os Nativeという以上、spotlight, siri,などの基本的なOSとアプリの連携機能には全て対応する。」

状態: ✅ 対応済み ／ 🟡 一部 ／ ⬜ 未着手。実装はすべてネイティブ（Swift）で行う。

| 連携 | 内容 | 使う仕組み | 状態 |
|---|---|---|---|
| Finder から開く | ダブルクリック・ドロップ・「このアプリで開く」 | CFBundleDocumentTypes・`application(_:openFiles:)` | 🟡 実装済み・未検証 |
| 最近使った項目 | Dock の右クリック・ファイル > 最近使った項目 | NSDocumentController.noteNewRecentDocumentURL | ⬜ |
| Dock メニュー | 開いているバッファ・新規 | `applicationDockMenu` | ⬜ |
| ドラッグ＆ドロップ | ファイル・テキストを窓へ | NSDraggingDestination | ⬜ |
| タイトルバーのプロキシアイコン | 書類アイコンのドラッグ・⌘クリックでパス | representedURL | ✅ |
| 編集中の印 | 閉じるボタンの黒点 | isDocumentEdited | ✅ |
| クリップボード | 他アプリとのコピー・ペースト | NSPasteboard | ✅ |
| サービス | 選択範囲を他アプリのサービスへ／他アプリから ne へ | NSServices・validRequestor | ⬜ |
| 共有 | 共有メニュー | NSSharingServicePicker | ⬜ |
| Spotlight（検索） | ne で書いたファイルのテキストが引ける | 通常のテキストは OS が索引。独自形式なら Spotlight importer | ⬜ 調査 |
| Spotlight（アクション） | Spotlight から ne のコマンドを実行 | App Intents | ⬜ ※Xcode 要 |
| Siri | 「ne でメモを開いて」など | App Intents ＋ App Shortcuts | ⬜ ※Xcode 要 |
| ショートカット.app | ne の操作をショートカットに組む | App Intents | ⬜ ※Xcode 要 |
| AppleScript | `tell application "ne"` | sdef（スクリプト辞書） | ⬜ |
| URL スキーム | `ne://open?path=...&line=` | CFBundleURLTypes | ⬜ |
| Handoff | 他の Mac・iPhone と作業の受け渡し | NSUserActivity | ⬜ |
| 音声入力 | fn fn の音声入力 | NSTextInputClient（IME と同じ口） | 🟡 未検証 |
| 作文ツール（Apple Intelligence） | 書き直し・校正・要約 | NSServicesMenuRequestor・Writing Tools API | ⬜ |
| スペルチェック・辞書引き | 右クリック・3 本指タップで辞書 | NSSpellChecker・showDefinition | ⬜ |
| テキスト置換・絵文字 | システムのユーザ辞書・⌃⌘Space | NSTextInputClient | 🟡 未検証 |
| 日本語 IME | 変換・候補窓の位置 | NSTextInputClient | 🟡 未検証（実キーボード） |
| ダークモード・アクセントカラー | 外観の追従 | 動的な NSColor | ✅ |
| フルスクリーン・タブ・Stage Manager | 窓の標準機能 | NSWindow tabbingMode | 🟡 フルスクリーンのみ |
| 自動保存・バージョン | 版の履歴・クラッシュ後の復元 | NSDocument の autosave・NSFileVersion | ⬜ 方針要（Emacs の作法との兼ね合い） |
| 状態の復元 | 再起動で窓・バッファを戻す | NSWindowRestoration | ⬜ |
| iCloud Drive | iCloud 上のファイルの編集・競合 | NSFileCoordinator・NSFilePresenter | ⬜ |
| 外部での変更の検出 | 他のアプリが書き換えたら知らせる | NSFilePresenter / DispatchSource | ⬜ |
| 通知 | 長い処理の完了など | UserNotifications | ⬜ |
| アクセシビリティ | VoiceOver で読める | NSAccessibility（テキスト領域のロール） | ⬜ |
| 印刷・PDF 書き出し | ⌘P | NSPrintOperation | ⬜ |
| Quick Look | ファイルの下見 | QLPreviewPanel | ⬜ |
| メニューの検索 | ヘルプ > 検索でコマンドを引く | 標準メニュー（全コマンドをメニューに載せる） | ⬜ |

## 未決

- **App Intents（Siri・ショートカット・Spotlight アクション）にはビルド時に Xcode のツールチェーンが要る**（`appintentsmetadataprocessor` は CommandLineTools に無い。2026-11-28 実測）。CLAUDE.md の「CommandLineTools だけでビルド」と衝突する
