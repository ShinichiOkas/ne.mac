// M-x grep: リポジトリの Sources で "defineMajorMode(" を探す（*grep* に出て、ファイル名と行番号に色）
ne.call("cd", {directory: "Sources"});
ne.keys("M-x"); ne.insert("grep"); ne.keys("RET");
ne.insert("'defineMajorMode('"); ne.keys("RET");
