// C-SPC で領域を選び M-x siri。NEM_WAIT=8 程度で撮る
nem.insert("メモ:\n明日の会議、ちょっと遅れるかも。丁寧な敬語のメールにして\n以上");
nem.keys("C-p C-a C-SPC C-e");
nem.keys("M-x");
nem.insert("siri");
nem.keys("RET");
