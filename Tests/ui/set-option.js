// M-x set-option で font-size を 20 に、tab-width を 4 に（対話で名前を補完）
ne.insert("a\tb\tc\n");
ne.keys("M-x"); ne.insert("set-option"); ne.keys("RET"); ne.insert("font-s"); ne.keys("TAB RET"); ne.insert("20"); ne.keys("RET");
ne.call("set-option", {name: "tab-width", value: 4});
