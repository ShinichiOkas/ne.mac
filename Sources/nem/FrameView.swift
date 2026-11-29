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
    private var paragraph = NSMutableParagraphStyle()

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
        paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = charWidth * 8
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
        w.visibleColumns = max(1, Int((r.width - 8) / charWidth))
        let firstLine = w.ensurePointVisible()
        // 見えている行まで色を付ける（jit-lock。規則は宣言、処理は Swift）
        editor.fontify(b, through: firstLine + visible)
        let pointLine = b.line(of: w.point.position)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(x: r.minX, y: r.minY, width: r.width - 1, height: r.height - modeH)).setClip()

        let region: Range<Int>? = {
            // 領域は選んでいる窓にだけ出す（Emacs の highlight-nonselected-windows の既定）
            guard selected, b.markActive, let m = b.mark else { return nil }
            return min(m.position, w.point.position)..<max(m.position, w.point.position)
        }()
        let match: Range<Int>? = selected ? editor.searchHighlight : nil
        // タブの幅はバッファごと（tab-width）
        paragraph.defaultTabInterval = charWidth * CGFloat(max(1, editor.intOption("tab-width", in: b) ?? 8))
        defer { paragraph.defaultTabInterval = charWidth * 8 }

        for i in 0..<visible {
            let line = firstLine + i
            if line >= b.lineCount { break }
            let ls = b.lineStart(line), le = b.lineEnd(line)
            let text = b.text(ls..<le)
            var hl: [(Range<Int>, NSColor)] = []
            for (rr, c) in [(region, regionColor), (match, matchColor)] {
                guard let rr else { continue }
                let lo = max(rr.lowerBound, ls), hi = min(rr.upperBound, le)
                if lo < hi { hl.append(((lo - ls)..<(hi - ls), c)) }
            }
            let isCursorLine = line == pointLine
            let y = r.minY + CGFloat(i) * lineHeight
            let hideCursor = b.terminal.map { $0.charMode && !$0.emulator.cursorVisible } ?? false
            let rect = drawLine(text, origin: CGPoint(x: r.minX + 4, y: y),
                                cursor: isCursorLine && !hideCursor ? w.point.position - ls : nil,
                                cursorStyle: selected ? .block : .hollow,
                                highlights: hl, styles: b.hasStyles ? Array(b.styles[ls..<le]) : nil,
                                withMarked: selected && isCursorLine, grid: b.terminal != nil)
            if selected, isCursorLine, let rect { cursorRect = rect }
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
            if b.lineCount <= visible { return "All" }
            if firstLine == 0 { return "Top" }
            if firstLine + visible >= b.lineCount { return "Bot" }
            return "\(firstLine * 100 / max(1, b.lineCount - visible))%"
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
        if let prompt = editor.minibufferPrompt, editor.minibufferFrame === neFrame {
            let mb = editor.minibufferBuffer
            let body = editor.minibufferSecret ? String(repeating: "•", count: mb.count) : mb.string
            let text = prompt + body + editor.minibufferNote
            let sel = isCurrent && neFrame.selectedWindow === editor.minibufferWindow
            let rect = drawLine(text, origin: origin,
                                cursor: prompt.count + editor.minibufferWindow.point.position,
                                cursorStyle: sel ? .block : .hollow,
                                highlights: [], promptLength: prompt.count, withMarked: sel)
            if sel, let rect { cursorRect = rect }
        } else if isCurrent {
            _ = drawLine(editor.echo, origin: origin, cursor: nil, cursorStyle: .none, highlights: [], withMarked: false)
        }
    }

    enum CursorStyle { case block, hollow, none }

    /// 1 行を描く。カーソルの矩形を返す。
    private func drawLine(_ text: String, origin: CGPoint, cursor: Int?, cursorStyle: CursorStyle,
                          highlights: [(Range<Int>, NSColor)], styles: [UInt32]? = nil, promptLength: Int = 0,
                          withMarked: Bool, grid: Bool = false) -> CGRect? {
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg, .paragraphStyle: paragraph]
        let s = NSMutableAttributedString(string: text, attributes: base)
        func u16(_ chars: Int) -> Int { String(text.prefix(chars)).utf16.count }
        if promptLength > 0 {
            s.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: NSRange(location: 0, length: u16(promptLength)))
        }
        // text properties（端末の色など）
        var styleBg: [(NSRange, NSColor)] = []
        if let styles, !styles.isEmpty {
            var i = 0
            var u = 0
            let chars = Array(text)
            while i < min(chars.count, styles.count) {
                let id = styles[i]
                var j = i, len = 0
                while j < min(chars.count, styles.count) && styles[j] == id { len += chars[j].utf16.count; j += 1 }
                if id != 0 {
                    let st = StyleTable.shared.style(id)
                    let range = NSRange(location: u, length: len)
                    var fgc = st.fg == .default ? fg : termColor(st.fg, bold: st.bold)
                    var bgc: NSColor? = st.bg == .default ? nil : termColor(st.bg, bold: false)
                    if st.inverse { let f = fgc; fgc = bgc ?? bg; bgc = f }
                    if st.dim { fgc = fgc.withAlphaComponent(0.6) }
                    s.addAttribute(.foregroundColor, value: fgc, range: range)
                    if let bgc { styleBg.append((range, bgc)) }
                    if st.bold || st.italic {
                        var traits: NSFontDescriptor.SymbolicTraits = []
                        if st.bold { traits.insert(.bold) }
                        if st.italic { traits.insert(.italic) }
                        let d = font.fontDescriptor.withSymbolicTraits(traits)
                        if let f2 = NSFont(descriptor: d, size: font.pointSize) { s.addAttribute(.font, value: f2, range: range) }
                    }
                    if st.underline { s.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                    if st.strike { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                }
                u += len
                i = j
            }
        }
        var bgRanges: [(NSRange, NSColor)] = styleBg + highlights.map { r, c in
            let lo = u16(r.lowerBound)
            return (NSRange(location: lo, length: u16(r.upperBound) - lo), c)
        }
        var cur: Int? = cursor.map(u16)
        if withMarked, let m = marked, let c = cur {
            let ms = NSMutableAttributedString(attributedString: m)
            ms.addAttributes([.font: font, .foregroundColor: fg, .paragraphStyle: paragraph,
                              .underlineStyle: NSUnderlineStyle.single.rawValue],
                             range: NSRange(location: 0, length: ms.length))
            if markedSelection.length > 0 {
                ms.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: markedSelection)
            }
            s.insert(ms, at: c)
            bgRanges = []
            cur = c + markedSelection.location
        }
        let ns = s.string as NSString
        let cursorChar: NSRange? = {
            guard let c = cur, c < ns.length else { return nil }
            return ns.rangeOfComposedCharacterSequence(at: c)
        }()
        if cursorStyle == .block, let cc = cursorChar, marked == nil || !withMarked {
            s.addAttribute(.foregroundColor, value: NSColor.white, range: cc)
        }

        let line = CTLineCreateWithAttributedString(s)
        // マス目（端末）: UTF-16 の位置 → 桁。全角は 2 桁
        var colAt: [Int] = []
        if grid {
            colAt.reserveCapacity(ns.length + 1)
            var col = 0
            for ch in s.string {
                let w = TerminalEmulator.width(of: ch)
                for _ in 0..<ch.utf16.count { colAt.append(col) }
                col += w
            }
            colAt.append(col)
        }
        func x(_ i: Int) -> CGFloat {
            if grid { return CGFloat(colAt[max(0, min(i, colAt.count - 1))]) * charWidth }
            return CTLineGetOffsetForStringIndex(line, i, nil)
        }

        for (r, c) in bgRanges where r.length > 0 {
            c.setFill()
            CGRect(x: origin.x + x(r.location), y: origin.y, width: x(r.location + r.length) - x(r.location), height: lineHeight).fill()
        }

        var cursorRect: CGRect?
        if let c = cur {
            let x0 = x(c)
            var wdt = charWidth
            if let cc = cursorChar {
                let ch = ns.substring(with: cc)
                if ch != "\t" { wdt = max(2, x(cc.location + cc.length) - x0) }
            }
            let rect = CGRect(x: origin.x + x0, y: origin.y, width: wdt, height: lineHeight)
            cursorRect = rect
            switch cursorStyle {
            case .block:
                if withMarked && marked != nil {
                    cursorColor.setFill()
                    CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height).fill()
                } else {
                    cursorColor.setFill()
                    rect.fill()
                }
            case .hollow:
                cursorColor.setStroke()
                NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            case .none: break
            }
        }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return cursorRect }
        if grid {
            drawGrid(line, attributed: s, colAt: colAt, origin: origin, ctx: ctx)
            return cursorRect
        }
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: origin.x, y: origin.y + ascent + 1)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return cursorRect
    }

    /// 字形をマス目の位置に置いて描く。罫線は線として引く
    private func drawGrid(_ line: CTLine, attributed s: NSAttributedString, colAt: [Int], origin: CGPoint, ctx: CGContext) {
        let ns = s.string as NSString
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
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetStringIndices(run, CFRange(location: 0, length: n), &idx)
            CTRunGetAdvances(run, CFRange(location: 0, length: n), &adv)
            var outGlyphs: [CGGlyph] = []
            var pos: [CGPoint] = []
            for k in 0..<n {
                let si = idx[k]
                let col = colAt[min(si, colAt.count - 1)]
                let nextCol = colAt[min(ns.rangeOfComposedCharacterSequence(at: si).upperBound, colAt.count - 1)]
                let cellW = CGFloat(max(1, nextCol - col)) * charWidth
                let cx = origin.x + CGFloat(col) * charWidth
                let ch = ns.character(at: si)
                if (0x2500...0x257F).contains(ch), drawBox(ch, x: cx, y: origin.y, w: cellW, color: color, ctx: ctx) { continue }
                // 字形の幅がマスと違うとき（全角の字形・代わりのフォント）はマスの中央に置く
                let dx = (cellW - adv[k].width) / 2
                outGlyphs.append(glyphs[k])
                pos.append(CGPoint(x: cx + max(0, dx), y: 0))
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
            if attrs[.underlineStyle] != nil { ctx.fill(CGRect(x: x0, y: baseline + 2, width: x1 - x0, height: 1)) }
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
        let line = min(b.lineCount - 1, b.line(of: w.start.position) + row)
        let ls = b.lineStart(line), text = b.lineText(line)
        let x = max(0, p.x - r.minX - 4)
        let col = Int(x / charWidth)
        if b.terminal != nil {
            // 端末はマス目: エミュレータと同じ文字幅で数える
            return (ls + TerminalEmulator.charIndex(in: text, column: col), row, col)
        }
        let attr = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        let ctl = CTLineCreateWithAttributedString(attr)
        let u = CTLineGetStringIndexForPosition(ctl, CGPoint(x: x, y: 0))
        var i = 0, acc = 0
        for ch in text { if acc >= max(0, u) { break }; acc += ch.utf16.count; i += 1 }
        return (ls + min(i, text.count), row, col)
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
        w.scroll(byLines: -n)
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
