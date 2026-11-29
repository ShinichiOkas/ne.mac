// M-x cd: ディレクトリだけを補完。/System/Library/ で "Fo" TAB
nem.keys("M-x"); nem.insert("cd"); nem.keys("RET"); nem.keys("C-a C-k"); nem.insert("/System/Library/Fo"); nem.keys("TAB");
