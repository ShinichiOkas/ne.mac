// M-x customize: tab-width を 4 に（未保存の印）、keyword の顔を赤の太字に（サンプルに色が付く）。保存はしない
ne.keys("M-x"); ne.insert("customize"); ne.keys("RET");
ne.call("re-search-forward", {regexp: "^  tab-width:"}); ne.keys("RET C-a C-k"); ne.insert("4"); ne.keys("RET");
ne.call("re-search-forward", {regexp: "^  keyword:"}); ne.keys("RET C-a C-k"); ne.insert("fg=#c03030 bold"); ne.keys("RET");
ne.keys("M-<");
