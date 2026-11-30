import AppKit
import CoreText
import NemCore

/// フレーム全体（窓の並び＋モードライン＋ミニバッファ）を自前で描く。IME も受ける。
final class FrameView: NSView, NSTextInputClient {
    let editor: Editor
    /// このビューが描くフレーム（C-x 5 で増える。1 フレーム = 1 つの macOS の窓）
    let neFrame: Frame
    var isCurrent: Bool { editor.currentFrame === neFrame }
    var onChange: (() -> Void)?

    private(set) var font: NSFont
    private var lineHeight: CGFloat = 16
    private var ascent: CGFloat = 12
    private var charWidth: CGFloat = 8
    /// 太字・斜体のフォントの覚え（鍵は太字 1・斜体 2）
    private var styledFonts: [UInt8: NSFont] = [:]

    // IME の未確定文字列
    private var marked: NSAttributedString?
    private var markedSelection = NSRange(location: 0, length: 0)
    /// 選択中の窓のカーソル位置（IME 候補窓の位置合わせ用。ビュー座標）
    private var cursorRect = CGRect.zero

    init(editor: Editor, frame: Frame, fontSize: CGFloat = 13) {
        self.editor = editor
        self.neFrame = frame
        font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        super.init(frame: .zero)
        setFont(font)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// font-size・font-family の設定を当てる
    func applyFontOptions() {
        let size = CGFloat(editor.intOption("font-size") ?? 13)
        let family = editor.stringOption("font-family") ?? ""
        let f = family.isEmpty ? nil : NSFont(name: family, size: size)
        setFont(f ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular))
    }

    func setFont(_ f: NSFont) {
        font = f
        let ctf = f as CTFont
        ascent = ceil(CTFontGetAscent(ctf))
        lineHeight = ceil(CTFontGetAscent(ctf) + CTFontGetDescent(ctf) + CTFontGetLeading(ctf)) + 2
        charWidth = ("M" as NSString).size(withAttributes: [.font: f]).width
        styledFonts = [:]
        needsDisplay = true
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    func refresh() {
        needsDisplay = true
        if controlsInputSource && isCurrent { InputSource.sync(wantsASCII: editor.wantsASCIIInput) }
        onChange?()
    }

    /// 入力ソースを切り替えてよいか（撮影・検証のときは利用者の入力ソースに触れない）
    var controlsInputSource = ProcessInfo.processInfo.environment["NEM_SNAPSHOT"] == nil

    /// IME を通さずに受けるキー（前置きキーの途中、C-u の後の数字）
    private func bypassIME(_ event: NSEvent) -> String? {
        guard editor.keySequencePending || editor.prefixPending else { return nil }
        // メニューに無い ⌘ の組は s-（Emacs の super の書き方）を付けて渡す。前置きには続かず「… is undefined」で
        // 前置きが取り消される（以前は ⌘ を無視した文字として前置きに続いていた。2026-11-29 に直した）
        if event.modifierFlags.contains(.command) { return "s-" + (InputSource.asciiKey(for: event) ?? "<key\(event.keyCode)>") }
        guard let k = InputSource.asciiKey(for: event) else { return nil }
        if editor.keySequencePending { return k }
        return k.count == 1 && (k.first!.isNumber || k == "-") ? k : nil
    }

    // MARK: - 色

    private var fg: NSColor { .textColor }
    private var bg: NSColor { .textBackgroundColor }
    private var cursorColor: NSColor { .controlAccentColor }
    private var regionColor: NSColor { .selectedTextBackgroundColor }
    private var matchColor: NSColor { NSColor.systemYellow.withAlphaComponent(0.55) }
    private func modelineColor(active: Bool) -> NSColor {
        NSColor.labelColor.withAlphaComponent(active ? 0.20 : 0.07)
    }

    // MARK: - 描画

    private var minibufferHeight: CGFloat { lineHeight + 6 }

    override func draw(_ dirtyRect: NSRect) {
        bg.setFill()
        bounds.fill()
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - minibufferHeight)
        for (w, r) in neFrame.layout.frames(in: area) {
            drawWindow(w, in: r)
            if r.maxX < area.maxX - 1 {
                NSColor.separatorColor.setFill()
                CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height).fill()
            }
        }
        drawMinibuffer(in: CGRect(x: 0, y: area.maxY, width: bounds.width, height: minibufferHeight))
        // 窓の大きさが端末の大きさと違えば合わせ、描き直す
        if editor.syncTerminalSizes() {
            DispatchQueue.main.async { [weak self] in self?.needsDisplay = true }
        }
    }

    private func drawWindow(_ w: Window, in r: CGRect) {
        let b = w.buffer
        let selected = isCurrent && w === neFrame.selectedWindow
        let modeH = lineHeight + 4
        let visible = max(1, Int((r.height - modeH) / lineHeight))
        w.visibleLines = visible
        // 本文の左端と幅（行番号の欄の分だけ右へ寄り、狭くなる）
        let gutter = editor.lineNumberColumns(b)
        w.visibleColumns = textColumns(r, gutter: gutter)
        let left = textLeft(r, gutter: gutter)
        let composing = selected ? preedit : nil
        let rows = editor.ensurePointVisible(w, preedit: composing)
        // 見えている行まで色を付ける（jit-lock。規則は宣言、処理は Swift）
        editor.fontify(b, through: rows.last?.line ?? 0)
        let pointLine = b.line(of: w.point.position)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(x: r.minX, y: r.minY, width: r.width - 1, height: r.height - modeH)).setClip()

        let region: Range<Int>? = {
            // 領域は選んでいる窓にだけ出す（Emacs の highlight-nonselected-windows の既定）
            guard selected, b.markActive, let m = b.mark else { return nil }
            return min(m.position, w.point.position)..<max(m.position, w.point.position)
        }()
        let match: Range<Int>? = selected ? editor.searchHighlight : nil
        let hideCursor = b.terminal.map { $0.charMode && !$0.emulator.cursorVisible } ?? false

        // 色は論理行ごとに 1 回だけ取り出す（長い行は表示行が何本もあるので、表示行ごとに写さない）
        var styled: (line: Int, styles: [UInt32]?) = (-1, nil)
        for (i, sr) in rows.enumerated() {
            let line = sr.line
            let ls = b.lineStart(line), le = b.lineEnd(line)
            let y = r.minY + CGFloat(i) * lineHeight
            if gutter > 0 && sr.row == 0 {
                drawLineNumber(line + 1, current: line == pointLine, at: CGPoint(x: r.minX + 4, y: y), gutter: gutter)
            }
            var d = RowDecor()
            d.terminal = b.terminal != nil
            if styled.line != line { styled = (line, b.hasStyles ? Array(b.styles[ls..<le]) : nil) }
            d.styles = styled.styles
            for (rr, c) in [(region, regionColor), (match, matchColor)] {
                guard let rr else { continue }
                let lo = max(rr.lowerBound, ls), hi = min(rr.upperBound, le)
                if lo < hi { d.highlights.append(((lo - ls)..<(hi - ls), c)) }
            }
            if line == pointLine {
                var c = w.point.position - ls
                if let p = composing {
                    // 未確定の文字は置き方に差し込んである。見た目と下線もそれに合わせてずらす
                    let at = c
                    if var st = d.styles {
                        st.insert(contentsOf: repeatElement(0, count: p.text.count), at: min(at, st.count))
                        d.styles = st
                    }
                    d.highlights = []
                    d.preedit = at..<(at + p.text.count)
                    d.preeditSelection = preeditSelection(at: at)
                    c += p.cursor
                }
                if !hideCursor && sr.layout.row(of: c) == sr.row {
                    d.cursor = c
                    d.cursorStyle = selected ? .block : .hollow
                }
            }
            let rect = drawRow(sr.layout, row: sr.row, origin: CGPoint(x: left, y: y), columns: w.visibleColumns,
                               hscroll: sr.hscroll, d)
            if selected, let rect { cursorRect = rect }
        }
        NSGraphicsContext.restoreGraphicsState()

        // モードライン
        let mr = CGRect(x: r.minX, y: r.maxY - modeH, width: r.width - 1, height: modeH)
        modelineColor(active: selected).setFill()
        mr.fill()
        let col = b.column(of: w.point.position)
        // Emacs と同じ: 読み取り専用は %%（変更ありは %*）
        // 端末のバッファは仕組みとして読み取り専用にしているだけなので出さない
        let state = b.readOnly && b.terminal == nil ? (b.modified ? "%*" : "%%") : (b.modified ? "**" : "--")
        let pct: String = {
            let firstLine = rows.first?.line ?? 0
            let top = firstLine == 0 && rows.first?.row == 0
            let bottom = rows.last.map { $0.line == b.lineCount - 1 && $0.row == $0.layout.rowCount - 1 } ?? true
            if top && bottom { return "All" }
            if top { return "Top" }
            if bottom { return "Bot" }
            return "\(min(99, firstLine * 100 / max(1, b.lineCount - visible)))%"
        }()
        let s = " \(b.coding.encoding.mnemonic)\(b.coding.lineEnding.mnemonic)\(state)  \(b.name)    \(pct)  L\(pointLine + 1)  C\(col)    (\(modeName(b)))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: selected ? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold) : font,
            .foregroundColor: selected ? fg : NSColor.secondaryLabelColor,
        ]
        (s as NSString).draw(at: CGPoint(x: mr.minX + 2, y: mr.minY + 2), withAttributes: attrs)
    }

    private func modeName(_ b: Buffer) -> String {
        if let t = b.terminal {
            if !t.running { return "Term:exited" }
            return t.charMode ? "Term:char" : "Term:copy"
        }
        return editor.modeLineName(b)
    }

    private func drawMinibuffer(in r: CGRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()
        let origin = CGPoint(x: r.minX + 4, y: r.minY + 3)
        let columns = textColumns(r, gutter: 0)
        if let prompt = editor.minibufferPrompt, editor.minibufferFrame === neFrame {
            let mb = editor.minibufferBuffer
            let body = editor.minibufferSecret ? String(repeating: "•", count: mb.count) : mb.string
            var chars = Array(prompt + body + editor.minibufferNote)
            let sel = isCurrent && neFrame.selectedWindow === editor.minibufferWindow
            var d = RowDecor()
            d.promptLength = prompt.count
            var cursor = min(chars.count, prompt.count + editor.minibufferWindow.point.position)
            if sel, let p = preedit {
                chars.insert(contentsOf: p.text, at: cursor)
                d.preedit = cursor..<(cursor + p.text.count)
                d.preeditSelection = preeditSelection(at: cursor)
                cursor += p.cursor
            }
            d.cursor = cursor
            d.cursorStyle = sel ? .block : .hollow
            let layout = LineLayout(chars, tabWidth: 8)
            // 長い入力は、カーソルが見えるように横へずらす
            let cx = layout.x[cursor]
            let hscroll = cx < columns - 2 ? 0 : cx - columns * 2 / 3
            let rect = drawRow(layout, row: 0, origin: origin, columns: columns, hscroll: hscroll, d)
            if sel, let rect { cursorRect = rect }
        } else if isCurrent {
            _ = drawRow(LineLayout(Array(editor.echo), tabWidth: 8), row: 0, origin: origin, columns: columns,
                        hscroll: 0, RowDecor())
        }
    }

    // MARK: - 行の描画

    enum CursorStyle { case block, hollow, none }

    /// 行の飾り（位置はどれも行の中の文字の位置）
    private struct RowDecor {
        var cursor: Int?
        var cursorStyle = CursorStyle.none
        var highlights: [(Range<Int>, NSColor)] = []
        var styles: [UInt32]?
        var promptLength = 0
        var preedit: Range<Int>?
        var preeditSelection: Range<Int>?
        var terminal = false
    }

    private func textLeft(_ r: CGRect, gutter: Int) -> CGFloat { r.minX + 4 + CGFloat(gutter) * charWidth }
    private func textColumns(_ r: CGRect, gutter: Int) -> Int { max(2, Int((r.width - 8) / charWidth) - gutter) }

    /// IME の未確定の文字（NemCore の置き方に差し込む形）
    private var preedit: Preedit? {
        guard let m = marked, m.length > 0 else { return nil }
        let before = (m.string as NSString).substring(to: min(markedSelection.location, m.length))
        return Preedit(text: m.string, cursor: before.count)
    }

    /// 未確定の文字のうち、変換中の文節（行の中の位置）
    private func preeditSelection(at: Int) -> Range<Int>? {
        guard let m = marked, markedSelection.length > 0, NSMaxRange(markedSelection) <= m.length else { return nil }
        let ns = m.string as NSString
        let lo = ns.substring(to: markedSelection.location).count
        let hi = ns.substring(to: NSMaxRange(markedSelection)).count
        return (at + lo)..<(at + hi)
    }

    private func drawLineNumber(_ n: Int, current: Bool, at origin: CGPoint, gutter: Int) {
        let text = String(n)
        let attrs: [NSAttributedString.Key: Any] = [.font: font,
                                                    .foregroundColor: current ? fg : NSColor.tertiaryLabelColor]
        (text as NSString).draw(at: CGPoint(x: origin.x + CGFloat(gutter - 1 - text.count) * charWidth, y: origin.y + 1),
                                withAttributes: attrs)
    }

    private func styledFont(_ traits: UInt8) -> NSFont {
        if traits == 0 { return font }
        if let f = styledFonts[traits] { return f }
        var t: NSFontDescriptor.SymbolicTraits = []
        if traits & 1 != 0 { t.insert(.bold) }
        if traits & 2 != 0 { t.insert(.italic) }
        let f = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(t), size: font.pointSize) ?? font
        styledFonts[traits] = f
        return f
    }

    /// 置いた行の表示行 row を描く。origin は本文の左端、columns は本文の幅の桁数。カーソルの矩形を返す。
    /// 字の位置は NemCore の桁のとおりに置く（端末と同じマス目。全角は 2 桁）
    private func drawRow(_ l: LineLayout, row: Int, origin: CGPoint, columns: Int, hscroll: Int, _ d: RowDecor) -> CGRect? {
        let all = l.characters(inRow: row)
        func colX(_ column: Int) -> CGFloat { origin.x + CGFloat(column - hscroll) * charWidth }

        // 見える文字の範囲。横にずらしていれば左端の 1 桁、右にはみ出せば右端の 1 桁を印に使う
        var cutRight = false
        var lo = all.lowerBound, hi = all.upperBound
        if !d.terminal {
            cutRight = !all.isEmpty && l.trailingColumn(of: all.upperBound - 1, inRow: row) - hscroll > columns - 1
            if hscroll > 0 {
                var a = all.lowerBound, z = all.upperBound
                while a < z { let m = (a + z) / 2; if l.x[m] < hscroll + 1 { a = m + 1 } else { z = m } }
                lo = a
            }
            if cutRight {
                var a = lo, z = all.upperBound
                while a < z { let m = (a + z) / 2; if l.x[m] + l.widths[m] <= hscroll + columns - 1 { a = m + 1 } else { z = m } }
                hi = a
            }
        }
        let visible = lo..<max(lo, hi)

        // 文字列（タブと制御文字は、同じ長さの空白にする）
        var text = ""
        var offsets: [Int] = [0]   // 見える k 番目の文字の UTF-16 の位置
        for i in visible {
            let ch = l.chars[i]
            if let u = ch.unicodeScalars.first, u.value < 32 || u.value == 127 {
                text += String(repeating: " ", count: ch.utf16.count)
            } else {
                text.append(ch)
            }
            offsets.append(offsets[offsets.count - 1] + ch.utf16.count)
        }
        func nsRange(_ r: Range<Int>) -> NSRange? {
            let a = max(r.lowerBound, visible.lowerBound), b = min(r.upperBound, visible.upperBound)
            guard a < b else { return nil }
            return NSRange(location: offsets[a - visible.lowerBound],
                           length: offsets[b - visible.lowerBound] - offsets[a - visible.lowerBound])
        }

        let s = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: fg])
        if d.promptLength > 0, let r = nsRange(0..<d.promptLength) { s.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: r) }

        // text properties（色付け・端末の色など）
        var backgrounds: [(Range<Int>, NSColor)] = []
        if let styles = d.styles, !styles.isEmpty {
            var i = visible.lowerBound
            while i < min(visible.upperBound, styles.count) {
                let id = styles[i]
                var j = i
                while j < min(visible.upperBound, styles.count) && styles[j] == id { j += 1 }
                if id != 0, let range = nsRange(i..<j) {
                    let st = StyleTable.shared.style(id)
                    var fgc = st.fg == .default ? fg : termColor(st.fg, bold: st.bold)
                    var bgc: NSColor? = st.bg == .default ? nil : termColor(st.bg, bold: false)
                    if st.inverse { let f = fgc; fgc = bgc ?? bg; bgc = f }
                    if st.dim { fgc = fgc.withAlphaComponent(0.6) }
                    s.addAttribute(.foregroundColor, value: fgc, range: range)
                    if let bgc { backgrounds.append((i..<j, bgc)) }
                    let t: UInt8 = (st.bold ? 1 : 0) | (st.italic ? 2 : 0)
                    if t != 0 { s.addAttribute(.font, value: styledFont(t), range: range) }
                    if st.underline { s.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                    if st.strike { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                }
                i = j
            }
        }
        if let p = d.preedit, let r = nsRange(p) {
            s.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
        }
        if let p = d.preeditSelection, let r = nsRange(p) {
            s.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: r)
        }

        // 背景（後ろに空けた桁も塗る）
        for (r, c) in backgrounds + d.highlights {
            let a = max(r.lowerBound, visible.lowerBound), b = min(r.upperBound, visible.upperBound)
            guard a < b else { continue }
            c.setFill()
            let x0 = colX(l.x[a])
            CGRect(x: x0, y: origin.y, width: colX(l.trailingColumn(of: b - 1, inRow: row)) - x0, height: lineHeight).fill()
        }

        // カーソル
        var cursorRect: CGRect?
        if let c = d.cursor, l.x[c] >= hscroll, l.x[c] - hscroll < columns {
            var width = charWidth
            if c < l.chars.count && l.chars[c] != "\t" { width = max(2, CGFloat(l.widths[c]) * charWidth) }
            let rect = CGRect(x: colX(l.x[c]), y: origin.y, width: width, height: lineHeight)
            cursorRect = rect
            switch d.cursorStyle {
            case .block:
                cursorColor.setFill()
                if d.preedit != nil {
                    CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height).fill()
                } else {
                    rect.fill()
                    if let r = nsRange(c..<(c + 1)) { s.addAttribute(.foregroundColor, value: NSColor.white, range: r) }
                }
            case .hollow:
                cursorColor.setStroke()
                NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            case .none: break
            }
        }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return cursorRect }
        // UTF-16 の位置 → その文字の桁と桁数（末尾は行の見える部分の右端）
        var colAt: [Int] = [], cellsAt: [Int] = []
        colAt.reserveCapacity(s.length + 1); cellsAt.reserveCapacity(s.length)
        for i in visible {
            for _ in 0..<l.chars[i].utf16.count { colAt.append(l.x[i] - hscroll); cellsAt.append(l.widths[i]) }
        }
        colAt.append(visible.isEmpty ? 0 : l.trailingColumn(of: visible.upperBound - 1, inRow: row) - hscroll)
        drawGrid(CTLineCreateWithAttributedString(s), text: s.string as NSString, colAt: colAt, cellsAt: cellsAt, origin: origin, ctx: ctx)

        // 表の区切りの行の空きは "-" で埋める
        if !l.fills.isEmpty {
            let st = StyleTable.shared.style(Faces.id("table"))
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: st.fg == .default ? fg : termColor(st.fg, bold: false)]
            let first = hscroll > 0 ? hscroll + 1 : 0, last = hscroll + columns - (cutRight ? 1 : 0)
            for f in l.fills {
                let a = max(f.lowerBound, first), b = min(f.upperBound, last)
                if a < b { (String(repeating: "-", count: b - a) as NSString).draw(at: CGPoint(x: colX(a), y: origin.y + 1), withAttributes: attrs) }
            }
        }

        // 続きと切れ目の印（端末の Emacs と同じ: 折り返しは "\"、切れていれば "$"）
        let marker: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
        if hscroll > 0 && !all.isEmpty {
            ("$" as NSString).draw(at: CGPoint(x: origin.x, y: origin.y + 1), withAttributes: marker)
        }
        let wraps = row + 1 < l.rowCount
        if wraps || cutRight {
            ((wraps ? "\\" : "$") as NSString).draw(at: CGPoint(x: origin.x + CGFloat(columns - 1) * charWidth, y: origin.y + 1),
                                                    withAttributes: marker)
        }
        return cursorRect
    }

    /// 字形をマス目の位置に置いて描く。罫線は線として引く。
    /// 1 文字が複数の字形になるとき（結合文字など）は、字形どうしの位置を保ってまとめて置く
    private func drawGrid(_ line: CTLine, text: NSString, colAt: [Int], cellsAt: [Int], origin: CGPoint, ctx: CGContext) {
        let baseline = origin.y + ascent + 1
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            if n == 0 { continue }
            let attrs = CTRunGetAttributes(run) as! [NSAttributedString.Key: Any]
            let runFont = (attrs[.font] as? NSFont) ?? font
            let color = (attrs[.foregroundColor] as? NSColor) ?? fg
            var glyphs = [CGGlyph](repeating: 0, count: n)
            var idx = [CFIndex](repeating: 0, count: n)
            var adv = [CGSize](repeating: .zero, count: n)
            var natural = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetStringIndices(run, CFRange(location: 0, length: n), &idx)
            CTRunGetAdvances(run, CFRange(location: 0, length: n), &adv)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &natural)
            var outGlyphs: [CGGlyph] = []
            var pos: [CGPoint] = []
            var k = 0
            while k < n {
                // 同じマスに入る字形（同じ文字の字形）をまとめる
                let si = min(idx[k], cellsAt.count - 1)
                var end = k + 1
                while end < n && colAt[min(idx[end], cellsAt.count - 1)] == colAt[si] { end += 1 }
                let cellW = CGFloat(max(1, cellsAt[si])) * charWidth
                let cx = origin.x + CGFloat(colAt[si]) * charWidth
                let width = (k..<end).reduce(CGFloat(0)) { $0 + adv[$1].width }
                let ch = text.character(at: si)
                if (0x2500...0x257F).contains(ch), drawBox(ch, x: cx, y: origin.y, w: cellW, color: color, ctx: ctx) { k = end; continue }
                // 字形の幅がマスと違うとき（全角の字形・代わりのフォント）はマスの中央に置く
                let dx = max(0, (cellW - width) / 2)
                for g in k..<end {
                    outGlyphs.append(glyphs[g])
                    pos.append(CGPoint(x: cx + dx + natural[g].x - natural[k].x, y: natural[g].y))
                }
                k = end
            }
            if !outGlyphs.isEmpty {
                // 上下反転のビュー: 基線へ移して y を反転してから描く
                ctx.saveGState()
                ctx.textMatrix = .identity
                ctx.translateBy(x: 0, y: baseline)
                ctx.scaleBy(x: 1, y: -1)
                ctx.setFillColor(color.cgColor)
                CTFontDrawGlyphs(runFont as CTFont, outGlyphs, pos, outGlyphs.count, ctx)
                ctx.restoreGState()
            }
            // 下線・取り消し線（字形を直接描くので自分で引く）
            let r = CTRunGetStringRange(run)
            let x0 = origin.x + CGFloat(colAt[min(r.location, colAt.count - 1)]) * charWidth
            let x1 = origin.x + CGFloat(colAt[min(r.location + r.length, colAt.count - 1)]) * charWidth
            ctx.setFillColor(color.cgColor)
            if let u = attrs[.underlineStyle] as? Int {
                ctx.fill(CGRect(x: x0, y: baseline + 2, width: x1 - x0, height: u == NSUnderlineStyle.thick.rawValue ? 2 : 1))
            }
            if attrs[.strikethroughStyle] != nil { ctx.fill(CGRect(x: x0, y: origin.y + lineHeight / 2, width: x1 - x0, height: 1)) }
        }
        ctx.restoreGState()
    }

    /// 罫線（U+2500〜）を線で引く。描けたら true
    private func drawBox(_ ch: unichar, x: CGFloat, y: CGFloat, w: CGFloat, color: NSColor, ctx: CGContext) -> Bool {
        // 上・右・下・左の太さ（0: 無し 1: 細 2: 太 3: 二重）と、角を丸めるか
        let t: (Int, Int, Int, Int, Bool)
        switch ch {
        case 0x2500, 0x2504, 0x2508, 0x254C: t = (0, 1, 0, 1, false)   // ─ ┄ ┈ ╌
        case 0x2501, 0x2505, 0x2509, 0x254D: t = (0, 2, 0, 2, false)   // ━
        case 0x2502, 0x2506, 0x250A, 0x254E: t = (1, 0, 1, 0, false)   // │
        case 0x2503, 0x2507, 0x250B, 0x254F: t = (2, 0, 2, 0, false)   // ┃
        case 0x250C: t = (0, 1, 1, 0, false)   // ┌
        case 0x2510: t = (0, 0, 1, 1, false)   // ┐
        case 0x2514: t = (1, 1, 0, 0, false)   // └
        case 0x2518: t = (1, 0, 0, 1, false)   // ┘
        case 0x250F: t = (0, 2, 2, 0, false)   // ┏
        case 0x2513: t = (0, 0, 2, 2, false)   // ┓
        case 0x2517: t = (2, 2, 0, 0, false)   // ┗
        case 0x251B: t = (2, 0, 0, 2, false)   // ┛
        case 0x251C: t = (1, 1, 1, 0, false)   // ├
        case 0x2524: t = (1, 0, 1, 1, false)   // ┤
        case 0x252C: t = (0, 1, 1, 1, false)   // ┬
        case 0x2534: t = (1, 1, 0, 1, false)   // ┴
        case 0x253C: t = (1, 1, 1, 1, false)   // ┼
        case 0x2550: t = (0, 3, 0, 3, false)   // ═
        case 0x2551: t = (3, 0, 3, 0, false)   // ║
        case 0x2554: t = (0, 3, 3, 0, false)   // ╔
        case 0x2557: t = (0, 0, 3, 3, false)   // ╗
        case 0x255A: t = (3, 3, 0, 0, false)   // ╚
        case 0x255D: t = (3, 0, 0, 3, false)   // ╝
        case 0x256D: t = (0, 1, 1, 0, true)    // ╭
        case 0x256E: t = (0, 0, 1, 1, true)    // ╮
        case 0x256F: t = (1, 0, 0, 1, true)    // ╯
        case 0x2570: t = (1, 1, 0, 0, true)    // ╰
        case 0x2574: t = (0, 0, 0, 1, false)   // ╴
        case 0x2575: t = (1, 0, 0, 0, false)   // ╵
        case 0x2576: t = (0, 1, 0, 0, false)   // ╶
        case 0x2577: t = (0, 0, 1, 0, false)   // ╷
        default: return false
        }
        let h = lineHeight
        let mx = (x + w / 2).rounded(.down) + 0.5, my = (y + h / 2).rounded(.down) + 0.5
        let light = max(1, (charWidth / 8).rounded())
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineCap(.butt)
        func seg(_ weight: Int, _ from: CGPoint, _ to: CGPoint) {
            guard weight > 0 else { return }
            if weight == 3 {
                // 二重線: 線に直交する向きに 2 本
                let horizontal = from.y == to.y
                let o = light * 1.5
                ctx.setLineWidth(light)
                for d in [-o, o] {
                    ctx.move(to: horizontal ? CGPoint(x: from.x, y: from.y + d) : CGPoint(x: from.x + d, y: from.y))
                    ctx.addLine(to: horizontal ? CGPoint(x: to.x, y: to.y + d) : CGPoint(x: to.x + d, y: to.y))
                }
                ctx.strokePath()
                return
            }
            ctx.setLineWidth(weight == 2 ? light * 2 : light)
            ctx.move(to: from); ctx.addLine(to: to); ctx.strokePath()
        }
        let (up, right, down, left, round) = t
        // 二重線の角（╔ ╗ ╚ ╝）: 外側の線と内側の線をそれぞれ 1 本の折れ線で引く（2 本ずつ別に引くと角で交差してはみ出す）
        let arms = [up, right, down, left].filter { $0 > 0 }
        if arms.count == 2 && arms.allSatisfy({ $0 == 3 }) && (up == 3) != (down == 3) && (left == 3) != (right == 3) {
            let hd: CGFloat = right == 3 ? 1 : -1, vd: CGFloat = down == 3 ? 1 : -1
            let o = light * 1.5
            let ex = right == 3 ? x + w : x, ey = down == 3 ? y + h : y
            ctx.setLineWidth(light)
            for s in [CGFloat(-1), 1] {   // -1: 外側、1: 内側
                let cx = mx + s * hd * o, cy = my + s * vd * o
                ctx.move(to: CGPoint(x: ex, y: cy))
                ctx.addLine(to: CGPoint(x: cx, y: cy))
                ctx.addLine(to: CGPoint(x: cx, y: ey))
            }
            ctx.strokePath()
            ctx.restoreGState()
            return true
        }
        if round {
            ctx.setLineWidth(light)
            let r = min(w, h) / 2
            let a = CGPoint(x: up > 0 ? mx : (right > 0 ? x + w : x), y: up > 0 ? y : (down > 0 ? y + h : my))
            let b = CGPoint(x: right > 0 ? x + w : (left > 0 ? x : mx), y: (right > 0 || left > 0) ? my : y + h)
            // 縦の端 → 中央の手前 → 曲がって横の端
            let vEnd = CGPoint(x: mx, y: up > 0 ? y : y + h)
            let hEnd = CGPoint(x: right > 0 ? x + w : x, y: my)
            _ = (a, b)
            ctx.move(to: vEnd)
            ctx.addLine(to: CGPoint(x: mx, y: my + (up > 0 ? -r : r)))
            ctx.addQuadCurve(to: CGPoint(x: mx + (right > 0 ? r : -r), y: my), control: CGPoint(x: mx, y: my))
            ctx.addLine(to: hEnd)
            ctx.strokePath()
        } else {
            seg(up, CGPoint(x: mx, y: y), CGPoint(x: mx, y: my))
            seg(down, CGPoint(x: mx, y: my), CGPoint(x: mx, y: y + h))
            seg(left, CGPoint(x: x, y: my), CGPoint(x: mx, y: my))
            seg(right, CGPoint(x: mx, y: my), CGPoint(x: x + w, y: my))
            // 縦横の線を中央で隙間なくつなぐ
            if (up > 0 || down > 0) && (left > 0 || right > 0) {
                let wd = max(up, down, left, right) >= 2 ? light * 2 : light
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: mx - wd / 2, y: my - wd / 2, width: wd, height: wd))
            }
        }
        ctx.restoreGState()
        return true
    }

    // MARK: - 端末の色

    /// xterm の 16 色（明暗の外観に合わせて少し調整）
    private static let ansi16: [(CGFloat, CGFloat, CGFloat)] = [
        (0.0, 0.0, 0.0), (0.80, 0.19, 0.19), (0.05, 0.62, 0.20), (0.75, 0.60, 0.0),
        (0.14, 0.38, 0.85), (0.70, 0.22, 0.72), (0.0, 0.62, 0.68), (0.80, 0.80, 0.80),
        (0.40, 0.40, 0.40), (0.95, 0.30, 0.30), (0.20, 0.80, 0.30), (0.93, 0.80, 0.20),
        (0.36, 0.56, 1.0), (0.90, 0.40, 0.92), (0.20, 0.82, 0.86), (1.0, 1.0, 1.0),
    ]

    /// システムの色（外観に合わせて変わる）
    static func namedColor(_ n: String) -> NSColor? {
        switch n {
        case "link": return .linkColor
        case "secondary": return .secondaryLabelColor
        case "tertiary": return .tertiaryLabelColor
        case "accent": return .controlAccentColor
        case "code-bg": return NSColor.labelColor.withAlphaComponent(0.07)
        case "quote-bg": return NSColor.controlAccentColor.withAlphaComponent(0.08)
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "teal": return .systemTeal
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "red": return .systemRed
        case "pink": return .systemPink
        case "indigo": return .systemIndigo
        case "brown": return .systemBrown
        case "gray": return .systemGray
        default: return nil
        }
    }

    func termColor(_ c: TermColor, bold: Bool) -> NSColor {
        switch c {
        case .default: return fg
        case .named(let n): return FrameView.namedColor(n) ?? fg
        case .rgb(let r, let g, let b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case .indexed(var i):
            if bold && i < 8 { i += 8 }
            if i < 16 {
                // 黒と白は外観に合わせる（暗い外観で黒文字が消えないように）
                if i == 0 || i == 7 || i == 15 {
                    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    if i == 0 { return dark ? NSColor(white: 0.35, alpha: 1) : .black }
                    if i == 7 { return dark ? NSColor(white: 0.80, alpha: 1) : NSColor(white: 0.45, alpha: 1) }
                    return dark ? .white : NSColor(white: 0.25, alpha: 1)
                }
                let (r, g, b) = FrameView.ansi16[Int(i)]
                return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            }
            if i < 232 {
                let v = Int(i) - 16
                func l(_ x: Int) -> CGFloat { x == 0 ? 0 : CGFloat(55 + x * 40) / 255 }
                return NSColor(srgbRed: l(v / 36), green: l((v / 6) % 6), blue: l(v % 6), alpha: 1)
            }
            let g = CGFloat(8 + (Int(i) - 232) * 10) / 255
            return NSColor(srgbRed: g, green: g, blue: g, alpha: 1)
        }
    }

    // MARK: - キー入力

    /// いまのキーが char モードの端末へ送られるか（Shift つきの特殊キーを S- つきにする）
    private var terminalCharMode: Bool {
        editor.currentBuffer.terminal?.charMode == true && editor.selectedWindow !== editor.minibufferWindow
    }

    override func keyDown(with event: NSEvent) {
        editor.selectFrame(neFrame)
        if hasMarkedText() {
            inputContext?.handleEvent(event)
        } else if let k = KeyTranslator.key(for: event, terminal: terminalCharMode) {
            editor.handleKey(k)
        } else if let k = bypassIME(event) {
            // 前置きキー（ESC・C-x など）の直後は IME を通さない（ESC x が M-x になる）
            editor.handleKey(k)
        } else if !(inputContext?.handleEvent(event) ?? false) {
            interpretKeyEvents([event])
        }
        refresh()
    }

    // MARK: - マウス

    /// ドラッグで領域を選ぶときの起点・端末へ送っているボタン・ホイールの端数
    private var dragAnchor: Int?
    private var mouseButtonToTerminal: Int?
    private var wheelRemainder: CGFloat = 0
    private var wheelRemainderX: CGFloat = 0

    /// 点の下の窓と、その窓の矩形（モードラインを除く本文の範囲か）
    private func windowAt(_ p: CGPoint) -> (Window, CGRect, inText: Bool)? {
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - minibufferHeight)
        for (w, r) in neFrame.layout.frames(in: area) where r.contains(p) {
            return (w, r, p.y < r.maxY - (lineHeight + 4))
        }
        return nil
    }

    /// 窓の中の点 → バッファの位置・画面の行・桁
    private func hit(_ w: Window, _ r: CGRect, _ p: CGPoint) -> (pos: Int, row: Int, col: Int) {
        let b = w.buffer
        let row = max(0, Int((p.y - r.minY) / lineHeight))
        let x = max(0, p.x - textLeft(r, gutter: editor.lineNumberColumns(b)))
        let col = Int(x / charWidth)
        let rows = editor.screenRows(w)
        let sr = rows[min(row, rows.count - 1)]
        let ls = b.lineStart(sr.line)
        if b.terminal != nil {
            // 端末はマス目: エミュレータと同じ文字幅で数える
            return (ls + TerminalEmulator.charIndex(in: b.lineText(sr.line), column: col), row, col)
        }
        let column = Double(x / charWidth) + Double(sr.hscroll)
        return (ls + sr.layout.nearestIndex(row: sr.row, column: column), row, col)
    }

    /// 端末の中のアプリがマウスを求めているなら送る。送ったら true
    private func sendMouseToTerminal(_ w: Window, _ ev: String, row: Int, col: Int, button: Int, _ event: NSEvent) -> Bool {
        guard let t = w.buffer.terminal, t.charMode, t.emulator.mouseTracking != 0 else { return false }
        let b = w.buffer
        let screenRow = b.line(of: w.start.position) + row - t.screenStartLine
        var mods: [String] = []
        if event.modifierFlags.contains(.shift) { mods.append("shift") }
        if event.modifierFlags.contains(.option) { mods.append("meta") }
        if event.modifierFlags.contains(.control) { mods.append("control") }
        let r = try? editor.call("terminal-mouse", ["event": .string(ev), "col": .int(col), "row": .int(screenRow),
                                                    "button": .int(button), "modifiers": .string(mods.joined(separator: " "))])
        return r == .bool(true)
    }

    override func mouseDown(with event: NSEvent) { handleMouseDown(event, button: 0) }
    override func rightMouseDown(with event: NSEvent) { handleMouseDown(event, button: 2) }
    override func otherMouseDown(with event: NSEvent) { handleMouseDown(event, button: 1) }

    private func handleMouseDown(_ event: NSEvent, button: Int) {
        editor.selectFrame(neFrame)
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard let (w, r, inText) = windowAt(p) else { return }
        if w !== editor.selectedWindow { editor.selectWindow(w) }
        guard inText else { refresh(); return }
        let h = hit(w, r, p)
        if sendMouseToTerminal(w, "press", row: h.row, col: h.col, button: button, event) {
            mouseButtonToTerminal = button; refresh(); return
        }
        guard button == 0 else { refresh(); return }
        let b = w.buffer
        // 端末（char モード）の画面はカーソルに縛られるので、クリックでは動かさない（ドラッグで選ぶとコピーの状態に入る）
        if let t = b.terminal, t.charMode { dragAnchor = h.pos; refresh(); return }
        b.markActive = false
        editor.point = h.pos
        if event.clickCount == 2 {
            // 2 回押しで語を選ぶ
            var s = h.pos, e = h.pos
            while s > 0, let c = b.char(at: s - 1), c.isLetter || c.isNumber || c == "_" { s -= 1 }
            while let c = b.char(at: e), c.isLetter || c.isNumber || c == "_" { e += 1 }
            if s < e { b.mark = b.makeMarker(s); b.markActive = true; editor.point = e }
        }
        dragAnchor = h.pos
        refresh()
    }

    override func mouseDragged(with event: NSEvent) { handleMouseDragged(event, button: 0) }
    override func rightMouseDragged(with event: NSEvent) { handleMouseDragged(event, button: 2) }

    private func handleMouseDragged(_ event: NSEvent, button: Int) {
        let p = convert(event.locationInWindow, from: nil)
        let w = editor.selectedWindow
        guard w !== editor.minibufferWindow,
              let r = neFrame.layout.frames(in: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - minibufferHeight))
                .first(where: { $0.0 === w })?.1 else { return }
        let h = hit(w, r, CGPoint(x: p.x, y: min(max(p.y, r.minY), r.maxY - lineHeight - 5)))
        if let btn = mouseButtonToTerminal {
            _ = sendMouseToTerminal(w, "drag", row: h.row, col: h.col, button: btn, event); return
        }
        guard button == 0, let anchor = dragAnchor, anchor != h.pos else { return }
        let b = w.buffer
        // 端末の char モードでドラッグしたら、コピーの状態（C-c C-j）に入って選ぶ（C-c C-k で戻る）
        if let t = b.terminal, t.charMode { _ = try? editor.call("terminal-copy-mode") }
        if !b.markActive { b.mark = b.makeMarker(anchor); b.markActive = true }
        editor.point = h.pos
        refresh()
    }

    override func mouseUp(with event: NSEvent) { handleMouseUp(event) }
    override func rightMouseUp(with event: NSEvent) { handleMouseUp(event) }
    override func otherMouseUp(with event: NSEvent) { handleMouseUp(event) }

    private func handleMouseUp(_ event: NSEvent) {
        defer { dragAnchor = nil; mouseButtonToTerminal = nil }
        guard let btn = mouseButtonToTerminal else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let (w, r, _) = windowAt(p) {
            let h = hit(w, r, p)
            _ = sendMouseToTerminal(w, "release", row: h.row, col: h.col, button: btn, event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let (w, r, _) = windowAt(p) else { return }
        // トラックパッドは画素、ホイールは行で来る
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / lineHeight : event.scrollingDeltaY
        // 横の動きが主なら横スクロール（横スクロールの表示と表の中）
        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX / charWidth : event.scrollingDeltaX
        if abs(dx) > abs(dy) {
            wheelRemainderX += dx
            let m = Int(wheelRemainderX)
            guard m != 0 else { return }
            wheelRemainderX -= CGFloat(m)
            if editor.scrollWindow(w, byColumns: -m) { refresh() }
            return
        }
        wheelRemainder += dy
        let n = Int(wheelRemainder)
        guard n != 0 else { return }
        wheelRemainder -= CGFloat(n)
        let up = n > 0
        if let t = w.buffer.terminal, t.charMode {
            let h = hit(w, r, p)
            if t.emulator.mouseTracking != 0 {
                for _ in 0..<min(abs(n), 10) { _ = sendMouseToTerminal(w, up ? "wheel-up" : "wheel-down", row: h.row, col: h.col, button: 0, event) }
                return
            }
            if t.emulator.usingAltScreen {
                // 代替画面（less・vim など）では上下の矢印として送る（DECSET 1007 相当）
                for _ in 0..<min(abs(n), 10) { editor.run("terminal-send-key", args: ["key": .string(up ? "<up>" : "<down>")]) }
                refresh(); return
            }
        }
        editor.scrollWindow(w, byRows: -n)
        refresh()
    }

    // MARK: - NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        editor.selectFrame(neFrame)
        let s = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        marked = nil
        if !s.isEmpty { editor.insertText(s) }
        refresh()
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let a = (string as? NSAttributedString) ?? NSAttributedString(string: (string as? String) ?? "")
        marked = a.length == 0 ? nil : a
        markedSelection = selectedRange
        needsDisplay = true
    }

    func unmarkText() {
        marked = nil
        needsDisplay = true
    }

    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }

    func markedRange() -> NSRange {
        marked.map { NSRange(location: 0, length: $0.length) } ?? NSRange(location: NSNotFound, length: 0)
    }

    func hasMarkedText() -> Bool { marked != nil }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [.underlineStyle] }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let win = window else { return .zero }
        return win.convertToScreen(convert(cursorRect, to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    override func doCommand(by selector: Selector) {
        let map: [Selector: String] = [
            #selector(insertNewline(_:)): "RET",
            #selector(deleteBackward(_:)): "DEL",
            #selector(insertTab(_:)): "TAB",
            #selector(deleteForward(_:)): "<deletechar>",
            #selector(cancelOperation(_:)): "C-g",
        ]
        if let k = map[selector] { editor.handleKey(k) }
    }
}
