// 各行の頭に "- "、末尾に "!" を付けるマクロを記録し、e で繰り返してから中身を *Help* に出す
ne.keys("C-x h C-w");
ne.insert("apple\nbanana\ncherry\ndate\n"); ne.keys("M-<");
ne.keys("C-x ("); ne.insert("- "); ne.keys("C-e"); ne.insert("!"); ne.keys("C-n C-a C-x )");
ne.keys("C-x e"); ne.insert("e"); ne.insert("e");
ne.call("describe-kbd-macro", {});
