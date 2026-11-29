// M-/: "comp" の後で M-/ を 2 回 → 近い順に compileCommand → computeLayout と入れ替わる
nem.keys("C-x h C-w");
nem.insert("let computeLayout = 1\nlet compileCommand = 2\nprint(comp");
nem.keys("M-/ M-/");
