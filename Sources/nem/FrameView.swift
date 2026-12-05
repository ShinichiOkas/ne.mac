import AppKit
import CoreText
import NemCore

/// フレーム全体（窓の並び＋モードライン＋ミニバッファ）を自前で描く。IME も受ける。
final class FrameView: NSView, NSTextInputClient, NSDraggingSource {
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
        registerForDraggedTypes([.fileURL, .string])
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

    /// 罫線（U+2500〜）を線で引く。描けたら true。線の形と位置は NemCore（BoxDrawing）が決める
    private func drawBox(_ ch: unichar, x: CGFloat, y: CGFloat, w: CGFloat, color: NSColor, ctx: CGContext) -> Bool {
        guard let g = BoxDrawing.glyph(UInt32(ch)) else { return false }
        // マスの左右の端を画素の境目にそろえる（隣のマスと同じ値になり、継ぎ目が出ない）
        let scale = max(1, window?.backingScaleFactor ?? 2)
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        let cell = CGRect(x: snap(x), y: y, width: snap(x + w) - snap(x), height: lineHeight)
        let center = CGPoint(x: (x + w / 2).rounded(.down) + 0.5, y: (y + lineHeight / 2).rounded(.down) + 0.5)
        let light = max(1, (charWidth / 8).rounded())
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if g.round {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineCap(.butt)
            ctx.setLineWidth(light)
            let radius = min(w, lineHeight) / 2
            // 縦の端 → 中央の手前 → 曲がって横の端
            ctx.move(to: CGPoint(x: center.x, y: g.up > 0 ? cell.minY : cell.maxY))
            ctx.addLine(to: CGPoint(x: center.x, y: center.y + (g.up > 0 ? -radius : radius)))
            ctx.addQuadCurve(to: CGPoint(x: center.x + (g.right > 0 ? radius : -radius), y: center.y), control: center)
            ctx.addLine(to: CGPoint(x: g.right > 0 ? cell.maxX : cell.minX, y: center.y))
            ctx.strokePath()
        } else {
            ctx.setFillColor(color.cgColor)
            for r in BoxDrawing.rects(g, cell: cell, center: center, light: light) { ctx.fill(r) }
        }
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
    private var dragWindow: Window?
    private var dragMoved = false
    private var dragClickCount = 1
    private var lastDragEvent: NSEvent?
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
        // 最終行より下を押したら point-max（S-63・display.md §8）
        if row >= rows.count { return (b.count, row, col) }
        let sr = rows[row]
        let ls = b.lineStart(sr.line)
        if b.terminal != nil {
            // 端末はマス目: エミュレータと同じ文字幅で数える
            return (ls + TerminalEmulator.charIndex(in: b.lineText(sr.line), column: col), row, col)
        }
        let column = Double(x / charWidth) + Double(sr.hscroll)
        return (ls + sr.layout.nearestIndex(row: sr.row, column: column), row, col)
    }

    private func modifierPrefix(_ flags: NSEvent.ModifierFlags) -> String {
        var p = ""
        if flags.contains(.control) { p += "C-" }
        if flags.contains(.option) { p += "M-" }
        if flags.contains(.shift) { p += "S-" }
        return p
    }

    private func terminalModifiers(_ flags: NSEvent.ModifierFlags) -> String {
        var mods: [String] = []
        if flags.contains(.shift) { mods.append("shift") }
        if flags.contains(.option) { mods.append("meta") }
        if flags.contains(.control) { mods.append("control") }
        return mods.joined(separator: " ")
    }

    override func mouseDown(with event: NSEvent) { handleMouseDown(event, button: 0) }
    override func rightMouseDown(with event: NSEvent) { handleMouseDown(event, button: 2) }
    override func otherMouseDown(with event: NSEvent) { handleMouseDown(event, button: 1) }

    private func handleMouseDown(_ event: NSEvent, button: Int) {
        editor.selectFrame(neFrame)
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let mod = modifierPrefix(event.modifierFlags)
        let emacsBtn = button == 0 ? 1 : (button == 1 ? 2 : 3)

        // ミニバッファの入力領域クリック（window = 0）
        if p.y >= bounds.height - minibufferHeight {
            dragAnchor = nil; dragWindow = nil; dragMoved = false
            if editor.minibufferActive, let prompt = editor.minibufferPrompt {
                let promptW = CGFloat(prompt.count) * charWidth + 6
                let col = max(0, Int((p.x - promptW) / charWidth))
                let pos = min(editor.minibufferBuffer.count, col)
                let evName = "\(mod)<down-mouse-\(emacsBtn)>"
                editor.handleEvent(evName, context: ["window": .int(0), "position": .int(pos), "click-count": .int(event.clickCount)])
                refresh()
            }
            return
        }

        guard let (w, r, inText) = windowAt(p) else { return }
        if !inText {
            // モードライン押下: ドラッグ・離しは事象にしない（keys.md §1.3）
            dragAnchor = nil; dragWindow = nil; dragMoved = false
            let evName = "<mode-line> \(mod)<down-mouse-\(emacsBtn)>"
            editor.handleEvent(evName, context: ["window": .int(w.id)])
            refresh()
            return
        }

        let h = hit(w, r, p)
        let clicks = max(1, event.clickCount)
        let clickPrefix = clicks == 2 ? "double-" : (clicks >= 3 ? "triple-" : "")
        let evName = "\(mod)<\(clickPrefix)down-mouse-\(emacsBtn)>"
        var ctx: [String: Value] = [
            "window": .int(w.id),
            "position": .int(h.pos),
            "click-count": .int(clicks),
            "event": .string("press"),
            "col": .int(h.col),
            "row": .int(w.buffer.terminal.map { w.buffer.line(of: w.start.position) + h.row - $0.screenStartLine } ?? h.row),
            "button": .int(button),
            "modifiers": .string(terminalModifiers(event.modifierFlags))
        ]
        if button == 0 {
            dragAnchor = h.pos
            dragWindow = w
            dragMoved = false
            dragClickCount = clicks
        } else {
            dragAnchor = nil; dragWindow = nil; dragMoved = false
        }
        if let t = w.buffer.terminal, t.charMode, t.emulator.mouseTracking != 0 {
            mouseButtonToTerminal = button
        }
        ctx["start"] = .int(h.pos)
        editor.handleEvent(evName, context: ctx)
        refresh()
    }

    override func mouseDragged(with event: NSEvent) { handleMouseDragged(event, button: 0) }
    override func rightMouseDragged(with event: NSEvent) { handleMouseDragged(event, button: 2) }

    private func handleMouseDragged(_ event: NSEvent, button: Int) {
        let p = convert(event.locationInWindow, from: nil)
        guard let w = dragWindow ?? (mouseButtonToTerminal != nil ? editor.selectedWindow : nil),
              w !== editor.minibufferWindow,
              let r = neFrame.layout.frames(in: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - minibufferHeight))
                .first(where: { $0.0 === w })?.1 else { return }
        let h = hit(w, r, CGPoint(x: p.x, y: min(max(p.y, r.minY), r.maxY - lineHeight - 5)))
        if let btn = mouseButtonToTerminal {
            let screenRow = w.buffer.terminal.map { w.buffer.line(of: w.start.position) + h.row - $0.screenStartLine } ?? h.row
            editor.handleEvent("<drag-motion-mouse-1>", context: [
                "window": .int(w.id), "position": .int(h.pos), "start": .int(dragAnchor ?? h.pos),
                "event": .string("drag"), "col": .int(h.col), "row": .int(screenRow),
                "button": .int(btn), "modifiers": .string(terminalModifiers(event.modifierFlags))
            ])
            refresh()
            return
        }
        guard button == 0, let anchor = dragAnchor else { return }
        if anchor != h.pos {
            dragMoved = true
            // S-32・S-33: mouse-drag-and-drop-region と -cross-program が両方真のときは他アプリへテキストを引き出す
            if editor.isPendingCrossProgramRegionDrag {
                lastDragEvent = event
                dragAnchor = nil; dragWindow = nil; dragMoved = false
                editor.run("drag-region")
                refresh()
                return
            }
        }
        let mod = modifierPrefix(event.modifierFlags)
        let screenRow = w.buffer.terminal.map { w.buffer.line(of: w.start.position) + h.row - $0.screenStartLine } ?? h.row
        editor.handleEvent("\(mod)<drag-motion-mouse-1>", context: [
            "window": .int(w.id), "start": .int(anchor), "position": .int(h.pos),
            "event": .string("drag"), "col": .int(h.col), "row": .int(screenRow),
            "button": .int(0), "modifiers": .string(terminalModifiers(event.modifierFlags))
        ])
        refresh()
    }

    override func mouseUp(with event: NSEvent) { handleMouseUp(event, button: 0) }
    override func rightMouseUp(with event: NSEvent) { handleMouseUp(event, button: 2) }
    override func otherMouseUp(with event: NSEvent) { handleMouseUp(event, button: 1) }

    private func handleMouseUp(_ event: NSEvent, button: Int) {
        let anchor = dragAnchor
        let w = dragWindow
        let moved = dragMoved
        let clicks = dragClickCount
        let termBtn = mouseButtonToTerminal
        defer { dragAnchor = nil; dragWindow = nil; dragMoved = false; mouseButtonToTerminal = nil }

        let p = convert(event.locationInWindow, from: nil)
        if let btn = termBtn, let (tw, tr, _) = windowAt(p) {
            let h = hit(tw, tr, p)
            let screenRow = tw.buffer.terminal.map { tw.buffer.line(of: tw.start.position) + h.row - $0.screenStartLine } ?? h.row
            editor.handleEvent("<mouse-1>", context: [
                "window": .int(tw.id), "position": .int(h.pos),
                "event": .string("release"), "col": .int(h.col), "row": .int(screenRow),
                "button": .int(btn), "modifiers": .string(terminalModifiers(event.modifierFlags))
            ])
            refresh()
            return
        }
        guard button == 0, let anchor, let w else { return }
        let mod = modifierPrefix(event.modifierFlags)
        if moved, let r = neFrame.layout.frames(in: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - minibufferHeight)).first(where: { $0.0 === w })?.1 {
            let h = hit(w, r, CGPoint(x: p.x, y: min(max(p.y, r.minY), r.maxY - lineHeight - 5)))
            editor.handleEvent("\(mod)<drag-mouse-1>", context: ["window": .int(w.id), "start": .int(anchor), "position": .int(h.pos)])
        } else if clicks == 1 {
            editor.handleEvent("\(mod)<mouse-1>", context: ["window": .int(w.id), "position": .int(anchor)])
        } else {
            let cp = clicks == 2 ? "double-" : "triple-"
            editor.handleEvent("\(mod)<\(cp)mouse-1>", context: ["window": .int(w.id), "position": .int(anchor)])
        }
        refresh()
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let (w, r, _) = windowAt(p) else { return }
        let mod = modifierPrefix(event.modifierFlags)
        // トラックパッドは画素、ホイールは行で来る
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / lineHeight : event.scrollingDeltaY
        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX / charWidth : event.scrollingDeltaX
        if abs(dx) > abs(dy) {
            wheelRemainderX += dx
            let m = Int(wheelRemainderX)
            guard m != 0 else { return }
            wheelRemainderX -= CGFloat(m)
            let evName = m > 0 ? "\(mod)<wheel-left>" : "\(mod)<wheel-right>"
            editor.handleEvent(evName, context: ["window": .int(w.id), "columns": .int(-m)])
            refresh()
            return
        }
        wheelRemainder += dy
        let n = Int(wheelRemainder)
        guard n != 0 else { return }
        wheelRemainder -= CGFloat(n)
        let up = n > 0
        let h = hit(w, r, p)
        let screenRow = w.buffer.terminal.map { w.buffer.line(of: w.start.position) + h.row - $0.screenStartLine } ?? h.row
        let evName = up ? "\(mod)<wheel-up>" : "\(mod)<wheel-down>"
        var ctx: [String: Value] = [
            "window": .int(w.id),
            "event": .string(up ? "wheel-up" : "wheel-down"),
            "col": .int(h.col),
            "row": .int(screenRow),
            "button": .int(0),
            "modifiers": .string(terminalModifiers(event.modifierFlags))
        ]
        if event.modifierFlags.contains(.shift) {
            ctx["columns"] = .int(-n)
        } else {
            ctx["rows"] = .int(-n)
        }
        editor.handleEvent(evName, context: ctx)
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

    // MARK: - ドラッグ＆ドロップ（S-32。AD-1: コマンドを名前で呼ぶ）

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pb.string(forType: .string) != nil {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        editor.selectFrame(neFrame)
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            for u in urls {
                editor.run("find-file", args: ["path": .string(u.path)])
            }
            refresh()
            return true
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            let p = convert(sender.draggingLocation, from: nil)
            if let (w, r, inText) = windowAt(p), inText {
                let h = hit(w, r, p)
                editor.handleEvent("<down-mouse-1>", context: ["window": .int(w.id), "position": .int(h.pos), "click-count": .int(1)])
            }
            editor.run("insert", args: ["text": .string(text)])
            refresh()
            return true
        }
        return false
    }

    func beginExternalTextDrag(_ text: String) {
        guard let ev = lastDragEvent ?? NSApp.currentEvent else { return }
        lastDragEvent = nil
        let item = NSDraggingItem(pasteboardWriter: text as NSString)
        let loc = convert(ev.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: loc.x, y: loc.y, width: max(20, min(200, CGFloat(text.count) * charWidth)), height: lineHeight),
                              contents: nil)
        beginDraggingSession(with: [item], event: ev, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
