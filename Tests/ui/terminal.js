// バッファの中の端末（入力はシェルが起きる前でも PTY に溜まる）
ne.keys("C-x 2");
ne.call("terminal");
ne.call("terminal-send-string", {text: "cd ~/work/ne.mac && ls Sources && echo 日本語テスト && printf '\\033[32mgreen\\033[0m\\n'"});
ne.call("terminal-send-key", {key: "RET"});
