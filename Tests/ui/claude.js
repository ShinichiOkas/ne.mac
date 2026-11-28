// Coding agent（Claude Code）をバッファの中の端末で起動する。問い合わせは送らない
ne.findFile(ne.call("eval-expression", {code: "1"}) && "/Users/shinichi/work/ne.mac/README.md");
ne.call("terminal", {command: "claude"});
