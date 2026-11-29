// M-x grep が走らせるコマンドを環境に合わせて選ぶ（コアは ripgrep を知らない。AD-5: 環境次第の方針は JS）。
// ripgrep（rg）が入っていれば使う。利用者が grep-command を変えていれば（customize・init.js）触らない。
(function () {
  const def = "grep -rnHI --exclude-dir=.git -e";
  if (ne.getOption("grep-command") !== def) return;
  const candidates = ["/opt/homebrew/bin/rg", "/usr/local/bin/rg", "~/.cargo/bin/rg"];
  for (const rg of candidates) {
    if (ne.fileExists(rg)) {
      ne.setOption("grep-command", rg + " -n --no-heading --color=never -e");
      return;
    }
  }
})();
