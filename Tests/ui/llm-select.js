// M-x llm-select-provider: "oll" TAB で ollama、RET で続けてモデルの入力欄（一覧を取ってから）。TAB で候補を並べる（RET は押さない・設定は変えない）
ne.keys("M-x"); ne.insert("llm-select-provider"); ne.keys("RET");
ne.insert("oll"); ne.keys("TAB RET");
ne.setTimeout(function () { ne.keys("TAB"); }, 1500);
