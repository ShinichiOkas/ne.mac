// M-x customize: tab-width を 4 に（未保存の印）、keyword の顔を赤の太字に（サンプルに色が付く）。保存はしない
nem.keys("M-x"); nem.insert("customize"); nem.keys("RET");
nem.call("re-search-forward", {regexp: "^  tab-width:"}); nem.keys("RET C-a C-k"); nem.insert("4"); nem.keys("RET");
nem.call("re-search-forward", {regexp: "^  keyword:"}); nem.keys("RET C-a C-k"); nem.insert("fg=#c03030 bold"); nem.keys("RET");
nem.keys("M-<");
