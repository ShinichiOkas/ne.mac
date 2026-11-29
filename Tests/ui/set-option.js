// M-x set-option で font-size を 20 に、tab-width を 4 に（対話で名前を補完）
nem.insert("a\tb\tc\n");
nem.keys("M-x"); nem.insert("set-option"); nem.keys("RET"); nem.insert("font-s"); nem.keys("TAB RET"); nem.insert("20"); nem.keys("RET");
nem.call("set-option", {name: "tab-width", value: 4});
