// 窓分割・複数バッファ・日本語・検索・未実装の応答を一度に流す
ne.insert("こんにちは、ne です。\nhello world\n");
ne.keys("C-x 2");
ne.keys("C-x 3");
ne.keys("C-x o");
ne.keys("C-x b");
ne.insert("notes");
ne.keys("RET");
ne.insert("2 つ目のバッファ\nline 2\nline 3");
ne.keys("C-a C-SPC C-e");
ne.keys("C-x o");
ne.keys("C-s");
ne.insert("wor");
ne.keys("M-%");
