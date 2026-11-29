// C-x 5 2 で 2 つ目のフレーム（macOS の窓）を開き、そちらだけ *frame-two* に切り替える
nem.keys("C-x 5 2");
nem.keys("C-x b"); nem.insert("*frame-two*"); nem.keys("RET");
nem.insert("二つ目のフレーム");
