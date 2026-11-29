// リポジトリの Sources/NemCore を Dired で開き、2 つのファイルに消す印（D）を付ける（消さない）
nem.call("dired", {directory: "Sources/NemCore"});
nem.keys("n n d d");
