// .c を開くと c-mode（モードラインに C）。各行で TAB を押して字下げする
nem.findFile("Tests/ui/fixtures/demo.c");
for (let i = 0; i < 7; i++) { nem.keys("TAB C-n"); }
nem.keys("M-<");
