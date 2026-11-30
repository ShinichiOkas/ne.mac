// 折り返した長い行の途中に IME の未確定の文字を差し込む（NEM_MARKED=にほんごのへんかん scripts/snapshot.sh Tests/ui/ime-wrap.js out.png 700x300）
nem.findFile("Tests/ui/markdown-sample.md");
for (let i = 0; i < 3; i++) nem.keys("C-n");
for (let i = 0; i < 20; i++) nem.keys("C-f");
