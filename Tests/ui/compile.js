// clang のエラーを出す C のプロジェクトで M-x compile（既定は make）→ 終わったら C-x ` で最初のエラーへ
nem.findFile("Tests/ui/fixtures/compile/hello.c");
nem.keys("M-x"); nem.insert("compile"); nem.keys("RET RET");
