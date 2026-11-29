// ファイル名の補完: ~/ で "Doc" と打って TAB（Documents/ に伸びる）、続けて TAB で中身の一覧
nem.keys("C-x C-f"); nem.keys("C-a C-k"); nem.insert("/System/Library/Fon"); nem.keys("TAB");
nem.insert("Sup"); nem.keys("TAB"); nem.keys("TAB");
