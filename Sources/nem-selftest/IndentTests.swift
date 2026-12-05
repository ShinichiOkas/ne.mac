import Foundation
import NemCore
import NemScript

// C 系のモードの字下げ（c-family.js の cIndent）。打つのと同じ口（TAB・RET・打った文字）で確かめる
func indentTests() {
    let e = makeEditor()
    let js = Scripting(editor: e)
    _ = Scripting.bundledScriptsDirectory.map { js.loadDirectory($0) }

    func fresh(_ mode: String, _ text: String = "") -> Buffer {
        let b = e.createBuffer("indent-\(UUID().uuidString)")
        e.switchTo(b); b.setText(text)
        _ = try? e.call(mode)
        e.point = 0
        return b
    }
    /// 字下げを全部消し、上の行から順に TAB を打つと、書いたとおりに戻る
    func reindents(_ mode: String, _ name: String, _ want: String) {
        let stripped = want.components(separatedBy: "\n").map { String($0.drop { $0 == " " || $0 == "\t" }) }.joined(separator: "\n")
        let b = fresh(mode, stripped)
        func tabAll() {
            for l in 0..<b.lineCount where !b.lineText(l).isEmpty { e.point = b.lineStart(l); e.feedKeys("TAB") }
        }
        tabAll()
        check(b.string == want, "indent \(mode): \(name)\n\(b.string)")
        tabAll()
        check(b.string == want, "indent \(mode): \(name) (twice)")
    }

    /// 1 文字ずつ打ち、行の間は RET
    func type(_ lines: [String]) {
        for (n, l) in lines.enumerated() {
            for c in l { e.insertText(String(c)) }
            if n < lines.count - 1 { e.feedKeys("RET") }
        }
    }
    // 2026-12-01 に直した 5 件
    reindents("c-mode", "arguments on several lines", """
    void f(void) {
        printf("%d %d\\n",
               a,
               b);
        g();
    }
    """)
    reindents("c-mode", "open paren at end of line", """
    void f(void) {
        call(
            a,
            b
        );
        g();
    }
    """)
    reindents("c-mode", "brace in a comment", """
    /* open {
     * text (
     */
    int y;
    """)
    reindents("c-mode", "if without braces", """
    void f(int x) {
        if (x)
            x++;
        for (;;)
            if (x > 1)
                y();
            else
                z();
        if (a &&
            b)
            c();
        else if (d)
            e();
        else {
            g();
        }
        while (x)
            x--;
        do
            x++;
        while (x < 3);
        return;
    }
    """)
    reindents("c-mode", "continued expressions", """
    void f(void) {
        total = a +
            b +
            c;
        ok = x
            && y
            || z;
        v = cond
            ? one
            : two;
        g();
    }
    """)
    reindents("c-mode", "switch and case", """
    void f(int x) {
        switch (x) {
        case 1:
            g();
            break;
        case 2: {
            h();
            break;
        }
        default:
            break;
        }
        done();
    }
    """)
    reindents("c-mode", "headers, initializers, preprocessor, strings", """
    #include <stdio.h>
    #define MAX(a, b) \\
    ((a) > (b) ? (a) : (b))
    static int
    main(int argc,
         char **argv)
    {
        if (argc > 1 &&
            argv[1]) {
            puts("{ ( [");
            char c = '{';
        }
        struct s t[] = {
            {1, 2},
            {3, 4},
        };
        *p = 0;
        --n;
    out:
        return 0;
    }
    """.replacingOccurrences(of: "\nout:", with: "\n    out:"))
    reindents("c-mode", "extern C", """
    extern "C" {
    int f(void);
    typedef struct {
        int a;
    } s;
    }
    """)
    reindents("c++-mode", "access labels and constructor lists", """
    class Foo : public Base {
    public:
        Foo()
            : a(1),
              b(2)
        {
        }
    private:
        int a;
        std::vector<int> v;
        const char *r = R"({[()";
        int n = 1'000;
    };
    """)
    reindents("java-mode", "annotations and throws", """
    @Deprecated
    public class A
        extends B {
        @Override
        public void f()
            throws IOException {
            switch (x) {
            case 1:
                break;
            }
        }
    }
    """)
    reindents("js-mode", "no semicolons", """
    const a = 1
    const b = {
      key: 1,
      default: 2,
      case: 3
    }
    function f(x) {
      if (x)
        return a
      const re = /[({]/g
      const s = `
    `
      promise
        .then(() => {
          x++
        })
        .catch(err => {
          log(err)
        })
      call(a, {
        b: 1,
      }, function () {
        return `${x ? "{" : "("}`
      })
      return [
        1,
        2,
      ]
    }
    """)
    reindents("swift-mode", "optionals, closures, switch, chains", """
    struct A {
        var name: String?
        var n = 0

        func f(items: [Int],
               more: Int?) -> Int {
            guard let x = more
            else { return 0 }
            let y = items.map { i in
                .some(i)
            }
            switch x {
            case 0:
                return 1
            case .max where x > 0:
                return 2
            default:
                break
            }
            let s = "\\(f("{"))"
            let t = #"{ "("#
            let text = items
                .filter { $0 > 0 }
                .count
            if x > 0
                && x < 9 {
                return text
            }
            return y.count
        }
    }

    enum E {
        case a
        case b
    }
    """)

    reindents("c++-mode", "base classes on the header line", """
    class Foo : public Base,
        public Other {
        int a;
    };
    """)
    reindents("js-mode", "a key named class", """
    const o = {class: "a",
               id: 1}
    const p = {
      class: "b",
      id: 2,
    }
    """)

    reindents("c-mode", "form feed lines", "int a;\n\u{0C}\nvoid f(void) {\n    g();\u{0B}\n}")
    do {
        // 括弧の中で手で付けた入れ子（JSX など）は、前の行の桁のまま
        let b = fresh("js-mode", "return (\n  <div>\n    <span>a</span>")
        e.point = b.count; e.feedKeys("RET")
        check(b.lineText(3) == "    ", "indent: RET keeps hand-made nesting in parens (\(b.lineText(3).debugDescription))")
        let c = fresh("js-mode", "function f() {\n  return (\n    <input\n      type=\"x\"\n")
        e.point = c.count; type(["/>"]); e.feedKeys("TAB")
        check(c.lineText(4) == "      />", "indent: '/>' is not a continuation (\(c.lineText(4).debugDescription))")
        // 閉じていない引用符（JSX の文の中の ' ）で、後ろの行がずれない
        reindents("js-mode", "an apostrophe in text", "function f() {\n  const x = <p>it's {\n    a}</p>\n  g()\n}")
    }

    // 打つ流れ（RET と打った文字）。":" と "{" は形が決まる行だけ字下げし直す
    do {
        let b = fresh("c-mode")
        type(["void f(int x) {", "switch (x) {", "case 1:", "g();", "break;", "default:", "break;", "}",
              "if (x)", "x++;", "else", "y();", "if (x)", "{", "z(a,", "b);", "}", "}"])
        let want = """
        void f(int x) {
            switch (x) {
            case 1:
                g();
                break;
            default:
                break;
            }
            if (x)
                x++;
            else
                y();
            if (x)
            {
                z(a,
                  b);
            }
        }
        """
        check(b.string == want, "indent: typing c\n\(b.string)")
    }
    do {
        // 文字のある "/*" の行で RET を打ち、"*" を打つと、開きの "*" の下にそろう
        let b = fresh("c-mode")
        type(["void f(void) {", "/* open {", "* more", "*/", "*p = 0;"])
        check(b.string == "void f(void) {\n    /* open {\n     * more\n     */\n    *p = 0;", "indent: typing a comment\n\(b.string)")
    }
    do {
        let b = fresh("c++-mode")
        type(["class A {", "public:", "std::string s;", "};"])
        check(b.string == "class A {\npublic:\n    std::string s;\n};", "indent: typing c++ labels and ::\n\(b.string)")
    }
    do {
        // ラベルでない ":" と、"{" だけでない行は、手で付けた桁を変えない
        let b = fresh("js-mode", "function f() {\n          const o = a\n}")
        e.point = b.lineEnd(1); type([" ? b : {"])
        check(b.lineText(1) == "          const o = a ? b : {", "indent: ':' and '{' leave other lines (\(b.lineText(1)))")
    }
    do {
        // コメントの中の RET と、文字列の中
        let b = fresh("c-mode")
        type(["/**", "* doc", "*/", "int y;"])
        check(b.string == "/**\n * doc\n */\nint y;", "indent: comment lines\n\(b.string)")
        let c = fresh("js-mode", "const s = `\n    keep {\n`")
        e.point = c.lineStart(1); e.feedKeys("TAB")
        check(c.lineText(1) == "    keep {", "indent: a line inside a string is kept")
    }
    do {
        // タブで字下げする設定
        let b = fresh("c-mode", "int f(void) {\nif (x) {\ny();\n}\n}")
        _ = try? e.call("set-option", ["name": "indent-tabs-mode", "value": true, "local": true])
        for l in 0..<b.lineCount { e.point = b.lineStart(l); e.feedKeys("TAB") }
        check(b.string == "int f(void) {\n\tif (x) {\n\t\ty();\n\t}\n}", "indent: tabs (\(b.string.debugDescription))")
        e.point = b.lineEnd(1); e.feedKeys("RET")
        e.feedKeys("{")
        check(b.lineText(2) == "\t\t{", "indent: '{' with tabs (\(b.lineText(2).debugDescription))")
    }
    do {
        // 全角の文字の後ろの括弧にそろえる
        reindents("c-mode", "wide characters", "void f(void) {\n    log(\"あ\"); call(x,\n                    y);\n}")
    }
    do {
        // 検索中の ":" は検索の文字。打ったキーボードマクロは 1 回ずつ入る。取り消せる
        var b = fresh("c-mode", "a : b")
        e.feedKeys("C-s"); e.insertText(":"); e.feedKeys("RET")
        check(b.string == "a : b" && e.point == 3, "indent: ':' searches in isearch (\(e.point) \(b.string))")
        b = fresh("c-mode")
        e.feedKeys("C-x (")
        type(["x:{"])
        e.feedKeys("C-x )")
        e.feedKeys("C-x e")
        check(b.string == "x:{x:{", "indent: macro replays ':' and '{' once (\(b.string))")
        b = fresh("c-mode")
        e.feedKeys("C-u 3"); e.insertText(":")
        check(b.string == ":::", "indent: C-u 3 : inserts three (\(b.string))")
        b = fresh("c-mode")
        type(["a:"])
        e.feedKeys("C-/")
        check(!b.string.contains(":"), "indent: ':' can be undone (\(b.string))")
    }
}
