// 領域を sort に通して置き換える（C-u M-|）。続けて M-! ls の出力を *Shell Command Output* に
ne.keys("C-x h C-w");
ne.insert("pear\nbanana\napple\ncherry\n");
ne.keys("C-x h C-u M-|"); ne.insert("sort"); ne.keys("RET");
ne.keys("M-!"); ne.insert("ls /System/Library | head -5"); ne.keys("RET");
