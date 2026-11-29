// コマンドの宣言（引数・戻り値・ツール定義）を *Help* に出す
nem.keys("M-x"); nem.insert("describe-command"); nem.keys("RET");
nem.insert("search-forward"); nem.keys("RET");
nem.keys("C-u 1 2");
