// 行番号と、左右に分けた窓。左は折り返し（既定）の見本、右は別のバッファを横スクロールの表示（C-x x t）にして長い行の末尾へ
nem.call("set-option", {name: "display-line-numbers", value: true});
nem.findFile("Tests/ui/markdown-sample.md");
nem.keys("C-x 3 C-x o");
nem.findFile("../../docs/survival.md");
nem.keys("C-x x t");
for (let i = 0; i < 4; i++) nem.keys("C-n");
nem.keys("C-e");
