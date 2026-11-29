// C-x 5 2 で 2 つ目のフレーム（macOS の窓）を開き、そちらだけ *frame-two* に切り替える
ne.keys("C-x 5 2");
ne.keys("C-x b"); ne.insert("*frame-two*"); ne.keys("RET");
ne.insert("二つ目のフレーム");
