// コマンドの宣言（引数・戻り値・ツール定義）を *Help* に出す
ne.keys("M-x"); ne.insert("describe-command"); ne.keys("RET");
ne.insert("search-forward"); ne.keys("RET");
ne.keys("C-u 1 2");
