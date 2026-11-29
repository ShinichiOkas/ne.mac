// IME 越しの文字（全角の ｘ・ｂ）が来ても、前置きキーの直後は英字のキーとして受ける
// ESC ｘ → M-x、split-window-below で窓が 2 つ。続けて C-x ｂ → Switch to buffer の問い
ne.keys("ESC"); ne.call("ui-key-event", {key_code: 7, characters: "ｘ"});
ne.insert("split-window-below"); ne.keys("RET");
ne.keys("C-x"); ne.call("ui-key-event", {key_code: 11, characters: "ｂ"});
