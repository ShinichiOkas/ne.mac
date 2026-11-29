// M-% で cat → fox。1 つ目を置換（SPC）した後、2 つ目の一致が強調されて問いが出ている
ne.keys("C-x h C-w");
ne.insert("cat dog cat bird cat\nthe cat sat\n"); ne.keys("M-<");
ne.keys("M-%"); ne.insert("cat"); ne.keys("RET"); ne.insert("fox"); ne.keys("RET");
ne.insert(" ");
