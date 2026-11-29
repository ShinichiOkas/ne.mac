// 端末の色: 16 色・256 色・フルカラー・太字・下線・反転
nem.call("terminal");
nem.call("terminal-send-string", {text: "clear; for i in 0 1 2 3 4 5 6 7; do printf \"\\033[3%dm色%d\\033[0m \" $i $i; done; echo; printf '\\033[1m太字\\033[0m \\033[4m下線\\033[0m \\033[7m反転\\033[0m \\033[38;5;208m256色\\033[0m \\033[38;2;0;120;255mtruecolor\\033[0m \\033[42;30m 背景 \\033[0m\\n'; ls -G /"});
nem.call("terminal-send-key", {key: "RET"});
