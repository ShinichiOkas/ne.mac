import Foundation
import JavaScriptCore

/// S-28: JavaScript 実行の時間上限（30 秒・環境変数 NEM_JS_TIMEOUT_MS）と C-g 中断を支えるループ計装器。
/// 文字列・テンプレートリテラル・コメント・正規表現リテラルを正しく飛ばしながら、改行を増やさずに
/// while / for / do のループに非列挙の `__nemTick()` を差し込む。
enum JSExecutionGuard {
    private static let regexPrecedingKeywords: Set<String> = [
        "return", "case", "throw", "in", "of", "typeof", "void", "delete",
        "new", "else", "do", "yield", "await", "instanceof",
    ]

    /// ループ構文に `__nemTick()` を差し込む（行番号を変えない）
    static func instrumentLoops(_ src: String) -> String {
        let chars = Array(src)
        let n = chars.count
        var out: [Character] = []
        out.reserveCapacity(n + 64)

        var i = 0
        // 直前の意味のあるトークン（正規表現リテラル vs 除算 `/` の判定と `.while` 除外用）
        var prevKind: TokenKind = .start
        // テンプレートリテラル内の `${ ... }` の波括弧ネスト深さスタック
        var templateBraceDepths: [Int] = []

        enum TokenKind {
            case start, punctAllowRegex, punctNoRegex, dot, ident, number, keywordRegex
        }

        func isIdentStart(_ c: Character) -> Bool {
            c == "_" || c == "$" || c.isLetter
        }
        func isIdentPart(_ c: Character) -> Bool {
            isIdentStart(c) || c.isNumber
        }

        func appendString(_ s: String) { out.append(contentsOf: s) }

        /// 文字列リテラル `'...'` または `"..."` を現在位置から終端までそのままコピー
        func skipQuote(_ quote: Character) {
            out.append(chars[i]); i += 1
            while i < n {
                let c = chars[i]
                out.append(c); i += 1
                if c == "\\" && i < n {
                    out.append(chars[i]); i += 1
                } else if c == quote {
                    break
                }
            }
            prevKind = .number // 文字列の後ろの `/` は除算
        }

        /// テンプレートリテラル `` `...` `` の一部をスキップ（`${` に当たったら中断しスタックへ積む）
        func skipTemplateBody() {
            while i < n {
                let c = chars[i]
                out.append(c); i += 1
                if c == "\\" && i < n {
                    out.append(chars[i]); i += 1
                } else if c == "`" {
                    prevKind = .number
                    return
                } else if c == "$" && i < n && chars[i] == "{" {
                    out.append(chars[i]); i += 1
                    templateBraceDepths.append(0)
                    prevKind = .punctAllowRegex
                    return
                }
            }
        }

        /// 正規表現リテラル `/.../` をスキップ
        func skipRegex() {
            out.append(chars[i]); i += 1 // 開始の `/`
            var inClass = false
            while i < n {
                let c = chars[i]
                out.append(c); i += 1
                if c == "\\" && i < n {
                    out.append(chars[i]); i += 1
                } else if c == "[" {
                    inClass = true
                } else if c == "]" {
                    inClass = false
                } else if c == "/" && !inClass {
                    // フラグ (g, i, m, u, s, y, d, v)
                    while i < n && chars[i].isLetter {
                        out.append(chars[i]); i += 1
                    }
                    break
                } else if c == "\n" || c == "\r" {
                    break
                }
            }
            prevKind = .number
        }

        /// 位置 `pos` から空白とコメントを飛ばした次の実文字のインデックス（無ければ n）
        func nextSignificant(_ start: Int) -> Int {
            var p = start
            while p < n {
                let c = chars[p]
                if c.isWhitespace { p += 1; continue }
                if c == "/" && p + 1 < n && chars[p + 1] == "/" {
                    p += 2
                    while p < n && chars[p] != "\n" && chars[p] != "\r" { p += 1 }
                    continue
                }
                if c == "/" && p + 1 < n && chars[p + 1] == "*" {
                    p += 2
                    while p + 1 < n && !(chars[p] == "*" && chars[p + 1] == "/") { p += 1 }
                    p = min(n, p + 2)
                    continue
                }
                return p
            }
            return n
        }

        /// `(` の位置 `openIdx` に対応する `)` の位置を返す（文字列・コメント・正規表現を考慮）。見つからなければ nil
        func findMatchingParen(_ openIdx: Int) -> Int? {
            var p = openIdx + 1
            var depth = 1
            var localPrev: TokenKind = .punctAllowRegex
            var tplStack: [Int] = []
            while p < n {
                let c = chars[p]
                if c.isWhitespace { p += 1; continue }
                if c == "/" && p + 1 < n && chars[p + 1] == "/" {
                    p += 2; while p < n && chars[p] != "\n" && chars[p] != "\r" { p += 1 }; continue
                }
                if c == "/" && p + 1 < n && chars[p + 1] == "*" {
                    p += 2; while p + 1 < n && !(chars[p] == "*" && chars[p + 1] == "/") { p += 1 }; p = min(n, p + 2); continue
                }
                if c == "'" || c == "\"" {
                    let q = c; p += 1
                    while p < n {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < n { p += 1 } else if ch == q { break }
                    }
                    localPrev = .number; continue
                }
                if c == "`" {
                    p += 1
                    while p < n {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < n { p += 1 }
                        else if ch == "`" { localPrev = .number; break }
                        else if ch == "$" && p < n && chars[p] == "{" { p += 1; tplStack.append(0); localPrev = .punctAllowRegex; break }
                    }
                    continue
                }
                if c == "}" && !tplStack.isEmpty && tplStack[tplStack.count - 1] == 0 {
                    tplStack.removeLast(); p += 1
                    while p < n {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < n { p += 1 }
                        else if ch == "`" { localPrev = .number; break }
                        else if ch == "$" && p < n && chars[p] == "{" { p += 1; tplStack.append(0); localPrev = .punctAllowRegex; break }
                    }
                    continue
                }
                if c == "/" && (localPrev == .start || localPrev == .punctAllowRegex || localPrev == .keywordRegex) {
                    p += 1; var inClass = false
                    while p < n {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < n { p += 1 }
                        else if ch == "[" { inClass = true }
                        else if ch == "]" { inClass = false }
                        else if ch == "/" && !inClass { while p < n && chars[p].isLetter { p += 1 }; break }
                        else if ch == "\n" || ch == "\r" { break }
                    }
                    localPrev = .number; continue
                }
                if c == "{" {
                    if !tplStack.isEmpty { tplStack[tplStack.count - 1] += 1 }
                    localPrev = .punctAllowRegex; p += 1; continue
                }
                if c == "}" {
                    if !tplStack.isEmpty { tplStack[tplStack.count - 1] -= 1 }
                    localPrev = .punctAllowRegex; p += 1; continue
                }
                if c == "(" { depth += 1; localPrev = .punctAllowRegex; p += 1; continue }
                if c == ")" {
                    depth -= 1
                    if depth == 0 { return p }
                    localPrev = .punctNoRegex; p += 1; continue
                }
                if isIdentStart(c) {
                    let s0 = p
                    p += 1; while p < n && isIdentPart(chars[p]) { p += 1 }
                    let w = String(chars[s0..<p])
                    localPrev = regexPrecedingKeywords.contains(w) ? .keywordRegex : .ident
                    continue
                }
                if c.isNumber {
                    p += 1; while p < n && (chars[p].isNumber || chars[p] == "." || chars[p].isLetter) { p += 1 }
                    localPrev = .number; continue
                }
                localPrev = (c == "]") ? .punctNoRegex : .punctAllowRegex
                p += 1
            }
            return nil
        }

        /// `for (...)` の内側（`start..<end`）から、ネスト深さ 0 の `;` の位置を列挙する
        func topLevelSemicolons(in range: Range<Int>) -> [Int] {
            var semis: [Int] = []
            var p = range.lowerBound
            var paren = 0, brace = 0, bracket = 0
            var localPrev: TokenKind = .punctAllowRegex
            while p < range.upperBound {
                let c = chars[p]
                if c.isWhitespace { p += 1; continue }
                if c == "/" && p + 1 < range.upperBound && chars[p + 1] == "/" {
                    p += 2; while p < range.upperBound && chars[p] != "\n" && chars[p] != "\r" { p += 1 }; continue
                }
                if c == "/" && p + 1 < range.upperBound && chars[p + 1] == "*" {
                    p += 2; while p + 1 < range.upperBound && !(chars[p] == "*" && chars[p + 1] == "/") { p += 1 }; p = min(range.upperBound, p + 2); continue
                }
                if c == "'" || c == "\"" || c == "`" {
                    let q = c; p += 1
                    while p < range.upperBound {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < range.upperBound { p += 1 } else if ch == q { break }
                    }
                    localPrev = .number; continue
                }
                if c == "/" && (localPrev == .start || localPrev == .punctAllowRegex || localPrev == .keywordRegex) {
                    p += 1; var inClass = false
                    while p < range.upperBound {
                        let ch = chars[p]; p += 1
                        if ch == "\\" && p < range.upperBound { p += 1 }
                        else if ch == "[" { inClass = true }
                        else if ch == "]" { inClass = false }
                        else if ch == "/" && !inClass { while p < range.upperBound && chars[p].isLetter { p += 1 }; break }
                        else if ch == "\n" || ch == "\r" { break }
                    }
                    localPrev = .number; continue
                }
                if c == "(" { paren += 1; localPrev = .punctAllowRegex }
                else if c == ")" { paren -= 1; localPrev = .punctNoRegex }
                else if c == "{" { brace += 1; localPrev = .punctAllowRegex }
                else if c == "}" { brace -= 1; localPrev = .punctAllowRegex }
                else if c == "[" { bracket += 1; localPrev = .punctAllowRegex }
                else if c == "]" { bracket -= 1; localPrev = .punctNoRegex }
                else if c == ";" && paren == 0 && brace == 0 && bracket == 0 {
                    semis.append(p)
                    localPrev = .punctAllowRegex
                } else if isIdentStart(c) {
                    let s0 = p; p += 1
                    while p < range.upperBound && isIdentPart(chars[p]) { p += 1 }
                    let w = String(chars[s0..<p])
                    localPrev = regexPrecedingKeywords.contains(w) ? .keywordRegex : .ident
                    continue
                } else {
                    localPrev = c.isNumber ? .number : .punctAllowRegex
                }
                p += 1
            }
            return semis
        }

        while i < n {
            let c = chars[i]

            // 空白
            if c.isWhitespace {
                out.append(c); i += 1; continue
            }
            // コメント
            if c == "/" && i + 1 < n && chars[i + 1] == "/" {
                while i < n && chars[i] != "\n" && chars[i] != "\r" { out.append(chars[i]); i += 1 }
                continue
            }
            if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                out.append(chars[i]); out.append(chars[i + 1]); i += 2
                while i + 1 < n && !(chars[i] == "*" && chars[i + 1] == "/") { out.append(chars[i]); i += 1 }
                if i + 1 < n { out.append(chars[i]); out.append(chars[i + 1]); i += 2 }
                continue
            }
            // 文字列
            if c == "'" || c == "\"" {
                skipQuote(c); continue
            }
            // テンプレートリテラル
            if c == "`" {
                out.append(c); i += 1
                skipTemplateBody()
                continue
            }
            // テンプレートリテラル内の `${ ... }` の閉じ `}`
            if c == "}" && !templateBraceDepths.isEmpty && templateBraceDepths[templateBraceDepths.count - 1] == 0 {
                templateBraceDepths.removeLast()
                out.append(c); i += 1
                skipTemplateBody()
                continue
            }
            // 正規表現リテラル
            if c == "/" && (prevKind == .start || prevKind == .punctAllowRegex || prevKind == .keywordRegex) {
                skipRegex(); continue
            }
            // 識別子 / キーワード
            if isIdentStart(c) {
                let start = i
                i += 1
                while i < n && isIdentPart(chars[i]) { i += 1 }
                let word = String(chars[start..<i])
                let afterDot = (prevKind == .dot)
                appendString(word)

                if !afterDot && word == "while" {
                    let pOpen = nextSignificant(i)
                    if pOpen < n && chars[pOpen] == "(", let pClose = findMatchingParen(pOpen) {
                        // `while` と `(` の間（空白・コメント）を出力
                        while i <= pOpen { out.append(chars[i]); i += 1 }
                        let inner = String(chars[i..<pClose])
                        let instrumentedInner = instrumentLoops(inner)
                        appendString("(__nemTick(),(")
                        appendString(instrumentedInner)
                        appendString("))")
                        out.append(chars[pClose])
                        i = pClose + 1
                        prevKind = .punctNoRegex
                        continue
                    }
                } else if !afterDot && word == "for" {
                    let pOpen = nextSignificant(i)
                    if pOpen < n && chars[pOpen] == "(", let pClose = findMatchingParen(pOpen) {
                        let semis = topLevelSemicolons(in: (pOpen + 1)..<pClose)
                        if semis.count == 2 {
                            // C-style `for (init; cond; update)`: cond に __nemTick() を差し込む
                            while i <= pOpen { out.append(chars[i]); i += 1 }
                            let initPart = instrumentLoops(String(chars[i..<semis[0]]))
                            let condRaw = String(chars[(semis[0] + 1)..<semis[1]])
                            let condTrim = condRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                            let updPart = instrumentLoops(String(chars[(semis[1] + 1)..<pClose]))
                            appendString(initPart)
                            out.append(";")
                            if condTrim.isEmpty {
                                appendString("(__nemTick(),true)")
                                // 元にあった改行だけは保持して行番号をずらさない
                                for ch in condRaw where ch == "\n" { out.append(ch) }
                            } else {
                                appendString("(__nemTick(),(")
                                appendString(instrumentLoops(condRaw))
                                appendString("))")
                            }
                            out.append(";")
                            appendString(updPart)
                            out.append(chars[pClose])
                            i = pClose + 1
                            prevKind = .punctNoRegex
                            continue
                        } else if semis.isEmpty {
                            // for..in / for..of: 本体が `{` なら `{` の直後に `__nemTick();`
                            let pBrace = nextSignificant(pClose + 1)
                            if pBrace < n && chars[pBrace] == "{" {
                                while i <= pBrace { out.append(chars[i]); i += 1 }
                                appendString("__nemTick();")
                                if !templateBraceDepths.isEmpty { templateBraceDepths[templateBraceDepths.count - 1] += 1 }
                                prevKind = .punctAllowRegex
                                continue
                            }
                        }
                    }
                } else if !afterDot && word == "do" {
                    let pBrace = nextSignificant(i)
                    if pBrace < n && chars[pBrace] == "{" {
                        while i <= pBrace { out.append(chars[i]); i += 1 }
                        appendString("__nemTick();")
                        if !templateBraceDepths.isEmpty { templateBraceDepths[templateBraceDepths.count - 1] += 1 }
                        prevKind = .punctAllowRegex
                        continue
                    }
                }

                prevKind = regexPrecedingKeywords.contains(word) ? .keywordRegex : .ident
                continue
            }
            // 数値
            if c.isNumber {
                out.append(c); i += 1
                while i < n && (chars[i].isNumber || chars[i] == "." || chars[i].isLetter || chars[i] == "_") {
                    out.append(chars[i]); i += 1
                }
                prevKind = .number
                continue
            }
            // 記号
            if c == "{" {
                if !templateBraceDepths.isEmpty { templateBraceDepths[templateBraceDepths.count - 1] += 1 }
                out.append(c); i += 1
                prevKind = .punctAllowRegex
            } else if c == "}" {
                if !templateBraceDepths.isEmpty { templateBraceDepths[templateBraceDepths.count - 1] -= 1 }
                out.append(c); i += 1
                prevKind = .punctAllowRegex
            } else if c == "." {
                out.append(c); i += 1
                prevKind = .dot
            } else if c == ")" || c == "]" {
                out.append(c); i += 1
                prevKind = .punctNoRegex
            } else if (c == "+" || c == "-") && i + 1 < n && chars[i + 1] == c {
                out.append(c); out.append(chars[i + 1]); i += 2
                prevKind = .punctNoRegex
            } else {
                out.append(c); i += 1
                prevKind = .punctAllowRegex
            }
        }
        return String(out)
    }

    /// 計装後のコードが構文エラーを起こす場合は安全のため元のコードを返す
    static func safeInstrument(_ src: String, in context: JSContext) -> String {
        let inst = instrumentLoops(src)
        guard inst != src else { return src }
        guard let ctxRef = context.jsGlobalContextRef else { return src }
        let jsInst = JSStringCreateWithUTF8CString(inst)
        defer { JSStringRelease(jsInst) }
        if JSCheckScriptSyntax(ctxRef, jsInst, nil, 1, nil) {
            return inst
        }
        return src
    }
}
