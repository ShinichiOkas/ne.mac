# 機能ごとの振る舞い — macOS の差分（nem.mac）

この文書は `docs/spec/features.md`（OS ニュートラルな共通仕様）に対する、nem.mac（macOS）だけの差分である。章の節番号に合わせる。Windows の差分は nem.win の `docs/osdepend/features.md`。

## §0 共通の約束

- **状態の置き場**: `~/.nem`。仕様の `<状態の置き場>/custom.json` は `~/.nem/custom.json`、`init.js` は `~/.nem/init.js`、`macros.json` は `~/.nem/macros.json`、`compile-commands.json` は `~/.nem/compile-commands.json`。
- **位置の単位**: バッファの「文字」は Swift の `Character`（拡張書記素クラスタ）の列。正規表現の照合は内部で UTF-16 に写して行い、結果を文字の番号に戻す（参考）。
- **正規表現**: ICU の書き方は NSRegularExpression で実現する。

## §1 Dired

- ホームの省略記号は `~`（見出しの行は `  ~/work/proj:` の形）。入口 `dired` の引数 `directory` は `~` 可。
- 並びの自然順は Finder と同じ（数字を数として比べ、大小を区別しない比較）。
- 権限の 9 字は POSIX の `rwxrwxrwx`。
- ごみ箱へ移す（`delete-by-moving-to-trash` が t の既定）のは OS のごみ箱への移動。
- 保留: `~`（バックアップに印）は、バックアップを作らないため保留。

## §2 compile

- プロジェクトの種類（同梱の `project-types.js`）の mac だけの扱い:
  - `swift`（目印 `Package.swift`・コマンド `swift build`）を登録する。
  - `xcode`（目印 `*.xcworkspace`・`*.xcodeproj`・コマンド `xcodebuild`）は `nem.platform === "mac"` のときだけ登録する。
  - `gradle` は目印 `gradlew`・コマンド `./gradlew build`（Windows 以外）。
  - 同梱のファイルでの登録の順（優先順位）は swift・xcode・cargo・go・node・gradle・cmake・make。
- 走らせ方: `$SHELL -l -c <command>`（`$SHELL` が無ければ `/bin/zsh`）。環境に `TERM=dumb`・`NO_COLOR=1`・`CLICOLOR=0` を足す。標準入力は空、標準出力と標準エラーは混ぜる。
- 書式の例の見出しは `-*- compilation; directory: ~/work/ne.mac -*-`。

## §3 grep

- `grep.js` が探す ripgrep の場所: `/opt/homebrew/bin/rg`・`/usr/local/bin/rg`・`~/.cargo/bin/rg`（どれかにあれば `grep-command` の既定値だけを `<rgのパス> -n --no-heading --color=never -e` にする）。
- シェルの引用は `'…'`、中の `'` は `'\''`。
- registry.json はコアの宣言の既定のまま出す（nem-spec）。

## §4 シェルのコマンド

- 走らせ方: `$SHELL -l -c <command>`（無ければ `/bin/zsh`）、いまのバッファのディレクトリで。環境に `TERM=dumb` を足し、`LANG` が無ければ `ja_JP.UTF-8`。標準出力と標準エラーは混ぜる。`shell-command-on-region` は領域の文字列を UTF-8 で標準入力に渡す。

## §16 Survival Card

- 2 行目の Meta の言い方は「M-x は Option を押しながら x（または ESC の後に x）」。
- `siri` は提供元 `apple`（端末内の Apple Intelligence）に渡す。同梱の JS（ai-presets.js）の派生。

## §17 customize

- キー: M-x・`⌘,`（macOS のメニュー「設定…」）。

## §18 Markdown のプレビュー

- 相対の参照で返す画像の拡張子は、共通の一覧に加えて `heic`・`tif`・`tiff`。
- 頁の中の JS を走らせない（`javascript:` のリンクが頁を書き換えるのを確かめたので止めた）。共通の必須ではない。
- 実行されうる種類の判定: UTType が executable・application・script・package・bundle に当たるものと、拡張子の表（`command`・`tool`・`terminal`・`sh`・`py`・`scpt`・`workflow`・`pkg`・`dmg`・`webloc`・`fileloc` ほか）。
- 基準の場所の形: `nem-preview://local/<ディレクトリ>/`（WKURLSchemeHandler が画像と CSS だけを返す）。
- ウェブ表示の部品は WKWebView。

## §19 フレーム

- OS の窓の切り替えのキーは `⌘\``。

## §20 list-buffers

- 例の中のパスは `/Users/me/work/x/main.swift` のような絶対パス。

## §22 版の表記と version

- 番号は根の `version.txt` に置き、`Resources/Info.plist`（`CFBundleShortVersionString`）・`NemVersion.number`・nem-mcp と同じ値に保つ（selftest が確かめる）。commit とビルドの日時（秒まで）は `scripts/build-app.sh` が組んだ nem.app の `Info.plist` に `NemCommit`・`NemBuildTime` として書く。
- `<場所>` は nem.app のパス。起動の始め（Editor の初期化）に自分の `Info.plist` の値を覚え、呼ばれたときにディスクの `<場所>/Contents/Info.plist` を読む（実行はしない）。理由の文は `起動した場所に nem.app がありません`・`版の情報を読めません`・`版の番号・commit・日時の情報がありません`。nem.app の外（`swift run`・撮影・nem-spec）で動いているときは、commit は不明、日時は起動した時の実行ファイルの更新日時で、4 の形・場所は実行ファイルのパスになる。
- 既知の保留の記録: 実際の置き換え（install.sh で入れ直す）の検知は、撮影の起動の中で同じ場所の `Info.plist` を書き換えて確かめた。
