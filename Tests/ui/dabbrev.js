// M-/: "comp" の後で M-/ を 2 回 → 近い順に compileCommand → computeLayout と入れ替わる
ne.keys("C-x h C-w");
ne.insert("let computeLayout = 1\nlet compileCommand = 2\nprint(comp");
ne.keys("M-/ M-/");
