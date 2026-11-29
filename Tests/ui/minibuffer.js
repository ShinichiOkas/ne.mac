// 検索の強調表示と、ミニバッファの入力中の表示
nem.insert("alpha beta gamma\nbeta again\n");
nem.keys("M-<");
nem.keys("C-s");
nem.insert("beta");
nem.keys("C-s");
nem.keys("RET");
nem.keys("C-x C-f");
