// 罫線と全角のマス目合わせ（右端の罫線が揃うか）
nem.call("terminal");
nem.call("terminal-send-string", {text: "clear; printf '╭──────────────╮\\n│ abc          │\\n│ 日本語テスト │\\n│ 混在abc日本  │\\n├──────────────┤\\n│ ┌──┬──┐ ━━━  │\\n╰──────────────╯\\n╔════╗ ║x║\\n'"});
nem.call("terminal-send-key", {key: "RET"});
