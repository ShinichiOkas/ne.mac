# nem — macOS ネイティブの Emacs 系エディタ

Mac 専用に、ゼロから設計した軽量で速い Emacs 系エディタ。

- **Swift + AppKit**。描画は CoreText で自前に行う。IME（日本語入力）は `NSTextInputClient` で受ける
- **言語は JavaScript**（OS 標準の JavaScriptCore）。`~/.nem/init.js` を起動時に読む
- Emacs の作法（バッファ・窓・ポイント・マーク・kill ring・ミニバッファ・キーマップ）を保つ。Elisp との互換は狙わない

## 使い方

```sh
./install.sh            # selftest → nem.app を組んで ~/Applications へ。`nem` コマンドを ~/.local/bin へ
nem file.txt             # 開く（起動中なら同じ窓で。無いファイルは新しいバッファ、保存でできる・Emacs と同じ）
nem +12 main.c           # 12 行目で開く
nem ~/work               # ディレクトリは Dired
```

`nem` コマンドは URL（`nemac://open?path=…&line=…`）で nem.app に渡す（`open -a` に無いファイルを渡すと起動前に止まるため）。URL で受けるのは「開く」だけ。起動していなければ起動し、`*scratch*` のカレントディレクトリはコマンドを打ったディレクトリになる。

`swift run nem` でも起動できる（開発用）。

アプリのアイコンは `icons/NEicon.jpeg` から `swift scripts/make-icon.swift icons/NEicon.jpeg Resources/AppIcon.icns` で作る（1024 の中に角を丸めた 824 の四角・影。16〜1024 の各大きさを .icns に）。

## 実装済みのキー（v0.1 骨格）

| 種類 | キー |
|---|---|
| 移動 | C-f C-b C-n C-p C-a C-e M-f M-b M-< M-> C-v M-v C-l、矢印・Home・End・PageUp/Down |
| 編集 | C-d DEL C-k M-d M-DEL C-o RET TAB C-/ C-_ C-x u |
| 領域 | C-SPC（C-@）C-w M-w C-y C-x h C-x C-x |
| ファイル | C-x C-f C-x C-s C-x C-w C-x C-c |
| バッファ | C-x b C-x k C-x C-b |
| 補完 | ミニバッファで TAB：共通の頭まで補完、伸ばせなければ *Completions* に一覧。M-x では SPC で語の区切りまで・? で一覧・RET は唯一に決まれば補完して実行。ファイル名（大小を区別しない・ディレクトリに /）とバッファ名も TAB で補完 |
| ディレクトリ | バッファごとにカレントディレクトリ（default-directory）を持つ。M-x cd（ディレクトリだけ補完）・M-x pwd。ファイルのバッファはそのディレクトリ、新しいバッファは今のバッファのを受け継ぐ。相対パス・C-x C-f の初期値・M-x terminal の開く場所に使う。端末ではシェルの OSC 7 を追う |
| 履歴 | ミニバッファで M-p / M-n（↑ / ↓）。コマンド・ファイル名・バッファ名・その他で別々。~/.nem/history.json に残し次の起動でも使える（savehist-mode。M-x clear-minibuffer-history で消す）。伏せ字の入力は残さない |
| 設定 | M-x set-option（名前を補完・型で検める。C-u でこのバッファだけ）・describe-option・save-options（~/.nem/custom.json）。font-size・font-family・tab-width・indent-tabs-mode。JS から ne.defineOption / ne.setOption |
| 画面 | 長い行は折り返す（既定）。C-x x t で横スクロールに切り替え、C-x < / C-x > で横へ送る。行番号は M-x display-line-numbers-mode（このバッファ）か設定項目 display-line-numbers（全部のバッファ。既定はオフ。⌘, の設定画面から保存できる）。C-n / C-p は画面の行で動く（line-move-visual）。全角は半角 2 つ分の桁に置き、Markdown の表はファイルを書き換えずに桁を揃えて見せる。日本語の字間を詰めたいときは font-family を Osaka-Mono（全角が半角のちょうど 2 倍）にする（仕様は docs/spec/display.md） |
| マウス | クリックで窓を選びカーソルを移す・ドラッグで領域・2 回押しで語・ホイールでスクロール。端末の中のアプリがマウスを求めれば（vim・htop など）アプリへ送る。端末でドラッグするとコピーの状態に入る |
| 端末 | Shift+Enter は ESC CR（Claude Code などの入力欄で改行）。出力が多くても速い（写しは 1 コマに 1 回。速さは swift run -c release nem-bench で測れる） |
| モードの形 | fundamental-mode → special-mode（一覧・表示: q 閉じる・g 読み直す・SPC/DEL 頁・h 説明）／ text-mode（.txt）／ prog-mode（C-x C-; / M-; でコメントの付け外し）。c 系は prog-mode の子、Dired・*compilation*・*Help* などは special-mode の子。マイナーモード: C-x C-q（read-only-mode。モードラインは %%）・M-x auto-fill-mode（打ちながら折り返す）、JS で global: true の全体のマイナーモードも |
| Markdown | .md を開くと markdown-mode（text-mode の子）。見出し（階層ごとの色）・太字・斜体・打ち消し・コード（背景）・リンク・画像・引用・リスト・チェックボックス・表・水平線を見た目で出し、``` のコードブロックの中は言語のモードで色付け。C-c C-c p でプレビュー（別の窓・打つと追従・ダークモード・コードも同じ色付け）。RET でリストの続き、C-c C-x チェックボックス、C-c C-s b/i/c/s 太字・斜体・コード・打ち消し、C-c C-l リンク、C-c C-n / C-c C-p 見出しへ |
| モード | ファイル名でモードを選ぶ（同梱: c・c++・java・js・swift。Resources/scripts/*.js）。TAB・RET・} で字下げ、色付け。M-x describe-mode。JS から ne.defineMajorMode / ne.defineMinorMode / ne.addHook / ne.setFace |
| 置換・検索 | M-%（query-replace）・C-M-%（正規表現）・C-M-s / C-M-r（正規表現の isearch。書き方は ICU、置換は $1） |
| 編集 | M-y・M-q（fill-column）・M-h・レジスタ C-x r s / i / SPC / j・M-x shell |
| 文字コード | UTF-8・CP932、改行 LF・CRLF を自動で判別し保存で保つ（モードラインの U: / S\\）。C-x RET f で変える、C-x RET r で読み直す |
| ヘルプ | <f1> k / c / w / x / o / a / m / b、<f1> <f1> で一覧（C-h は DEL のまま）。<f1> t で nem の基本の操作の一覧（*nem Survival Card*） |
| シェル | M-!（1 行はエコー領域、長ければ *Shell Command Output*。C-u で挿入、末尾 & は端末で裏に）・M-\|（領域を入力に。C-u で置き換え）。今のディレクトリで動く。shell-command-timeout（既定 30 秒） |
| grep | M-x grep: ファイルの中を探して *grep*（grep-mode・compilation-mode の子）に出し、C-x ` / M-g n / RET で結果の場所へ、g でもう一度。コマンドは grep-command（既定 grep -rnHI --exclude-dir=.git -e。ripgrep が入っていれば Resources/scripts/grep.js が rg にする）。grep {pattern, directory} と呼ぶと結果の行を返す（AI・MCP 向け） |
| ビルド | M-x compile: 今のディレクトリから上へプロジェクトの根を探し、種類から既定のコマンドを出す（swift build・cargo build・go build ./...・yarn/pnpm/npm run build・./gradlew build・cmake・make・xcodebuild。表は Resources/scripts/project-types.js、ne.defineProjectType で足せる）。裏で走り *compilation* に出る。C-x ` / M-g n / M-g p でエラーの場所へ、*compilation* で RET・g（再実行）・C-c C-k（止める）。走らせたコマンドはプロジェクトごとに ~/.nem/compile-commands.json に覚える |
| 語の補い | M-/: ポイントの前の語を、バッファにある語で補う（近い順に前 → 後ろ → ほかのバッファ。続けて押すと次の候補、尽きたら元に戻す） |
| Dired | C-x d（C-x C-f でディレクトリを開いても）。d 消す印・u 外す・x 印のものを消す（既定はゴミ箱へ・delete-by-moving-to-trash）・C 写す・RET/f 開く・^ 上へ・s 名前順／日付順・g 読み直し・q 閉じる |
| 設定画面 | M-x customize（または ⌘,）: *Customize* に設定項目と顔（色）を並べる。RET で変える（t/nil は切り替え、顔は「fg=#c03030 bold」）、C-c C-c で ~/.nem/custom.json に保存、r で既定に戻す。各項目に 既定・変更（未保存）・保存済み を表示。customize-group / customize-option で絞る |
| フレーム | C-x 5 2（新しい macOS の窓）・C-x 5 0（閉じる）・C-x 5 1（これだけ残す）・C-x 5 o（次へ。⌘` も）・C-x 5 f / C-x 5 b / C-x 5 d（新しい窓でファイル・バッファ・Dired）。窓の分割（C-x 2 など）はフレームごと。赤いボタンはフレームが複数ならその窓だけ閉じる |
| AI | M-x ai: やってほしいことを書くと、AI が nem のコマンドをツールとして呼びながら進める（AD-2。経過は *AI*、C-g で止める）。提供元は ollama（既定 gemma4:31b-cloud）・anthropic・openai・grok。指示とツールの組は JS（ne.defineAIPreset・Resources/scripts/ai-presets.js・ai-preset）。大きなファイルは部分ごとに: search-lines・buffer-lines・apply-patch（unified diff）・replace-text・create-file。nem の拡張も作れる（load-file・ne.setTimeout・ne.setBufferText）。例: gemma4:31b が独力で M-x hanoi を作った・5 万行のファイルの 1 行を直した（docs/examples）。画面なしで swift run nem-agent <dir> "<依頼>" |
| 外から（AD-3） | 起動中の nem は ~/.nem/nem.sock でコマンドを受ける。nem-mcp（install.sh が ~/.local/bin に置く）が MCP として取り次ぐので、Claude Code などから開いているバッファを読める（claude mcp add nem -- ~/.local/bin/nem-mcp）。既定は読むだけ、M-x set-option remote-allow-write t で書き換えも |
| マクロ | C-x ( / C-x ) / C-x e（続けて e で繰り返し、C-u 0 で誤りが出るまで）、C-u C-x ( で足す、F3 / F4。M-x describe-kbd-macro で中身（コマンドと引数の列）、M-x name-last-kbd-macro でコマンドにする（AI のツールにもなる。~/.nem/macros.json に保存し、起動時に戻る）。M-x list-kbd-macros・delete-kbd-macro |
| IME | ESC・C-x などの前置きキーの直後の 1 打は IME を通さず英字のキーとして受ける（IME オンのままで ESC x が M-x）。M-x の入力中は入力ソースを英字に切り替え、終われば戻す |
| 窓 | C-x 2 C-x 3 C-x o C-x 0 C-x 1 |
| 検索 | C-s C-r（インクリメンタル。小文字だけなら大小無視） |
| AI | 領域を選んで M-x llm → 選んだ LLM の応答で置き換え（M-x siri は端末内の Apple Intelligence 固定）。C-/ で戻せる |
| 端末 | M-x terminal（ログインシェル）。`nem.call("terminal", {command: "claude"})` で Coding agent を直接。C-x・M-x・C-c 以外のキーは端末へ。C-c C-c で C-c を送る、C-c C-j でエディタ操作（移動・検索・コピー）、C-c C-k で戻る。⌘V は端末へ貼り付け |
| 前置引数 | C-u（4）・C-u C-u（16）・C-u 数字・M-0〜M-9・M--。M-g g（goto-line） |
| 調べる | M-x describe-command：引数・戻り値・ツール定義を *Help* に出す |
| その他 | M-x M-: （JS を評価） C-g、ESC を Meta の前置きに使える |

Option キーが Meta。⌘ のメニュー（⌘S・⌘O・⌘Z・⌘C/⌘V など）は Mac の作法どおりに動く。

キーは割り当て済みで、中身がまだ無いコマンドは「未実装: 〜」と答える（query-replace、universal-argument、yank-pop、goto-line、補完など）。

⚠ macOS の既定では C-SPC が入力ソースの切り替えに取られている。マークは C-@（Ctrl+2）でも置ける。

## LLM

| 提供元 | 既定のモデル | API キー |
|---|---|---|
| apple | 端末内（Apple Intelligence） | 不要 |
| ollama | gemma4:31b-cloud（`$OLLAMA_HOST` か localhost:11434） | 不要 |
| anthropic | claude-opus-5-5 | キーチェーン or `ANTHROPIC_API_KEY` |
| openai | gpt-5 | キーチェーン or `OPENAI_API_KEY` |
| gemini | gemini-2.5-pro | キーチェーン or `GEMINI_API_KEY` |
| grok | grok-4 | キーチェーン or `XAI_API_KEY` |

- `M-x llm-select-provider` で選ぶ／`M-x llm-set-model`／`M-x llm-list-models`（実際に出ているモデルを一覧）
- `M-x llm-set-api-key` でキーチェーンに保存（入力は伏せ字）。Finder から起動したアプリはシェルの環境変数を引き継がないので、キーチェーンを推奨
- ⚠ openai・gemini・grok の既定モデル名は実キーで確かめていない。`M-x llm-list-models` で確かめて `M-x llm-set-model` で選ぶ

## user package（JavaScript）

```js
// ~/.nem/init.js
nem.defineCommand("insert-date", () => nem.insert(new Date().toISOString()));
nem.bindKey("C-c d", "insert-date");
```

`nem.call(name, args)`（コマンドを構造化して呼び、戻り値を返す。誤りは例外）・`nem.commands()`（全コマンドのツール定義）・`ne.message / insert / point / gotoChar / bufferString / bufferName / runCommand / keys / bindKey / findFile / defineCommand`

```js
nem.call("search-forward", {string: "TODO", count: 2})   // → 移った位置
nem.call("buffer-info")                                  // → {name, file, point, line, ...}
```

## 構成

| ターゲット | 役 |
|---|---|
| `NemCore` | エディタの中核（Buffer・Marker・Window・Layout・Keymap・Editor・コマンド）。AppKit に依存しない |
| `NemScript` | JavaScript の口 |
| `nem` | AppKit のアプリ（`FrameView` が描画と IME） |
| `nem-selftest` | 中核の単体テスト（`swift run nem-selftest`） |

## 検証

- 単体: `swift run nem-selftest`
- 画面: `scripts/snapshot.sh Tests/ui/split.js out.png`。JS の台本でキーを流し、画面を PNG に書き出す（GUI の権限は要らない）

## ライセンス

MIT（`LICENSE`）。Emacs のコードは使っていない（操作の体系・キー・コマンドの名前を手本にした、独立の実装）。基本の操作の範囲は GNU Emacs Survival Card v31（GNU の refcards）を参考にしたが、カード自体はリポジトリに含めない。

