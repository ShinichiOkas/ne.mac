// Claude Code の入力欄に日本語を打つ（送信しない）
nem.findFile("/Users/shinichi/work/ne.mac/README.md");
nem.call("terminal", {command: "claude"});
nem.call("terminal-send-string", {text: "日本語の入力テスト：全角と半角 abc が揃うか"});
