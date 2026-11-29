// IME 越しの文字（全角の ｘ・ｂ）が来ても、前置きキーの直後は英字のキーとして受ける
// ESC ｘ → M-x、split-window-below で窓が 2 つ。続けて C-x ｂ → Switch to buffer の問い
nem.keys("ESC"); nem.call("ui-key-event", {key_code: 7, characters: "ｘ"});
nem.insert("split-window-below"); nem.keys("RET");
nem.keys("C-x"); nem.call("ui-key-event", {key_code: 11, characters: "ｂ"});
