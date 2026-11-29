// M-x grep: リポジトリの Sources で "defineMajorMode(" を探す（*grep* に出て、ファイル名と行番号に色）
nem.call("cd", {directory: "Sources"});
nem.keys("M-x"); nem.insert("grep"); nem.keys("RET");
nem.insert("'defineMajorMode('"); nem.keys("RET");
