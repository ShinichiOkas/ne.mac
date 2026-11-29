// C 系の言語のモード（nem に同梱。AD-5: モードの中身は JS、仕組みと色付けの処理本体は Swift）
// c-mode を親にして、c++・java・js・swift はキーと字下げを受け継ぐ。
// 全体を即時関数で包む（load-file で何度読み直しても、トップレベルの const の重複で SyntaxError にならない）。

(function () {
  nem.defineOption({name: "c-basic-offset", type: "integer", default: 4, scope: "buffer", group: "c",
                   doc: "C 系のモードの字下げの幅（桁数）"});

  // 行の頭の空白の桁（タブは tab-width で数える）
  function cIndentOf(s) {
    const tw = nem.getOption("tab-width");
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
    const off = nem.getOption("c-basic-offset");
    let p = line - 1;
    while (p >= 0 && nem.lineText(p).trim() === "") p--;
    if (p < 0) return 0;
    const prev = nem.lineText(p);
    const code = cCode(prev);
    let col = cIndentOf(prev);
    // 前の行で開いたまま閉じていない括弧の数（閉じ括弧で始まる前の行は、その行の字下げが既に戻っている）
    let depth = 0;
    for (const ch of code.replace(/^\s*[}\])]+/, "")) {
      if (ch === "{" || ch === "(" || ch === "[") depth++;
      else if (ch === "}" || ch === ")" || ch === "]") depth = Math.max(0, depth - 1);
    }
    if (depth > 0) col += off;
    if (/^\s*[}\])]/.test(nem.lineText(line))) col -= off;
    return Math.max(0, col);
  }

  nem.defineCommand("c-insert-block", function () {
    nem.insert("{");
    nem.call("newline", {});
    nem.call("newline", {});
    nem.insert("}");
    nem.call("indent-for-tab-command", {});
    nem.call("previous-line", {});
    nem.call("indent-for-tab-command", {});
  });

  // 色付けの規則（宣言だけ。行に当てるのは Swift の処理本体）
  const cSyntax = {
    lineComment: "//", blockComment: ["/*", "*/"], strings: "\"'", escape: "\\",
    keywords: {
      keyword: ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "goto",
                "sizeof", "typedef", "struct", "union", "enum", "static", "extern", "const", "volatile", "inline",
                "register", "auto", "restrict"],
      type: ["void", "char", "short", "int", "long", "float", "double", "signed", "unsigned", "bool", "_Bool",
             "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t", "FILE"],
      constant: ["NULL", "true", "false", "EOF"],
    },
    patterns: [
      {match: "^\\s*#\\s*[a-z]+", face: "preprocessor"},
      {match: "\\b([A-Za-z_][A-Za-z0-9_]*)\\s*\\(", group: 1, face: "function-name"},
    ],
  };

  function withKeywords(base, extra) {
    const k = {};
    for (const f of Object.keys(base.keywords)) k[f] = base.keywords[f].slice();
    for (const f of Object.keys(extra)) k[f] = (k[f] || []).concat(extra[f]);
    return Object.assign({}, base, {keywords: k});
  }

  nem.defineMajorMode({
    name: "c-mode", lighter: "C", parent: "prog-mode", doc: "C 言語の編集。TAB・RET で字下げ、} で字下げし直す。",
    extensions: ["c", "h"],
    options: {"tab-width": 4, "indent-tabs-mode": false},
    keys: {"C-c C-b": "c-insert-block"},
    electric: "}",
    indent: cIndent,
    syntax: cSyntax,
  });

  nem.defineMajorMode({name: "c++-mode", lighter: "C++", parent: "c-mode", doc: "C++ の編集。",
    extensions: ["cc", "cpp", "cxx", "hpp", "hh"],
    syntax: withKeywords(cSyntax, {
      keyword: ["class", "namespace", "template", "typename", "public", "private", "protected", "virtual", "override",
                "new", "delete", "this", "using", "try", "catch", "throw", "operator", "friend", "constexpr", "noexcept"],
      type: ["auto", "string", "vector", "map"], constant: ["nullptr"]})});

  nem.defineMajorMode({name: "java-mode", lighter: "Java", parent: "c-mode", doc: "Java の編集。",
    extensions: ["java"],
    syntax: Object.assign(withKeywords({keywords: {}}, {
      keyword: ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
                "class", "interface", "enum", "extends", "implements", "package", "import", "public", "private",
                "protected", "static", "final", "abstract", "new", "this", "super", "try", "catch", "finally",
                "throw", "throws", "synchronized", "instanceof", "var", "record"],
      type: ["void", "boolean", "byte", "char", "short", "int", "long", "float", "double", "String", "Object"],
      constant: ["null", "true", "false"]}),
      {lineComment: "//", blockComment: ["/*", "*/"], strings: "\"'", escape: "\\", patterns: cSyntax.patterns.slice(1)})});

  nem.defineMajorMode({name: "js-mode", lighter: "JavaScript", parent: "c-mode", doc: "JavaScript・TypeScript の編集。",
    extensions: ["js", "mjs", "cjs", "ts", "tsx", "jsx"], options: {"c-basic-offset": 2},
    syntax: {lineComment: "//", blockComment: ["/*", "*/"], strings: "\"'`", escape: "\\", wordChars: "$",
      keywords: {
        keyword: ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
                  "function", "const", "let", "var", "class", "extends", "new", "this", "super", "import", "export",
                  "from", "async", "await", "yield", "try", "catch", "finally", "throw", "typeof", "instanceof",
                  "in", "of", "delete", "interface", "type", "enum", "implements", "static", "get", "set"],
        type: ["string", "number", "boolean", "any", "unknown", "never", "void", "object"],
        constant: ["null", "undefined", "true", "false", "NaN", "Infinity"],
        builtin: ["nem", "console", "Math", "JSON", "Object", "Array", "Promise"]},
      patterns: [{match: "\\b([A-Za-z_$][A-Za-z0-9_$]*)\\s*\\(", group: 1, face: "function-name"}]}});

  nem.defineMajorMode({name: "swift-mode", lighter: "Swift", parent: "c-mode", doc: "Swift の編集。",
    extensions: ["swift"],
    syntax: {lineComment: "//", blockComment: ["/*", "*/"], strings: "\"", escape: "\\",
      keywords: {
        keyword: ["if", "else", "for", "while", "repeat", "switch", "case", "default", "break", "continue", "return",
                  "func", "let", "var", "class", "struct", "enum", "protocol", "extension", "import", "init", "deinit",
                  "guard", "defer", "in", "where", "throws", "throw", "try", "catch", "do", "public", "private",
                  "internal", "fileprivate", "open", "static", "final", "override", "mutating", "inout", "some", "any",
                  "async", "await", "self", "Self", "super", "typealias", "associatedtype", "weak", "unowned", "lazy"],
        type: ["Int", "Double", "Float", "Bool", "String", "Character", "Array", "Dictionary", "Set", "Void", "UInt8",
               "UInt32", "Any", "Optional"],
        constant: ["nil", "true", "false"]},
      patterns: [{match: "^\\s*#[a-z]+", face: "preprocessor"},
                 {match: "@[A-Za-z_]+", face: "preprocessor"},
                 {match: "\\b([A-Za-z_][A-Za-z0-9_]*)\\s*\\(", group: 1, face: "function-name"}]}});

  // init.js などから使えるようにグローバルに出す（代入なので読み直しても誤りにならない）
  globalThis.cSyntax = cSyntax;
  globalThis.cIndent = cIndent;
  globalThis.withKeywords = withKeywords;
})();
