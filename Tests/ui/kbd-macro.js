// 各行の頭に "- "、末尾に "!" を付けるマクロを記録し、e で繰り返してから中身を *Help* に出す
nem.keys("C-x h C-w");
nem.insert("apple\nbanana\ncherry\ndate\n"); nem.keys("M-<");
nem.keys("C-x ("); nem.insert("- "); nem.keys("C-e"); nem.insert("!"); nem.keys("C-n C-a C-x )");
nem.keys("C-x e"); nem.insert("e"); nem.insert("e");
nem.call("describe-kbd-macro", {});
