// c-mode のバッファで h（describe-mode）相当: モードの親子（fundamental → prog → c）を *Help* に。C-x C-; で行コメント、C-x C-q で読み取り専用（%%）
ne.keys("C-x h C-w"); ne.call("c-mode", {});
ne.insert("int a = 1;\nint b = 2;\n"); ne.keys("M-<"); ne.keys("C-x C-;");
ne.keys("C-x C-q");
ne.call("describe-mode", {});
