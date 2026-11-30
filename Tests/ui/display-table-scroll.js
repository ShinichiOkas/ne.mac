// 折り返しの表示でも、広い表は折り返さず、ポイントのある表だけを横にずらして見せる
nem.findFile("Tests/ui/markdown-sample.md");
nem.keys("C-s");
nem.insert("段落を選ぶ");
nem.keys("RET C-e");
