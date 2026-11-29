// M-% で cat → fox。1 つ目を置換（SPC）した後、2 つ目の一致が強調されて問いが出ている
nem.keys("C-x h C-w");
nem.insert("cat dog cat bird cat\nthe cat sat\n"); nem.keys("M-<");
nem.keys("M-%"); nem.insert("cat"); nem.keys("RET"); nem.insert("fox"); nem.keys("RET");
nem.insert(" ");
