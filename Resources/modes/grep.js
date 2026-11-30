// M-x grep が走らせるコマンドを環境に合わせて選ぶ（コアは ripgrep を知らない。AD-5: 環境次第の方針は JS）。
// ripgrep（rg）が入っていれば、grep-command の既定値をそれにする（探す場所は nem.platform で分ける）。
(function () {
  // 変えるのは「既定値」（宣言を置き換える）。利用者の値（custom.json・set-option・init.js）はそのまま勝つ。
  // 全体の値にしないので、save-options・customize で custom.json に OS ごとのパスが書かれない（~/.nem を OS の間で共有できる）
  const opt = nem.call("list-options").filter(function (o) { return o.name === "grep-command"; })[0];
  if (!opt) return;
  const candidates = nem.platform === "win"
    ? ["C:/ProgramData/chocolatey/bin/rg.exe"]
    : ["/opt/homebrew/bin/rg", "/usr/local/bin/rg", "~/.cargo/bin/rg"];
  for (const rg of candidates) {
    if (nem.fileExists(rg)) {
      nem.defineOption({name: opt.name, type: opt.type, scope: opt.scope, group: opt.group, doc: opt.doc,
                        default: rg + " -n --no-heading --color=never -e"});
      return;
    }
  }
})();

// *grep* の色付け（AD-5: 出力の読み方は JS）。場所へ飛ぶのは compilation-error-regexp（project-types.js）
(function () {
  nem.setModeSyntax("grep-mode", {
    numbers: false,
    patterns: [
      {match: "^([^\\s:][^:\\n]*?):(\\d+):", faces: {1: "error-location", 2: "number"}},
      {match: "^Grep (started|finished).*", face: "comment"},
    ],
  });
})();
