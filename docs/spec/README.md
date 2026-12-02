# nem 共通仕様（nem.mac ／ nem.win）

共通仕様の版: **0.1**（`nem.specVersion` が返す値。nem.win の spec-versioning.md の大.小） ／ 文書の版: **1**（2026-11-29。下の変更の記録の「版」の列。共通仕様の版とは別物） ／ 登録簿の形式: `nem-registry/1` ／ 正: nem.mac のソース（このリポジトリ）

## 目的

nem は「ネイティブの Emacs 系エディタ」である。macOS 版 **nem.mac**（このリポジトリ）と同じコンセプトで、Windows ネイティブ版 **nem.win** を作る（2026-11-29 師匠）。

- nem.win は**移植ではなくネイティブ実装**である。描画・入力・OS 連携は各 OS のやり方で作る。
- 一方で、**利用者・拡張・外のエージェントから見える面はできる限り揃える**。揃っていれば、次のものが両方でそのまま通じる。
  - 指の覚えたキー
  - `~/.nem` の設定と拡張（init.js）
  - AI の組（preset）
  - MCP につないだエージェントの使い方
- この仕様は「揃えるもの」を名前・形・振る舞いの水準で定める。読み手は nem.win の実装者（人と AI エージェント）である。nem.mac のソースを読まずに同じ振る舞いを作れることを目標に書く。

## 規範の強さ

| 印 | 意味 |
|---|---|
| **必須** | 揃えないと互換が壊れる。名前・引数・型・既定値・戻り値の形・ファイル形式・手順（プロトコル）・キー割り当て |
| **推奨** | 揃えるのが望ましい。表示の細部（空白の量・強調）・速さの目標 |
| **参考** | nem.mac の作りの説明。外から見えない内部の数（端末の再描画の依頼の回数・jit-lock の範囲など）。揃えなくてよい |
| **固有** | OS ごとに違ってよい。章ごとに Windows での対応案を添える（platform.md にまとめる） |

**文言の扱い**（全章共通）: 台本に入る文言——コマンドの戻り値の文字列（`ok: …` など）・`buffer-lines`／`search-lines` の書式・`describe-command` の文・`*grep*`／`*compilation*`／`*AI*` の見出しと終わりの行・エコーの文言（誤りの文言を含む）——は**必須**（一字一句そろえる）。AI や外のエージェントが読む面だからである。それ以外の doc・説明・プロンプトの言い回しは比べない（commands.md §0・conformance.md §2・features.md §0 に同じ文）。

**既知のバグ**: 章の中で「バグ（nem.mac を直す予定・nem.win はまねない）」と書いたものは、nem.mac の現状を仕様にしない。nem.win は正しい振る舞いで作る。

各章は節ごとに根拠のソースを `（根拠: Sources/…）` で示す。仕様とソースが食い違ったら、**nem.mac のソースの振る舞いが正**である。仕様の側を直す（「文書ごとの正の向き」: この仕様は実装が正）。ただし食い違いがバグなら nem.mac を直して仕様に合わせる。

## 仕様の範囲

共通仕様は次の 4 つでできている。どれも nem.win が揃える対象（**必須**）。

| もの | 中身 |
|---|---|
| `docs/spec/`（この文書群） | 章と、機械出力 `generated/`・振る舞いの台本 `conformance/*.json` |
| `docs/architecture.md` | アーキテクチャの決定 AD-1〜AD-6（コマンドの面・マクロと AI のツール・MCP・端末・コアと JS の境界・AI の三つの道） |
| `docs/survival.md` | 基本の操作（GNU Emacs Survival Card v31）の対応と、保留の一覧 |
| **同梱の JS `Resources/modes/*.js`** | 共有物。nem.win は**このファイルをそのまま読む**（書き写さない。OS で違う中身は `nem.platform` の分岐としてこのファイルの中に置く）。言語モード・プロジェクトの種類・AI の組・grep の既定を宣言する。どれがコアの宣言でどれが JS の宣言かは options-modes.md §7。取り込み方は未決 W-9（platform.md §4） |

## 章

| 章 | 内容 |
|---|---|
| [concepts.md](concepts.md) | データモデル: バッファ・位置の単位・mark と領域・kill ring・取り消し・窓・フレーム・ミニバッファ・レジスタ・前置引数 |
| [commands.md](commands.md) | コマンドの仕組み（AD-1・AD-2）: 宣言・値の型・引数の検査・call と run・マクロの記録・主なコマンドの戻り値 |
| [keys.md](keys.md) | キーの書き方・OS のキーから名前への変換・キーマップの引き順・端末のキー・IME の制御 |
| [options-modes.md](options-modes.md) | 設定項目・customize・メジャー/マイナーモード・フック・色付け・顔 |
| [js-api.md](js-api.md) | 拡張言語 JavaScript の API（グローバル `nem`）・読み込み順・同梱の JS |
| [remote-mcp.md](remote-mcp.md) | 外部操作の口（AD-3）: ソケットの手順・許可・nem-mcp・ツール名の変換 |
| [ai.md](ai.md) | LLM の提供元・API キー・M-x ai のエージェント・AI の組（preset）・AD-6 |
| [terminal.md](terminal.md) | バッファの中の端末（AD-4）: 制御列・キー・マウス・画面の写し方 |
| [display.md](display.md) | 画面: 桁（全角は 2）・折り返しと横スクロール・上下の移動・行番号・表の桁揃え |
| [files-state.md](files-state.md) | `~/.nem` の中身と JSON の形・文字コードと改行・起動の口・インストール |
| [features.md](features.md) | 機能ごとの振る舞い: Dired・compile・grep・shell-command・マクロ・検索と置換・ヘルプ・customize ほか |
| [platform.md](platform.md) | Mac と Windows の対応表（固有のものの一覧と Windows の案）・未決の判断 |
| [conformance.md](conformance.md) | 揃っていることの確かめ方: 登録簿の突き合わせ（spec-diff）と振る舞いの台本 |
| [generated/](generated/) | **機械出力**（`swift run nem-spec`）: コマンド・設定項目・モード・顔・フック・キー割り当ての表と registry.json |

## 共通の核（一目で）

nem.win が必ず揃えるもの。詳細は各章。

1. **操作はすべて名前付きコマンド**（AD-1）。キー・M-x・JS・外部の口・LLM のツールは、どれもコマンドを名前で呼ぶだけである。
   - コマンドの名前・引数（名前・型・既定値・必須）・戻り値の形は、`generated/registry.json` と一致させる。
   - 比べ方は `scripts/spec-diff.py`。
2. **キーボードマクロと AI のツールは同じコマンドの集合**（AD-2）。マクロは `{name, args}` の列で記録する。既定値のままの引数は記録に入れない。
3. **コアと JS の境界は「何度も走るか」**（AD-5）。
   - コア: 一打ごと・描画ごとに走るもの、処理の本体、OS・秘密・プロセスに触れるもの。nem.win ではネイティブで書く。
   - JS: 宣言（設定値・文法・キー割り当て・テーマ）と、たまにしか走らない処理（言語モード・プロジェクトの種類・AI の組）。
   - 境界は両版で同じにする。同梱の JS（`Resources/modes/*.js`）は仕様の一部で、**両版で同じファイルを読む**（必須。「仕様の範囲」）。
4. **JS の API**（グローバル `nem`、別名 `ne`）は名前・引数・意味を揃える。JS エンジンは何でもよい（固有）。
5. **`~/.nem` の形式**（init.js・custom.json・macros.json・compile-commands.json・history.json）を揃える。片方で作った設定を、もう片方へ写して使えるようにする。
6. **外部操作の口**（AD-3）。
   - 1 行 1 JSON の手順、既定は読むだけ、`remote-allow-write`、MCP のツール名の変換規則を揃える。
   - つなぎ方（Unix ソケットか名前付きパイプか）は固有。ただし nem-mcp からの見つけ方は決めて揃える。
7. **AI**（AD-6）。三つの道は ① `M-x ai`（手軽・育てない）、② 外のエージェント＋MCP、③ 端末の中の CLI エージェント。
   - 提供元の名前・設定の名前・組（preset）の形・ツールの定義の作り方を揃える。
   - API キーは OS の秘密の保管庫に置く（固有）。
8. **基本の操作は GNU Emacs Survival Card v31**（2026-11-29 師匠）。カードと違える点は両版で同じにする。
   - C-h は DEL のまま、ヘルプは `<f1>`。
   - Mail は外す。
   - 正規表現は ICU 流。
   - 文字コードは UTF-8・CP932、改行は LF・CRLF。
   - 保留の一覧は docs/survival.md。
9. **UI ファースト・未実装は「未実装: 名前」と答える**。登録簿には載せる（`implemented: false`）。

## 揃えないもの（固有）

- 描画（CoreText ／ DirectWrite など）
- 窓の仕組み
- OS 連携（Spotlight・Siri・Finder ／ エクスプローラー・ジャンプリストなど）
- 秘密の保管庫
- PTY（openpty ／ ConPTY）
- 既定のシェルとフォント
- インストーラ
- JS エンジン

一覧と Windows の案は [platform.md](platform.md)。

## 仕様の更新の約束

- nem.mac でコマンド・設定項目・モード・キーを変えたら、`swift run nem-spec` で `generated/` を作り直してコミットする。
  - 生成物は手で直さない。
  - 差分がそのまま nem.win への変更通知になる。
- 振る舞いを変えたら、該当の章を直す。
  - 文書の版（変更の記録の「版」の列）を上げるのは、互換が壊れる変更（名前の変更・形の変更）のときだけ。共通仕様の版（`0.1`）の上げ方は nem.win の spec-versioning.md（S-67）。
  - 変更は下の「変更の記録」に 1 行足す。
- nem.win が先に良い形を見つけたら、nem.mac に提案して両方を直す（片方だけを変えない）。

## 変更の記録

| 日付 | 版 | 内容 |
|---|---|---|
| 2026-11-29 | 1 | 初版。nem.mac の f3bb2be 以降（nem への改名後）の状態を写した |
| 2026-11-29 | 1 | 不具合を直した: apply-patch の `---`／`+++` の行とずれ・構造化の grep（directory・時間切れ・件数）・正規表現のエスケープと大小・shell-command の `timedOut`・compile の出力の読み方・文字コードの名前の往復と BOM・revert-buffer の判定・list-buffers の RET／f・fill-paragraph の接頭辞（features.md・files-state.md） |
| 2026-11-29 | 1 | 章の食い違いを解消し、規範の強さを整えた: 仕様の範囲（architecture・survival・同梱の JS）を明記、文言の扱いを 1 つに（台本に入る文言は必須）、`returnType` と spec-diff の比較の広がり・台本の実行器の隔離と段 `remote`（台本 21 本）を conformance に、JSON の正規形と describe-command の文法を commands.md に、コアと同梱の JS の振り分け表を options-modes.md §7 に、未決を platform.md §4（W-9〜W-23）に集めた。直した後の振る舞い（call-command の never・整数でない数・custom.json の型・grep.js・setFace・faces の順・revert-buffer・apply-patch の戻り値・describe-command・defineProjectType・kill-line の 0）を全章にそろえた |
| 2026-11-30 | 1 | AD-5 のとおり `siri` をコアから同梱の JS（ai-presets.js）へ移した。コアは汎用の `llm {provider?}` だけ。`siri` の引数の形が `args:object=null` に変わる（ai・commands・features・platform・js-api・options-modes・conformance） |
| 2026-11-30 | 1 | AD-5 を決める前からコアに残っていたものを同梱の JS へ移した。**nem.win が追うこと**: ① JS の API を 2 つ足す `nem.setModeSyntax`・`nem.setSurvivalCard`（js-api §3.6） ② 同梱のファイルが 6 つに（`survival-card.js` を追加。`<f1> t` の中身はここ） ③ 設定項目 3 つを同梱の JS が宣言する `llm-instructions`・`llm-default-models`（ai-presets.js）・`compilation-error-regexp`（project-types.js）。コアはこの値を読み、指示・既定モデル・エラーの行の正規表現をコアに書かない ④ `compilation-mode`・`grep-mode` の色付けの規則は JS が宣言する。⑤ `compilation-mode`・`grep-mode` は同梱の JS を読む前にコアで登録しておく（js-api §7.7） ⑥ ollama と apple 以外でモデル名が空なら、HTTP を送らずに誤り。`M-x ai` は提供元を問わず始める前に同じ誤り（ai.md。文言もそこ）。足した宣言はファイルの末尾の別の即時関数なので、API が未対応の版でも前半の宣言は読める。キー割り当てと顔の既定の JS への移動は保留（platform §4） |
| 2026-11-30 | 1 | grep の結果の行の読み方を compile 用の設定から分けた。**nem.win が追うこと**: ① 同梱の `grep.js` が設定項目 `grep-result-regexp` を宣言する。コアは `grep-mode`（とその子）のバッファをこれで、ほかを `compilation-error-regexp` で読む ② 利用者の正規表現で組が足りない・当たらないときも落ちない（組 3 は任意） 既定の読み方そのものは変えていない |
| 2026-11-30 | 1 | **nem.win 向けに明記**: Windows には標準の grep が無い。道具（`grep-command`）と出力の読み方（`grep-result-regexp`）は 1 組で扱い、どちらも設定項目にする。既定値は OS ごとでよい（features §3 の頭） |
| 2026-12-01 | 1 | 画面の章 display.md を新しく書いた（師匠: テキストエディタの範囲で、端末でできる程度の表示と、長い行の折り返し・横スクロール、行番号）。**nem.win が追うこと**: ① 字は桁のマス目に置く（全角 2 桁。幅の規則は display.md §1） ② 折り返し（既定）と横スクロール: 設定項目 `truncate-lines`、`toggle-truncate-lines`（`C-x x t`）、`scroll-left`（`C-x <`）・`scroll-right`（`C-x >`） ③ **`next-line`・`previous-line` の振る舞いが変わる**: 折り返しの表示では画面の行で動き（`line-move-visual`、既定 true）、保つ桁は表示の桁。`scroll-up-command` 系の `lines` も表示行 ④ 行番号: `display-line-numbers`（既定 false）・`display-line-numbers-mode`。fundamental-mode の層の基本の機能 ⑤ 表の桁揃え: 文法の宣言の鍵 `alignTables`、同梱の `markdown.js` が true にする ⑥ 顔 `bold-italic` と `markdown.js` の `***` の規則 ⑦ 画面の無い環境の窓は本文 80 桁 × 20 行。台本 22-display を足した。名前は GNU Emacs に従う（commands.md §10） |
| 2026-12-01 | 1 | 不具合を直した。**nem.win が追うこと**: ① 起動用のコマンドで起こしたとき、`*scratch*` のディレクトリはコマンドを打ったディレクトリ（concepts.md §2.8・files-state.md §4.2） ② 端末へ基の文字 `<`・`M-<` を送れる（terminal.md §7.2） ③ 罫線 U+2500〜257F は全部の字を線で引く（display.md §11） ④ Markdown のプレビュー: 詰めたリストと入れ子・脚注の定義・GitHub の注記・参照の形のリンク・`\` のエスケープ・表の中の `\|`（共有の markdown.js）、**同じ文書の中へのリンクはプレビューの中で移る**（表示側の仕事。features.md §18） |
| 2026-12-02 | 1 | C 系の字下げの不具合を直し、共有の `c-family.js` の字下げを書き直した（引数を分けた後の行がずれたまま・コメントの中の `{`・波括弧の無い `if`・続きの行・`switch` の `case`。規則は options-modes.md §4.2）。**nem.win が追うこと**: ① `defineMajorMode` の新しい鍵 **`electricWhen`**（1 文字 → 正規表現。打った後の行が合うときだけ字下げ。options-modes.md §2.9・§4.1） ② 字下げの関数は `nem.bufferString()` で全文を読む ③ 台本 `conformance/23-indent.json` を通す |
| 2026-12-02 | 1 | nem.win の追加を取り込んだ（追跡表 S-66・S-67）。**nem.win が追うこと**: ① 版の表記 `nem 大版.小版.修正番号 (commit, 日時)` と、修正番号は実行ファイルを作り直して配るときだけ上げる（JS だけでは上げない）決まり（features.md §22）。nem.mac は `0.1.1` から ② コマンド `version`（引数なし・`string`・remote は `write`・recordable）。文面は W-34 のまま、場所は nem.mac では nem.app のパス。台本 `conformance/24-version.json`（型だけを見る） |
| 2026-12-02 | 1 | isearch の連打を仕様の文に合わせて直した（追跡表 S-55。nem.mac で再現した）: 失敗した後の `C-s`／`C-r` は前の一致が残っていても回り込む・正規表現の後ろ向きの連打はいまの一致の頭から探す（features.md §9）。**nem.win は既に仕様の文どおり**（追うことなし） |
| 2026-12-02 | 1 | 終了の確かめを nem.win に合わせた（追跡表 S-17・S-18。concepts.md §8）: ① 閉じるボタン・メニューの終了・OS の終了の求めでは、問う前に isearch・query-replace・キーの読み取り・前置きを終える（nem.mac で再現した。答えが検索に入った） ② OS のログアウト・システム終了で未保存があれば止めて問う（nem.mac は `applicationShouldTerminate`）。**nem.win は既に同じ**（追うことなし） |
| 2026-12-02 | 1 | 読めない `custom.json` を上書きしないようにした（追跡表 S-30。options-modes.md §1.6・files-state.md §1.3・§1.4）。起動の知らせの「読めなかったもの」に `custom.json` を並べ、保存は nem.win と同じ文言の誤りにする。BOM は読み飛ばし、空白だけは空のオブジェクト。**nem.win は既に同じ**（追うことなし） |
| 2026-12-02 | 1 | プレビューのリンクで開く種類を nem.win に合わせて絞った（追跡表 S-31。features.md §18）: 開くのは `http`・`https`・`mailto` と実行されない種類のローカルのファイルだけ、相対の参照で返すのは画像と CSS だけ、nem.mac は頁の JS も止めた（`javascript:` のリンクが頁を書き換えるのを確かめた。共通にするかは未決の提案）。nem.mac は基準の場所を `nem-preview://local/<ディレクトリ>/` にした（以前は相対の画像が出なかった）。**nem.win への提案**: `javascript:` のリンクで頁の JS が走らないかを確かめ、頁の JS を止めるかを決める |
| 2026-12-02 | 1 | **S-69**: nem.win の W-35（`nem.generate`）を取り込んだ。JS から LLM を 1 回呼ぶ `nem.generate(request)`（Promise）と `nem.cancelGenerate(tag)`、設定項目 `js-generate`（既定 t）、送信のエコーと `*Generate*`（js-api.md §3.11・ai.md §5.6）。検査の順と文言は nem.win と同じ。台本 `25-js-generate`・`25b-js-generate-nokey` を足し、実行器に `setup.llm`（偽の提供元）・`setup.llmKeys`・段 `sleep` を足した（conformance.md §2）。**nem.win が追うこと**: ① 実行器に `setup.llm`・`setup.llmKeys`（キーチェーン・環境変数・利用者の LLM の設定を読まない隔離を含む）を足し、この 2 本を通す（nem.win の tests/generate の台本と同じ中身で、v16 だけ OS に依らない形〈知らない提供元〉に替えた） ② apple は nem.mac では端末内モデルで生成する（nem.win は「使えません」で棄却。固有） |
| 2026-12-02 | 1 | **S-70・S-68**: nem.win の同梱の `doctor.js`（`M-x doctor`。`nem.generate` で LLM とチャット）と `tetris.js`（`M-x tetris`）を、nem.win の `modes/` から**同じバイトのまま** `Resources/modes/` に足した（js-api.md §5・§7.8・§7.9。登録簿にコマンド 18・設定項目 2・モード 2 が増える）。nem.mac のコアを直さずに動いた。台本 `30-doctor`（nem.win の tests/doctor と同じ中身）を足した。**nem.win が追うこと**: nem.win の `scripts/copy-modes.ps1` は、自分の `modes/` と submodule の `Resources/modes/` に同じ名前があると失敗する。`doctor.js`・`tetris.js`（と S-71〜76 の `packages.js`）は nem.mac の `Resources/modes/` に入ったので、**次に submodule を上げるとき nem.win の `modes/` の写しを消す** |
| 2026-12-02 | 1 | **S-71〜S-76**: nem.win の W-36（パッケージ）を取り込んだ。① user package の置き場 `user-scripts-directory`（既定 `~/.nem/scripts`）と読み込みの順（既定値 → custom.json → built-in package → user package → init.js → コマンドラインのファイル。files-state.md §1.3）② `package-load-list`（custom.json だけが効く）③ パッケージのヘッダ（`Version`・`Package-Requires`・`Keywords`・`URL`・`Author`）と要求の判定・読まなかった物の知らせ ④ `nem.packages()`（`notes` つき）・`nem.features()`（12 の機能・全部 1.0）・`nem.specVersion`（`"0.1"`）（js-api.md §3.12） ⑤ 同梱の `packages.js`（nem.win と同じバイト）の `M-x list-packages`・コアの `describe-package`（`<f1> P`）⑥ 起動の引数 `-q`・`--no-init-file`（custom.json・user package・init.js を読まず、custom.json に書かない。nem.mac の起動用のコマンドは `open -n` で新しい nem を起こす）。検証用に環境変数 `NEM_HOME`（状態の置き場）を nem.mac にも足した。台本 `26-packages`。文言は nem.win のソースから写した。**nem.win が追うこと**: ① 台本 26-packages を通す ② 次に submodule を上げるとき、`modes/` の `packages.js`・`doctor.js`・`tetris.js` を消す（copy-modes.ps1 が同じ名前で失敗する）|
| 2026-12-02 | 1 | **版の言葉の突き合わせ**: この README の先頭にあった「仕様の版: 1」は**この文書の版**（変更の記録の版の列）で「文書の版」と呼び直した。nem.win の spec-versioning.md が決めた**共通仕様の版**（大.小。`nem.specVersion` と `Package-Requires` の `nem`・実行ファイルの版 `0.1.x` の大.小）とは別物。先頭に共通仕様の版を足した。共通仕様の版はいま **`0.1`**（nem.win の `nem.specVersion` がそのまま返す値。nem.mac も `"0.1"` を返す）。版の表記そのもの（`M-x version`・S-66/S-67）は別の変更で扱う |
