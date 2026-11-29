// リポジトリの Sources/NECore を Dired で開き、2 つのファイルに消す印（D）を付ける（消さない）
ne.call("dired", {directory: "Sources/NECore"});
ne.keys("n n d d");
