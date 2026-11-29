// C 系の言語のモード（ne に同梱。AD-5: モードの中身は JS、仕組みと色付けの処理本体は Swift）
// c-mode を親にして、c++・java・js・swift はキーと字下げを受け継ぐ。

ne.defineOption({name: "c-basic-offset", type: "integer", default: 4, scope: "buffer", group: "c",
                 doc: "C 系のモードの字下げの幅（桁数）"});

// 行の頭の空白の桁（タブは tab-width で数える）
function cIndentOf(s) {
  const tw = ne.getOption("tab-width");
  let col = 0;
  for (const ch of s) {
    if (ch === " ") col++;
    else if (ch === "\t") col = (Math.floor(col / tw) + 1) * tw;
    else break;
  }
  return col;
}

// 文字列とコメントを除いたコード（括弧を数えるため。行単位の簡易版）
function cCode(s) {
  return s.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, '""').replace(/\/\/.*$/, "").replace(/\/\*.*?\*\//g, "");
}

// 行 line の字下げの桁: 前の空でない行の字下げ ＋ 開いた括弧の分、閉じ括弧で始まる行は戻す
function cIndent(line) {
  const off = ne.getOption("c-basic-offset");
  let p = line - 1;
  while (p >= 0 && ne.lineText(p).trim() === "") p--;
  if (p < 0) return 0;
  const prev = ne.lineText(p);
  const code = cCode(prev);
  let col = cIndentOf(prev);
  // 前の行で開いたまま閉じていない括弧の数（閉じ括弧で始まる前の行は、その行の字下げが既に戻っている）
  let depth = 0;
  for (const ch of code.replace(/^\s*[}\])]+/, "")) {
    if (ch === "{" || ch === "(" || ch === "[") depth++;
    else if (ch === "}" || ch === ")" || ch === "]") depth = Math.max(0, depth - 1);
  }
  if (depth > 0) col += off;
  if (/^\s*[}\])]/.test(ne.lineText(line))) col -= off;
  return Math.max(0, col);
}

ne.defineCommand("c-insert-block", function () {
  ne.insert("{");
  ne.call("newline", {});
  ne.call("newline", {});
  ne.insert("}");
  ne.call("indent-for-tab-command", {});
  ne.call("previous-line", {});
  ne.call("indent-for-tab-command", {});
});

ne.defineMajorMode({
  name: "c-mode", lighter: "C", doc: "C 言語の編集。TAB・RET で字下げ、} で字下げし直す。",
  extensions: ["c", "h"],
  options: {"tab-width": 4, "indent-tabs-mode": false},
  keys: {"C-c C-b": "c-insert-block"},
  electric: "}",
  indent: cIndent,
});

ne.defineMajorMode({name: "c++-mode", lighter: "C++", parent: "c-mode", doc: "C++ の編集。",
                    extensions: ["cc", "cpp", "cxx", "hpp", "hh"]});
ne.defineMajorMode({name: "java-mode", lighter: "Java", parent: "c-mode", doc: "Java の編集。",
                    extensions: ["java"]});
ne.defineMajorMode({name: "js-mode", lighter: "JavaScript", parent: "c-mode", doc: "JavaScript・TypeScript の編集。",
                    extensions: ["js", "mjs", "cjs", "ts", "tsx", "jsx"], options: {"c-basic-offset": 2}});
ne.defineMajorMode({name: "swift-mode", lighter: "Swift", parent: "c-mode", doc: "Swift の編集。",
                    extensions: ["swift"]});
