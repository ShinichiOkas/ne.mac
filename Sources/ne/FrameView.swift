import AppKit
import CoreText
import NECore

/// フレーム全体（窓の並び＋モードライン＋ミニバッファ）を自前で描く。IME も受ける。
final class FrameView: NSView, NSTextInputClient {
    let editor: Editor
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

    init(editor: Editor, fontSize: CGFloat = 13) {
        self.editor = editor
        font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        super.init(frame: .zero)
        setFont(font)
    }

    required init?(coder: NSCoder) { fatalError() }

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
        onChange?()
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
        for (w, r) in editor.layout.frames(in: area) {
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
        let selected = w === editor.selectedWindow
        let modeH = lineHeight + 4
        let visible = max(1, Int((r.height - modeH) / lineHeight))
        w.visibleLines = visible
        w.visibleColumns = max(1, Int((r.width - 8) / charWidth))
        let firstLine = w.ensurePointVisible()
        let pointLine = b.line(of: w.point.position)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(x: r.minX, y: r.minY, width: r.width - 1, height: r.height - modeH)).setClip()

        let region: Range<Int>? = {
            guard b.markActive, let m = b.mark else { return nil }
            return min(m.position, w.point.position)..<max(m.position, w.point.position)
        }()
        let match: Range<Int>? = selected ? editor.isearch?.match : nil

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
                                withMarked: selected && isCursorLine)
            if selected, isCursorLine, let rect { cursorRect = rect }
        }
        NSGraphicsContext.restoreGraphicsState()

        // モードライン
        let mr = CGRect(x: r.minX, y: r.maxY - modeH, width: r.width - 1, height: modeH)
        modelineColor(active: selected).setFill()
        mr.fill()
        let col = b.column(of: w.point.position)
        let state = b.modified ? "**" : "--"
        let pct: String = {
            if b.lineCount <= visible { return "All" }
            if firstLine == 0 { return "Top" }
            if firstLine + visible >= b.lineCount { return "Bot" }
            return "\(firstLine * 100 / max(1, b.lineCount - visible))%"
        }()
        let s = " \(state)  \(b.name)    \(pct)  L\(pointLine + 1)  C\(col)    (\(modeName(b)))"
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
        switch b.fileURL?.pathExtension.lowercased() {
        case "swift": return "Swift"
        case "js", "mjs": return "JavaScript"
        case "md": return "Markdown"
        case "c", "h": return "C"
        case "py": return "Python"
        default: return "Fundamental"
        }
    }

    private func drawMinibuffer(in r: CGRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()
        let origin = CGPoint(x: r.minX + 4, y: r.minY + 3)
        if let prompt = editor.minibufferPrompt {
            let mb = editor.minibufferBuffer
            let body = editor.minibufferSecret ? String(repeating: "•", count: mb.count) : mb.string
            let text = prompt + body
            let sel = editor.selectedWindow === editor.minibufferWindow
            let rect = drawLine(text, origin: origin,
                                cursor: prompt.count + editor.minibufferWindow.point.position,
                                cursorStyle: sel ? .block : .hollow,
                                highlights: [], promptLength: prompt.count, withMarked: sel)
            if sel, let rect { cursorRect = rect }
        } else {
            _ = drawLine(editor.echo, origin: origin, cursor: nil, cursorStyle: .none, highlights: [], withMarked: false)
        }
    }

    enum CursorStyle { case block, hollow, none }

    /// 1 行を描く。カーソルの矩形を返す。
    private func drawLine(_ text: String, origin: CGPoint, cursor: Int?, cursorStyle: CursorStyle,
                          highlights: [(Range<Int>, NSColor)], styles: [UInt32]? = nil, promptLength: Int = 0,
                          withMarked: Bool) -> CGRect? {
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
        func x(_ i: Int) -> CGFloat { CTLineGetOffsetForStringIndex(line, i, nil) }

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
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: origin.x, y: origin.y + ascent + 1)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return cursorRect
    }

    // MARK: - 端末の色

    /// xterm の 16 色（明暗の外観に合わせて少し調整）
    private static let ansi16: [(CGFloat, CGFloat, CGFloat)] = [
        (0.0, 0.0, 0.0), (0.80, 0.19, 0.19), (0.05, 0.62, 0.20), (0.75, 0.60, 0.0),
        (0.14, 0.38, 0.85), (0.70, 0.22, 0.72), (0.0, 0.62, 0.68), (0.80, 0.80, 0.80),
        (0.40, 0.40, 0.40), (0.95, 0.30, 0.30), (0.20, 0.80, 0.30), (0.93, 0.80, 0.20),
        (0.36, 0.56, 1.0), (0.90, 0.40, 0.92), (0.20, 0.82, 0.86), (1.0, 1.0, 1.0),
    ]

    func termColor(_ c: TermColor, bold: Bool) -> NSColor {
        switch c {
        case .default: return fg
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

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            inputContext?.handleEvent(event)
        } else if let k = KeyTranslator.key(for: event) {
            editor.handleKey(k)
        } else if !(inputContext?.handleEvent(event) ?? false) {
            interpretKeyEvents([event])
        }
        refresh()
    }

    // MARK: - NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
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
