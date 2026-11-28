// C-SPC で領域を選び M-x siri。NE_WAIT=8 程度で撮る
ne.insert("メモ:\n明日の会議、ちょっと遅れるかも。丁寧な敬語のメールにして\n以上");
ne.keys("C-p C-a C-SPC C-e");
ne.keys("M-x");
ne.insert("siri");
ne.keys("RET");
