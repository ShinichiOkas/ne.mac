# 端末（terminal）の macOS の差分

この文書は `docs/spec/terminal.md` の macOS での具体を書く（macOS の差分だけ。OS ニュートラルな仕様は spec の章）。

## §1 疑似端末

- `forkpty` の PTY を使う。出力は 64KB ずつ読んでメインスレッドへ渡す。

## §2.4 起動するシェルとコマンド

- シェル = 環境変数 `SHELL`、無ければ `/bin/zsh`。
- `command` なし: シェルを**ログインシェル**として起動する（argv[0] を `-zsh` のように `-` を付けた名前にする）。Finder から起動しても PATH が整うようにするため。
- `command` あり: ログインシェル経由で走らせる: `$SHELL` を argv `["-zsh", "-c", "<コマンド行>"]` で起動する。コマンド行はそのまま `-c` に渡す。

## §2.5 環境変数

- `LANG`: 親に `LANG` があればそれ、無ければ `ja_JP.UTF-8`。

## §2.6 作業ディレクトリの追跡

- URL の path はそのまま POSIX のパスとして使う。
- 子の側（zsh の例）: `cd` のたびに知らせる。

```sh
printf '\033]7;file://%s%s\007' "$HOST" "$PWD"
```

## §2.7 終了したとき

- 終了コードは `waitpid` の状態の WEXITSTATUS（`(status >> 8) & 0xFF`）。
- シグナルで終わったとき（WIFSIGNALED）は `[Process killed by signal <番号>]`、core を吐いたら `[Process killed by signal <番号> (core dumped)]`。例: `kill -TERM` → `[Process killed by signal 15]`。

## §2.8 バッファを消したとき

- 子プロセスに `SIGHUP` を送る。

## §6.2 エディタに残すキー

- ⌘ のキーはメニュー（OS の流儀）で処理する。`⌘V`（`yank`）は char モードでは `terminal-paste` になる。`⌘C`（`kill-ring-save`）は領域があればコピー。

## §7.1 キーの表記

- Option を Meta とする。
- `S-RET`（ESC CR）は Option+Enter と同じ。
- Help キー（PC 配列の Insert もこの番号で届く）を `<insert>` にする。

## §7.6 書き込み

- 書き込みは入出力のキュー（読み取りと同じ直列のキュー）に回し、`EAGAIN` なら書き込み可能の知らせ（DispatchSourceWrite）を待って続きを書く。UI のスレッドは書き込みで待たない。

## §10 大きさの通知

- 子に大きさを知らせるのは `ioctl(TIOCSWINSZ)`。子には SIGWINCH が届く。
- 子が `stty size` で見る値は窓と同じ（例: 窓 12 行 × 70 桁 → `12 70`）。

## §11 性能の測り方

- 測り方: `swift run -c release nem-bench`。
- スクロール: `seq 1 200000`。全画面の描き直し: awk で `ESC[H ESC[2J` ＋ 40 行を 5000 回（約 14MB）。
- 必須の下限の台本: 40 行 × 100 桁で `seq 1 50000`。
- 実測は `docs/impl/terminal.md`。

## §13 設定項目

- 端末のシェルを変える設定項目は無い（`SHELL`）。
