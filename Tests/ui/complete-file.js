// ファイル名の補完: ~/ で "Doc" と打って TAB（Documents/ に伸びる）、続けて TAB で中身の一覧
ne.keys("C-x C-f"); ne.keys("C-a C-k"); ne.insert("/System/Library/Fon"); ne.keys("TAB");
ne.insert("Sup"); ne.keys("TAB"); ne.keys("TAB");
