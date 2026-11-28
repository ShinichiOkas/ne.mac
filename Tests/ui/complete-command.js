// M-x の補完: "kill-" で TAB → 伸ばせないので *Completions* に候補を出す
ne.keys("M-x"); ne.insert("kill-"); ne.keys("TAB");
