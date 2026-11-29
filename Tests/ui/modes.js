// c-mode のバッファで h（describe-mode）相当: モードの親子（fundamental → prog → c）を *Help* に。C-x C-; で行コメント、C-x C-q で読み取り専用（%%）
nem.keys("C-x h C-w"); nem.call("c-mode", {});
nem.insert("int a = 1;\nint b = 2;\n"); nem.keys("M-<"); nem.keys("C-x C-;");
nem.keys("C-x C-q");
nem.call("describe-mode", {});
