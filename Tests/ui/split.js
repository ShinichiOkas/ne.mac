// 窓分割・複数バッファ・日本語・検索・未実装の応答を一度に流す
nem.insert("こんにちは、nem です。\nhello world\n");
nem.keys("C-x 2");
nem.keys("C-x 3");
nem.keys("C-x o");
nem.keys("C-x b");
nem.insert("notes");
nem.keys("RET");
nem.insert("2 つ目のバッファ\nline 2\nline 3");
nem.keys("C-a C-SPC C-e");
nem.keys("C-x o");
nem.keys("C-s");
nem.insert("wor");
nem.keys("M-%");
