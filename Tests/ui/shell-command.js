// 領域を sort に通して置き換える（C-u M-|）。続けて M-! ls の出力を *Shell Command Output* に
nem.keys("C-x h C-w");
nem.insert("pear\nbanana\napple\ncherry\n");
nem.keys("C-x h C-u M-|"); nem.insert("sort"); nem.keys("RET");
nem.keys("M-!"); nem.insert("ls /System/Library | head -5"); nem.keys("RET");
