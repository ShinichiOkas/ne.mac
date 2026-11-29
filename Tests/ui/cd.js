// M-x cd: ディレクトリだけを補完。/System/Library/ で "Fo" TAB
ne.keys("M-x"); ne.insert("cd"); ne.keys("RET"); ne.keys("C-a C-k"); ne.insert("/System/Library/Fo"); ne.keys("TAB");
