import Foundation

// 画面の桁の計算（2026-12-01）。論理行を、画面の表示行と桁に置く。
// 描画・カーソル・マウス・上下の移動・スクロールは、すべてここの結果を使う（別々に数えない）。
// 行の高さは固定。桁の数え方は端末と同じ（全角は 2 桁・タブは次のタブ位置まで）。AppKit に依存しない。

public enum TextCells {
    /// 文章のバッファでの 1 文字の桁数（タブは別に数える）
    public static func width(of ch: Character) -> Int {
        if ch.asciiValue != nil { return 1 }
        // 異体字セレクタ FE0F の付いた記号は絵文字の形（2 桁）で出る
        if ch.unicodeScalars.contains("\u{FE0F}") { return 2 }
        return TerminalEmulator.width(of: ch)
    }
}

/// 1 論理行を画面に置いた結果
public struct LineLayout {
    /// 置いた文字（IME の未確定の文字を差し込んだ後）
    public let chars: [Character]
    /// 文字の左端の桁（その表示行の左端から。表の詰め物を含めた位置）。chars.count 番目は行末
    public let x: [Int]
    /// 文字そのものの桁数（詰め物を含まない）
    public let widths: [Int]
    /// 表示行ごとの最初の文字の位置（昇順・先頭は 0）
    public let rowStarts: [Int]
    /// 詰め物を線で埋める所（表の区切りの行）。1 表示行の中の桁の範囲
    public let fills: [Range<Int>]
    /// 表の行なら、その表の行の範囲
    public let table: ClosedRange<Int>?

    public var rowCount: Int { rowStarts.count }

    /// chars を置く。wrapColumns があれば、その桁数を超える手前で次の表示行へ送る。
    /// padding は「その位置の文字の前に空ける桁数」
    public init(_ chars: [Character], tabWidth: Int, wrapColumns: Int? = nil, padding: [Int: Int] = [:],
                fill: Bool = false, table: ClosedRange<Int>? = nil,
                width: (Character) -> Int = TextCells.width) {
        var x = [Int](), widths = [Int](), rows = [0], fills = [Range<Int>]()
        x.reserveCapacity(chars.count + 1); widths.reserveCapacity(chars.count)
        let tab = max(1, tabWidth)
        var col = 0        // 表示行の中の桁
        var logical = 0    // 論理行の頭からの桁（タブ位置の基準）
        for (i, ch) in chars.enumerated() {
            let pad = padding.isEmpty ? 0 : padding[i] ?? 0
            let w = ch == "\t" ? tab - (logical + pad) % tab : width(ch)
            if let limit = wrapColumns, col + pad + w > limit, i > rows[rows.count - 1] {
                rows.append(i); col = 0
            }
            if fill && pad > 0 { fills.append(col..<(col + pad)) }
            x.append(col + pad); widths.append(w)
            col += pad + w; logical += pad + w
        }
        let last = padding.isEmpty ? 0 : padding[chars.count] ?? 0
        if fill && last > 0 { fills.append(col..<(col + last)) }
        x.append(col + last)
        self.chars = chars; self.x = x; self.widths = widths; rowStarts = rows; self.fills = fills; self.table = table
    }

    /// 位置 i（0…chars.count）の表示行
    public func row(of i: Int) -> Int {
        var lo = 0, hi = rowStarts.count - 1
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if rowStarts[m] <= i { lo = m } else { hi = m - 1 }
        }
        return lo
    }

    /// 表示行 r の文字の範囲
    public func characters(inRow r: Int) -> Range<Int> {
        rowStarts[r]..<(r + 1 < rowStarts.count ? rowStarts[r + 1] : chars.count)
    }

    /// 表示行 r にポイントを置ける位置（最後の表示行だけは行末も含む）
    public func positions(inRow r: Int) -> ClosedRange<Int> {
        let c = characters(inRow: r)
        return r + 1 < rowStarts.count ? c.lowerBound...max(c.lowerBound, c.upperBound - 1) : c.lowerBound...c.upperBound
    }

    /// 表示行 r の桁 column に掛かる位置（上下の移動・端末と同じ当たり方）
    public func index(row r: Int, column: Int) -> Int {
        let p = positions(inRow: r)
        var lo = p.lowerBound, hi = p.upperBound
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if x[m] <= column { lo = m } else { hi = m - 1 }
        }
        return lo
    }

    /// 表示行 r の桁 column（小数）にいちばん近い位置（マウス）
    public func nearestIndex(row r: Int, column: Double) -> Int {
        let i = index(row: r, column: Int(max(0, column)))
        guard i < chars.count, i < positions(inRow: r).upperBound else { return i }
        return column > Double(x[i]) + Double(widths[i]) / 2 ? i + 1 : i
    }

    /// 文字 i が占める右端の桁（後ろの詰め物を含む）
    public func trailingColumn(of i: Int, inRow r: Int) -> Int {
        i + 1 < characters(inRow: r).upperBound ? x[i + 1] : x[i] + widths[i]
    }
}

/// 窓の画面の 1 行
public struct ScreenRow {
    /// 論理行と、その中の表示行の番号
    public let line: Int
    public let row: Int
    public let layout: LineLayout
    /// この行を横にずらす桁数
    public let hscroll: Int
}

/// IME の未確定の文字（ポイントの位置に差し込んで置く）
public struct Preedit {
    /// 差し込む文字
    public let text: [Character]
    /// 差し込んだ文字の中のカーソル
    public let cursor: Int
    public init(text: String, cursor: Int) {
        self.text = Array(text); self.cursor = max(0, min(cursor, self.text.count))
    }
}

extension Editor {
    // MARK: - 行の置き方

    /// 行番号の欄の桁数（出さないときは 0。左右の空きを含む）
    public func lineNumberColumns(_ b: Buffer) -> Int {
        guard b.terminal == nil, b !== minibufferBuffer, boolOption("display-line-numbers", in: b) else { return 0 }
        return max(2, String(b.lineCount).count) + 2
    }

    /// 長い行を折り返さずに横へずらして見せるか
    public func truncatesLines(_ b: Buffer) -> Bool {
        b.terminal != nil || boolOption("truncate-lines", in: b)
    }

    /// 論理行 line を、本文の幅 columns 桁の窓に置く
    public func lineLayout(_ b: Buffer, line: Int, columns: Int, preedit: (at: Int, text: [Character])? = nil) -> LineLayout {
        var chars = Array(b.chars[b.lineStart(line)..<b.lineEnd(line)])
        // 端末の写しは、エミュレータと同じ文字幅で、折り返さずに置く
        if b.terminal != nil {
            if let p = preedit { chars.insert(contentsOf: p.text, at: max(0, min(p.at, chars.count))) }
            return LineLayout(chars, tabWidth: 8, width: { TerminalEmulator.width(of: $0) })
        }
        let tab = intOption("tab-width", in: b) ?? 8
        let table = tableLine(b, line: line)
        var padding = table?.padding ?? [:]
        if let p = preedit {
            let at = max(0, min(p.at, chars.count))
            chars.insert(contentsOf: p.text, at: at)
            padding = Dictionary(uniqueKeysWithValues: padding.map { ($0.key > at ? $0.key + p.text.count : $0.key, $0.value) })
        }
        // 表の行は折り返さない（列がずれるので、横にずらして見せる）。右端の 1 桁は印と行末のカーソルに空ける
        let wrap = truncatesLines(b) || table != nil ? nil : max(1, columns - 1)
        return LineLayout(chars, tabWidth: tab, wrapColumns: wrap, padding: padding,
                          fill: table?.separator ?? false, table: table?.rows)
    }

    /// 窓の中で行を置く（1 回の処理の中で使い回す）
    private final class WindowLines {
        let editor: Editor
        let window: Window
        var cache: [Int: LineLayout] = [:]
        let pointLine: Int
        /// ポイント（未確定の文字があれば、その中のカーソル）の、行の中の位置
        var pointIndex: Int
        var preedit: (at: Int, text: [Character])?

        init(_ editor: Editor, _ w: Window, preedit p: Preedit? = nil) {
            self.editor = editor; window = w
            let b = w.buffer, pos = b.clamp(w.point.position)
            pointLine = b.line(of: pos)
            pointIndex = pos - b.lineStart(pointLine)
            if let p, !p.text.isEmpty {
                preedit = (pointIndex, p.text)
                pointIndex += p.cursor
            }
        }

        func layout(_ line: Int) -> LineLayout {
            if let l = cache[line] { return l }
            let l = editor.lineLayout(window.buffer, line: line, columns: max(2, window.visibleColumns),
                                      preedit: line == pointLine ? preedit : nil)
            cache[line] = l
            return l
        }

        var pointRow: (line: Int, row: Int) { (pointLine, layout(pointLine).row(of: pointIndex)) }

        /// 先頭の目印が指す表示行
        var startRow: (line: Int, row: Int) {
            let b = window.buffer, pos = b.clamp(window.start.position)
            let l = b.line(of: pos)
            return (l, layout(l).row(of: pos - b.lineStart(l)))
        }

        func setStart(_ at: (line: Int, row: Int)) {
            window.start.position = window.buffer.clamp(window.buffer.lineStart(at.line) + layout(at.line).rowStarts[at.row])
        }

        /// 表示行を d 本ずらす（バッファの端で止まる）。ずらせた本数も返す
        func moved(_ from: (line: Int, row: Int), by d: Int) -> (at: (line: Int, row: Int), count: Int) {
            var (l, r) = from
            var n = 0
            while n < d {
                if r + 1 < layout(l).rowCount { r += 1 }
                else if l + 1 < window.buffer.lineCount { l += 1; r = 0 }
                else { break }
                n += 1
            }
            while n > d {
                if r > 0 { r -= 1 }
                else if l > 0 { l -= 1; r = layout(l).rowCount - 1 }
                else { break }
                n -= 1
            }
            return ((l, r), n)
        }

        /// この行を横にずらせるか（横スクロールの表示の全部の行と、折り返しの表示ではポイントのある表の行）
        func scrollsHorizontally(_ line: Int) -> Bool {
            let b = window.buffer
            if b.terminal != nil { return false }
            if editor.truncatesLines(b) { return true }
            guard let t = layout(pointLine).table else { return false }
            return t.contains(line)
        }

        func rows() -> [ScreenRow] {
            var out: [ScreenRow] = []
            var at = startRow
            let n = max(1, window.visibleLines)
            while out.count < n {
                out.append(ScreenRow(line: at.line, row: at.row, layout: layout(at.line),
                                     hscroll: scrollsHorizontally(at.line) ? window.hscroll : 0))
                let next = moved(at, by: 1)
                if next.count == 0 { break }
                at = next.at
            }
            return out
        }
    }

    // MARK: - 窓の表示

    /// いまの先頭から窓に出る表示行（マウスの当たり判定など。スクロールはしない）
    public func screenRows(_ w: Window) -> [ScreenRow] { WindowLines(self, w).rows() }

    /// ポイントが見えるように、先頭の表示行と横のずれを決めて、窓に出る表示行を返す
    @discardableResult
    public func ensurePointVisible(_ w: Window, preedit: Preedit? = nil) -> [ScreenRow] {
        let lines = WindowLines(self, w, preedit: preedit)
        let n = max(1, w.visibleLines)
        let point = lines.pointRow
        var start = lines.startRow
        var visible = false
        if !w.recenterRequested, point.line >= start.line, point.line - start.line < n {
            var at = start
            for _ in 0..<n {
                if at == point { visible = true; break }
                let next = lines.moved(at, by: 1)
                if next.count == 0 { break }
                at = next.at
            }
        }
        if !visible {
            start = lines.moved(point, by: -(n / 2)).at
            w.recenterRequested = false
        }
        lines.setStart(start)

        // 横のずれ
        if !lines.scrollsHorizontally(point.line) {
            w.hscroll = 0
            w.manualHScroll = nil
        } else if let m = w.manualHScroll, m.point == w.point.position, m.tick == w.buffer.changeTick {
            // 手で横にずらした後は、動くか打つまでそのまま
        } else {
            w.manualHScroll = nil
            let l = lines.layout(point.line)
            let i = lines.pointIndex
            let cx = l.x[i], cw = i < l.chars.count ? max(1, l.widths[i]) : 1
            let cols = max(2, w.visibleColumns)
            // 左端は「$」の印が 1 桁、右端も印の 1 桁を空ける
            let left = w.hscroll > 0 ? w.hscroll + 1 : 0
            if cx < left || cx + cw > w.hscroll + cols - 1 {
                w.hscroll = cx + cw <= cols - 1 ? 0 : max(0, cx - cols / 2)
            }
        }
        return lines.rows()
    }

    /// 表示行の単位で上下にスクロールする。ポイントが窓から出たら、窓の中へ寄せる
    public func scrollWindow(_ w: Window, byRows d: Int) {
        let lines = WindowLines(self, w)
        let n = max(1, w.visibleLines)
        let start = lines.moved(lines.startRow, by: d).at
        lines.setStart(start)
        let point = lines.pointRow
        let bottom = lines.moved(start, by: n - 1).at
        var target: (line: Int, row: Int)?
        if point < start { target = start } else if point > bottom { target = bottom }
        if let t = target {
            w.point.position = w.buffer.lineStart(t.line) + lines.layout(t.line).rowStarts[t.row]
        }
    }

    /// 横にずらす（正で右の方を見せる）。横スクロールの表示か、ポイントが表の中のときだけ
    @discardableResult
    public func scrollWindow(_ w: Window, byColumns d: Int) -> Bool {
        let lines = WindowLines(self, w)
        guard lines.scrollsHorizontally(lines.pointLine) else { return false }
        // 見えている行の右端より先へは行かない
        let widest = lines.rows().filter { lines.scrollsHorizontally($0.line) }.map { $0.layout.x[$0.layout.chars.count] }.max() ?? 0
        w.hscroll = max(0, min(w.hscroll + d, max(w.hscroll, widest - 1)))
        w.manualHScroll = (w.point.position, w.buffer.changeTick)
        return true
    }

    // MARK: - 上下の移動

    /// ポイントを n 行上下へ動かし、桁 goal（nil ならいまの桁）に寄せる。使った桁を返す。
    /// line-move-visual なら画面の行（折り返した行の中も動く）、そうでなければ論理行
    func moveLines(_ n: Int, goal: Int?) throws -> Int {
        let w = selectedWindow, b = w.buffer
        let visual = boolOption("line-move-visual", in: b) && !truncatesLines(b) && w !== minibufferWindow
        let columns = max(2, w.visibleColumns)
        var cache: [Int: LineLayout] = [:]
        func layout(_ l: Int) -> LineLayout {
            if let c = cache[l] { return c }
            var c = lineLayout(b, line: l, columns: columns)
            if !visual && c.rowCount > 1 {
                c = LineLayout(c.chars, tabWidth: intOption("tab-width", in: b) ?? 8)
            }
            cache[l] = c
            return c
        }
        var l = b.line(of: point)
        let i = point - b.lineStart(l)
        var r = layout(l).row(of: i)
        let column = goal ?? layout(l).x[i]
        for _ in 0..<abs(n) {
            if n > 0 {
                if r + 1 < layout(l).rowCount { r += 1 }
                else if l + 1 < b.lineCount { l += 1; r = 0 }
                else { point = b.count; throw EditorError("End of buffer") }
            } else {
                if r > 0 { r -= 1 }
                else if l > 0 { l -= 1; r = layout(l).rowCount - 1 }
                else { point = 0; throw EditorError("Beginning of buffer") }
            }
        }
        point = b.lineStart(l) + layout(l).index(row: r, column: column)
        return column
    }

    // MARK: - 設定とコマンド

    func registerDisplay() {
        for o in [
            Option("truncate-lines", .bool, default: .bool(false),
                   doc: "長い行を折り返さず、横にスクロールして見せる（nil なら折り返す。C-x x t で切り替え）", scope: .buffer, group: "display"),
            Option("display-line-numbers", .bool, default: .bool(false),
                   doc: "左の欄に行番号を出す（M-x display-line-numbers-mode はいまのバッファだけを切り替える）", scope: .buffer, group: "display"),
            Option("line-move-visual", .bool, default: .bool(true),
                   doc: "C-n・C-p を画面の行で動かす（折り返した行の中も動く。nil なら論理行）", scope: .buffer),
        ] { try? defineOption(o) }

        let numbers = MinorMode(name: "display-line-numbers-mode", lighter: "",
                                doc: "左の欄に行番号を出す・消す（このバッファ。全部のバッファは設定項目 display-line-numbers）")
        numbers.isEnabled = { e, b in e.boolOption("display-line-numbers", in: b) }
        numbers.toggled = { e, b, on in try e.setOption("display-line-numbers", .bool(on), local: true, buffer: b) }
        defineMinorMode(numbers)

        define("toggle-truncate-lines", doc: "長い行の見せ方を、折り返しと横スクロールで切り替える（このバッファ。C-x x t）",
               returns: "横スクロール（truncate-lines）になったら true") { e, _ in
            let b = e.currentBuffer
            let on = !e.boolOption("truncate-lines", in: b)
            try e.setOption("truncate-lines", .bool(on), local: true, buffer: b)
            e.message(on ? "Truncate long lines enabled" : "Truncate long lines disabled")
            return .bool(on)
        }
        let columns = Param("columns", .int, "ずらす桁数（省略で窓の幅 − 2）", default: .null)
        let prefixColumns: Interactive = { _, prefix, proceed in proceed(prefix.map { ["columns": .int($0)] } ?? [:]) }
        for (name, sign, doc) in [("scroll-left", 1, "表示を左へ送り、右の方を見る（C-x <。横スクロールの表示か表の中で）"),
                                  ("scroll-right", -1, "表示を右へ送り、左の方を見る（C-x >。横スクロールの表示か表の中で）")] {
            define(name, doc: doc, params: [columns], interactive: prefixColumns) { e, a in
                let w = e.selectedWindow
                if !e.scrollWindow(w, byColumns: sign * (a["columns"]?.intValue ?? max(1, w.visibleColumns - 2))) {
                    e.message("折り返しの表示です（C-x x t で横スクロールの表示にする）")
                }
                return .null
            }
        }
        for (k, c) in [("C-x x t", "toggle-truncate-lines"), ("C-x <", "scroll-left"), ("C-x >", "scroll-right")] {
            globalMap.bind(k, c)
        }
    }
}
