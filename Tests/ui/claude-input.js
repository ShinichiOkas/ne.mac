// Claude Code の入力欄に日本語を打つ（送信しない）
ne.findFile("/Users/shinichi/work/ne.mac/README.md");
ne.call("terminal", {command: "claude"});
ne.call("terminal-send-string", {text: "日本語の入力テスト：全角と半角 abc が揃うか"});
