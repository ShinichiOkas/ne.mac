// 検索の強調表示と、ミニバッファの入力中の表示
ne.insert("alpha beta gamma\nbeta again\n");
ne.keys("M-<");
ne.keys("C-s");
ne.insert("beta");
ne.keys("C-s");
ne.keys("RET");
ne.keys("C-x C-f");
