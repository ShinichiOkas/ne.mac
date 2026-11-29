// M-x llm-select-provider: "oll" TAB で ollama、RET で続けてモデルの入力欄（一覧を取ってから）。TAB で候補を並べる（RET は押さない・設定は変えない）
nem.keys("M-x"); nem.insert("llm-select-provider"); nem.keys("RET");
nem.insert("oll"); nem.keys("TAB RET");
nem.setTimeout(function () { nem.keys("TAB"); }, 1500);
