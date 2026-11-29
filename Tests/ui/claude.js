// Coding agent（Claude Code）をバッファの中の端末で起動する。問い合わせは送らない
nem.findFile(nem.call("eval-expression", {code: "1"}) && "/Users/shinichi/work/ne.mac/README.md");
nem.call("terminal", {command: "claude"});
