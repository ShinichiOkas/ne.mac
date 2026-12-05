import Foundation

/// 端末の色
public enum TermColor: Hashable {
    case `default`
    case indexed(UInt8)
    case rgb(UInt8, UInt8, UInt8)
    /// システムの色の名前（表示側が明暗の外観に合わせる。link・secondary・accent・code-bg・blue・purple など）
    case named(String)
}

/// セルの見た目（SGR）
public struct CellStyle: Hashable {
    public var fg: TermColor = .default
    public var bg: TermColor = .default
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false
    public var inverse = false
    public var strike = false
    public init() {}
    public static let plain = CellStyle()
}

/// 見た目の表（番号 ↔ CellStyle）。バッファの text properties はこの番号を持つ
public final class StyleTable {
    public static let shared = StyleTable()
    private var ids: [CellStyle: UInt32] = [.plain: 0]
    public private(set) var styles: [CellStyle] = [.plain]

    public func id(_ s: CellStyle) -> UInt32 {
        if let i = ids[s] { return i }
        let i = UInt32(styles.count)
        styles.append(s)
        ids[s] = i
        return i
    }

    public func style(_ id: UInt32) -> CellStyle { Int(id) < styles.count ? styles[Int(id)] : .plain }
}

struct Cell {
    var ch: Character = " "
    /// 1: 普通、2: 全角の左半分、0: 全角の右半分（続き）
    var width: UInt8 = 1
    var style = CellStyle.plain
}

/// xterm 互換の端末エミュレータ（自前のネイティブ実装・AD-4）。AppKit にも PTY にも依存しない。
/// バイト列を受け取り、セルの格子・カーソル・履歴を持つ。バッファへの写しは TerminalSession が作る。
public final class TerminalEmulator {
    public private(set) var rows: Int
    public private(set) var cols: Int
    var screen: [[Cell]]
    var mainScreen: [[Cell]]?          // 代替画面を使っている間の本画面
    public var usingAltScreen: Bool { mainScreen != nil }
    var scrollback: [[Cell]] = []
    public var maxScrollback = 5000
    /// 履歴から捨てた行の数（写しの位置合わせに使う）
    public private(set) var droppedScrollback = 0
    /// 履歴を消した回数（ED 3）。写しはこれが変わったらバッファの履歴の部分も消す
    public private(set) var scrollbackClears = 0

    public private(set) var cursorRow = 0
    public private(set) var cursorCol = 0
    var pendingWrap = false
    var scrollTop = 0
    var scrollBottom: Int
    var style = CellStyle()
    var saved: (row: Int, col: Int, style: CellStyle)?

    // モード
    public private(set) var appCursorKeys = false
    public private(set) var bracketedPaste = false
    /// マウスの報告（DECSET 1000: 押す・離す、1002: ＋押したまま動かす、1003: ＋すべての動き）。0 なら報告しない
    public private(set) var mouseTracking = 0
    /// マウスの報告を SGR の形（CSI < b;x;y M/m）で送る（DECSET 1006）
    public private(set) var sgrMouse = false
    /// 代替画面でホイールを上下の矢印キーとして送る（DECSET 1007）
    public private(set) var alternateScroll = false
    public private(set) var cursorVisible = true
    var autowrap = true
    var insertMode = false
    public private(set) var title = ""
    /// シェルが OSC 7 で知らせたカレントディレクトリ
    public private(set) var workingDirectory: String?

    /// 既定の前景色・背景色（OSC 10・11 の問い合わせに答える。表示側が外観に合わせて設定する）
    public var defaultForegroundRGB: (UInt8, UInt8, UInt8) = (0, 0, 0)
    public var defaultBackgroundRGB: (UInt8, UInt8, UInt8) = (255, 255, 255)
    var oscEndedWithBEL = true

    /// 端末から相手への返事（DSR・DA など）
    public var respond: (([UInt8]) -> Void)?

    public init(rows: Int = 24, cols: Int = 80) {
        self.rows = max(1, rows)
        self.cols = max(1, cols)
        screen = Array(repeating: Array(repeating: Cell(), count: max(1, cols)), count: max(1, rows))
        scrollBottom = max(1, rows) - 1
    }

    // MARK: - 解析器

    enum State { case ground, escape, escapeIntermediate, csi, osc, oscEscape, dcs, dcsEscape, charset }
    var state = State.ground
    var params: [Int] = []
    var currentParam: Int?
    var privateMarker: UInt8 = 0
    var intermediate: UInt8 = 0
    var osc: [UInt8] = []
    var utf8: [UInt8] = []
    var utf8Need = 0

    public func feed(_ s: String) { feed(Array(s.utf8)) }

    public func feed(_ bytes: [UInt8]) {
        for b in bytes { step(b) }
    }

    func step(_ b: UInt8) {
        switch state {
        case .ground:
            if utf8Need > 0 {
                if b & 0xC0 == 0x80 {
                    utf8.append(b)
                    if utf8.count == utf8Need { flushUTF8() }
                    return
                }
                utf8.removeAll(); utf8Need = 0
                put("\u{FFFD}")
            }
            if b < 0x20 { control(b); return }
            if b == 0x7F { return }
            if b < 0x80 { put(Character(Unicode.Scalar(b))); return }
            if b & 0xE0 == 0xC0 { utf8 = [b]; utf8Need = 2 }
            else if b & 0xF0 == 0xE0 { utf8 = [b]; utf8Need = 3 }
            else if b & 0xF8 == 0xF0 { utf8 = [b]; utf8Need = 4 }
            else { put("\u{FFFD}") }
        case .escape:
            escape(b)
        case .escapeIntermediate:
            if b >= 0x30 { state = .ground }
        case .charset:
            state = .ground
        case .csi:
            if b < 0x20 { control(b); return }   // CSI の途中の C0 は実行する
            switch b {
            case 0x30...0x39:
                currentParam = (currentParam ?? 0) * 10 + Int(b - 0x30)
                if currentParam! > 100_000 { currentParam = 100_000 }
            case 0x3B, 0x3A:
                params.append(currentParam ?? -1); currentParam = nil
            case 0x3C...0x3F:
                privateMarker = b
            case 0x20...0x2F:
                intermediate = b
            case 0x40...0x7E:
                params.append(currentParam ?? -1)
                csi(b)
                state = .ground
            default:
                state = .ground
            }
        case .osc:
            if b == 0x07 { oscEndedWithBEL = true; oscDone() }
            else if b == 0x1B { state = .oscEscape }
            else if osc.count < 4096 { osc.append(b) }
        case .oscEscape:
            if b == 0x5C { oscEndedWithBEL = false; oscDone() } else { state = .osc; osc.append(0x1B); osc.append(b) }
        case .dcs:
            if b == 0x1B { state = .dcsEscape } else if b == 0x07 { state = .ground }
        case .dcsEscape:
            state = b == 0x5C ? .ground : .dcs
        }
    }

    func flushUTF8() {
        let s = String(decoding: utf8, as: UTF8.self)
        utf8.removeAll(); utf8Need = 0
        for u in s.unicodeScalars { printScalar(u) }
    }

    func control(_ b: UInt8) {
        switch b {
        case 0x07: break                                  // BEL
        case 0x08:                                        // BS
            if cursorCol > 0 { cursorCol -= 1 }
            pendingWrap = false
        case 0x09:                                        // HT
            cursorCol = min(cols - 1, (cursorCol / 8 + 1) * 8)
        case 0x0A, 0x0B, 0x0C: linefeed()                 // LF VT FF
        case 0x0D: cursorCol = 0; pendingWrap = false     // CR
        case 0x1B:
            state = .escape; params = []; currentParam = nil; privateMarker = 0; intermediate = 0
        default: break
        }
    }

    func escape(_ b: UInt8) {
        state = .ground
        switch b {
        case 0x5B: state = .csi; params = []; currentParam = nil; privateMarker = 0; intermediate = 0  // [
        case 0x5D: state = .osc; osc = []                         // ]
        case 0x50, 0x58, 0x5E, 0x5F: state = .dcs                 // P X ^ _
        case 0x28, 0x29, 0x2A, 0x2B: state = .charset             // ( ) * +
        case 0x20...0x2F: state = .escapeIntermediate
        case 0x37: saveCursor()                                   // 7
        case 0x38: restoreCursor()                                // 8
        case 0x44: linefeed()                                     // D: IND
        case 0x45: cursorCol = 0; linefeed()                      // E: NEL
        case 0x4D: reverseIndex()                                 // M: RI
        case 0x63: reset()                                        // c: RIS
        default: break                                            // = > \ など
        }
    }

    func oscDone() {
        state = .ground
        let s = String(decoding: osc, as: UTF8.self)
        if let semi = s.firstIndex(of: ";") {
            let code = s[..<semi]
            let arg = s[s.index(after: semi)...]
            if code == "0" || code == "2" { title = String(arg) }
            if code == "7", let u = URL(string: String(arg)), u.isFileURL { workingDirectory = u.path }
            if (code == "10" || code == "11") && arg == "?" {
                // 色の問い合わせ: rgb:rrrr/gggg/bbbb で答える（相手はこれで明暗の配色を選ぶ）
                let (r, g, b) = code == "10" ? defaultForegroundRGB : defaultBackgroundRGB
                func h(_ v: UInt8) -> String { String(format: "%02x%02x", v, v) }
                let end = oscEndedWithBEL ? "\u{07}" : "\u{1B}\\"
                respond?(Array("\u{1B}]\(code);rgb:\(h(r))/\(h(g))/\(h(b))\(end)".utf8))
            }
        }
    }

    // MARK: - 文字

    static func isCombining(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .spacingMark: return true
        default: return u.value == 0x200D || (0xFE00...0xFE0F).contains(u.value) || (0x1F3FB...0x1F3FF).contains(u.value)
        }
    }

    /// 端末上の幅（全角・絵文字は 2）
    public static func width(of u: Unicode.Scalar) -> Int {
        let v = u.value
        if v < 0x1100 { return 1 }
        if u.properties.isEmojiPresentation { return 2 }
        switch v {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE10...0xFE19,
             0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF,
             0x20000...0x2FFFD, 0x30000...0x3FFFD:
            return 2
        default: return 1
        }
    }

    /// 書記素の端末上の幅（2 セル以上が 1 つの書記素になる字〈国旗・ZWJ 絵文字など〉は使ったマスの数の合計。S-59）
    public static func width(of ch: Character) -> Int {
        var total = 0
        for u in ch.unicodeScalars where !isCombining(u) {
            total += width(of: u)
        }
        return max(1, total)
    }

    /// 写したバッファの 1 行で、桁 column（マス目・0 始まり）にある文字の位置（行頭からの文字数）。
    /// 全角の右半分を指せばその文字。行末より右なら行の長さ。マウスの当たり判定に使う（2026-11-29: 表示側の近似をやめてこれに揃えた）
    public static func charIndex(in text: String, column: Int) -> Int {
        var c = 0, i = 0
        for ch in text {
            let w = width(of: ch)
            if c + w > column { break }
            c += w; i += 1
        }
        return i
    }

    func printScalar(_ u: Unicode.Scalar) {
        if TerminalEmulator.isCombining(u) {
            // 直前のセルにつなぐ
            var r = cursorRow, c = pendingWrap ? cursorCol : cursorCol - 1
            if c < 0 { return }
            if screen[r][c].width == 0 && c > 0 { c -= 1 }
            r = min(r, rows - 1)
            var s = String(screen[r][c].ch)
            s.unicodeScalars.append(u)
            screen[r][c].ch = Character(s)
            return
        }
        put(Character(u), width: TerminalEmulator.width(of: u))
    }

    func put(_ ch: Character, width w: Int = 1) {
        if pendingWrap && autowrap {
            cursorCol = 0
            linefeed()
        }
        pendingWrap = false
        if w == 2 && cursorCol == cols - 1 {
            if autowrap { screen[cursorRow][cursorCol] = Cell(ch: " ", width: 1, style: style); cursorCol = 0; linefeed() }
            else { return }
        }
        if insertMode {
            screen[cursorRow].insert(contentsOf: Array(repeating: Cell(ch: " ", width: 1, style: style), count: w), at: cursorCol)
            screen[cursorRow].removeLast(w)
        }
        clearWide(cursorRow, cursorCol)
        screen[cursorRow][cursorCol] = Cell(ch: ch, width: UInt8(w), style: style)
        if w == 2 && cursorCol + 1 < cols {
            clearWide(cursorRow, cursorCol + 1)
            screen[cursorRow][cursorCol + 1] = Cell(ch: " ", width: 0, style: style)
        }
        cursorCol += w
        if cursorCol >= cols {
            cursorCol = cols - 1
            pendingWrap = true
        }
    }

    /// 全角の片割れを壊すときは、もう片方を空白にする
    func clearWide(_ r: Int, _ c: Int) {
        let cell = screen[r][c]
        if cell.width == 2 && c + 1 < cols { screen[r][c + 1] = Cell() }
        if cell.width == 0 && c > 0 { screen[r][c - 1] = Cell() }
    }

    // MARK: - 行の操作

    func blankLine() -> [Cell] {
        var bgOnly = CellStyle()
        bgOnly.bg = style.bg
        return Array(repeating: Cell(ch: " ", width: 1, style: bgOnly), count: cols)
    }

    func linefeed() {
        pendingWrap = false
        if cursorRow == scrollBottom { scrollUp(1) }
        else if cursorRow < rows - 1 { cursorRow += 1 }
    }

    func reverseIndex() {
        pendingWrap = false
        if cursorRow == scrollTop { scrollDown(1) }
        else if cursorRow > 0 { cursorRow -= 1 }
    }

    func scrollUp(_ n: Int) {
        for _ in 0..<max(1, n) {
            let line = screen.remove(at: scrollTop)
            if scrollTop == 0 && !usingAltScreen {
                scrollback.append(line)
                if scrollback.count > maxScrollback { scrollback.removeFirst(); droppedScrollback += 1 }
            }
            screen.insert(blankLine(), at: scrollBottom)
        }
    }

    func scrollDown(_ n: Int) {
        for _ in 0..<max(1, n) {
            screen.remove(at: scrollBottom)
            screen.insert(blankLine(), at: scrollTop)
        }
    }

    func saveCursor() { saved = (cursorRow, cursorCol, style) }

    func restoreCursor() {
        if let s = saved { cursorRow = min(s.row, rows - 1); cursorCol = min(s.col, cols - 1); style = s.style }
        pendingWrap = false
    }

    public func reset() {
        screen = Array(repeating: Array(repeating: Cell(), count: cols), count: rows)
        mainScreen = nil
        cursorRow = 0; cursorCol = 0; pendingWrap = false
        scrollTop = 0; scrollBottom = rows - 1
        style = CellStyle(); saved = nil
        appCursorKeys = false; bracketedPaste = false; mouseTracking = 0; sgrMouse = false; alternateScroll = false; cursorVisible = true; autowrap = true; insertMode = false
    }

    // MARK: - CSI

    func p(_ i: Int, _ d: Int = 1) -> Int {
        guard i < params.count, params[i] >= 0 else { return d }
        return params[i] == 0 && d == 1 ? 1 : params[i]
    }

    func p0(_ i: Int) -> Int { i < params.count && params[i] >= 0 ? params[i] : 0 }

    func moveTo(_ r: Int, _ c: Int) {
        cursorRow = max(0, min(rows - 1, r))
        cursorCol = max(0, min(cols - 1, c))
        pendingWrap = false
    }

    func csi(_ f: UInt8) {
        if privateMarker == 0x3F { privateCSI(f); return }        // ?
        if privateMarker != 0 || intermediate != 0 {
            if privateMarker == 0x3E && f == 0x63 { respond?(Array("\u{1B}[>0;10;1c".utf8)) }   // 二次 DA
            return
        }
        switch f {
        case 0x40:                                                    // @ ICH
            let n = min(p(0), cols - cursorCol)
            screen[cursorRow].insert(contentsOf: Array(repeating: Cell(), count: n), at: cursorCol)
            screen[cursorRow].removeLast(n)
        case 0x41: moveTo(cursorRow - p(0), cursorCol)                // A CUU
        case 0x42, 0x65: moveTo(cursorRow + p(0), cursorCol)          // B CUD, e VPR
        case 0x43, 0x61: moveTo(cursorRow, cursorCol + p(0))          // C CUF, a HPR
        case 0x44: moveTo(cursorRow, cursorCol - p(0))                // D CUB
        case 0x45: moveTo(cursorRow + p(0), 0)                        // E CNL
        case 0x46: moveTo(cursorRow - p(0), 0)                        // F CPL
        case 0x47, 0x60: moveTo(cursorRow, p(0) - 1)                  // G CHA, ` HPA
        case 0x48, 0x66: moveTo(p(0) - 1, p(1) - 1)                   // H CUP, f HVP
        case 0x4A: eraseDisplay(p0(0))                                // J ED
        case 0x4B: eraseLine(p0(0))                                   // K EL
        case 0x4C:                                                    // L IL
            if (scrollTop...scrollBottom).contains(cursorRow) {
                for _ in 0..<min(p(0), scrollBottom - cursorRow + 1) {
                    screen.remove(at: scrollBottom); screen.insert(blankLine(), at: cursorRow)
                }
            }
        case 0x4D:                                                    // M DL
            if (scrollTop...scrollBottom).contains(cursorRow) {
                for _ in 0..<min(p(0), scrollBottom - cursorRow + 1) {
                    screen.remove(at: cursorRow); screen.insert(blankLine(), at: scrollBottom)
                }
            }
        case 0x50:                                                    // P DCH
            let n = min(p(0), cols - cursorCol)
            screen[cursorRow].removeSubrange(cursorCol..<(cursorCol + n))
            screen[cursorRow].append(contentsOf: Array(repeating: Cell(), count: n))
        case 0x53: scrollUp(p(0))                                     // S SU
        case 0x54: scrollDown(p(0))                                   // T SD
        case 0x58:                                                    // X ECH
            for c in cursorCol..<min(cols, cursorCol + p(0)) { screen[cursorRow][c] = blankLine()[0] }
        case 0x64: moveTo(p(0) - 1, cursorCol)                        // d VPA
        case 0x68, 0x6C: if p0(0) == 4 { insertMode = f == 0x68 }     // h l（SM / RM）
        case 0x6D: sgr()                                              // m
        case 0x6E:                                                    // n DSR
            if p0(0) == 5 { respond?(Array("\u{1B}[0n".utf8)) }
            if p0(0) == 6 { respond?(Array("\u{1B}[\(cursorRow + 1);\(cursorCol + 1)R".utf8)) }
        case 0x63: if p0(0) == 0 { respond?(Array("\u{1B}[?62;22c".utf8)) }   // c DA
        case 0x72:                                                    // r DECSTBM
            let t = p(0) - 1, b = (params.count > 1 && params[1] > 0 ? params[1] : rows) - 1
            if t < b && b < rows { scrollTop = t; scrollBottom = b; moveTo(0, 0) }
        case 0x73: saveCursor()                                       // s
        case 0x75: restoreCursor()                                    // u
        default: break                                                // t（窓の操作）など
        }
    }

    func privateCSI(_ f: UInt8) {
        guard f == 0x68 || f == 0x6C else { return }                  // h / l のみ
        let on = f == 0x68
        for m in params where m >= 0 {
            switch m {
            case 1: appCursorKeys = on
            case 7: autowrap = on
            case 25: cursorVisible = on
            case 47, 1047, 1049:
                if on && !usingAltScreen {
                    if m == 1049 { saveCursor() }
                    mainScreen = screen
                    screen = Array(repeating: Array(repeating: Cell(), count: cols), count: rows)
                } else if !on, let main = mainScreen {
                    screen = main
                    mainScreen = nil
                    if m == 1049 { restoreCursor() }
                }
            case 2004: bracketedPaste = on
            case 1000, 1002, 1003: mouseTracking = on ? m : (mouseTracking == m ? 0 : mouseTracking)
            case 1006: sgrMouse = on
            case 1007: alternateScroll = on
            default: break                                            // マウス・同期更新などは無視
            }
        }
    }

    func eraseDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseLine(0)
            for r in (cursorRow + 1)..<rows where r < rows { screen[r] = blankLine() }
        case 1:
            eraseLine(1)
            for r in 0..<cursorRow { screen[r] = blankLine() }
        case 2, 3:
            for r in 0..<rows { screen[r] = blankLine() }
            if mode == 3 { scrollback.removeAll(); scrollbackClears += 1 }
        default: break
        }
    }

    func eraseLine(_ mode: Int) {
        let blank = blankLine()[0]
        switch mode {
        case 0: for c in cursorCol..<cols { screen[cursorRow][c] = blank }
        case 1: for c in 0...min(cursorCol, cols - 1) { screen[cursorRow][c] = blank }
        case 2: screen[cursorRow] = blankLine()
        default: break
        }
        pendingWrap = false
    }

    func sgr() {
        var i = 0
        while i < params.count {
            let v = params[i] < 0 ? 0 : params[i]
            switch v {
            case 0: style = CellStyle()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 9: style.strike = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 29: style.strike = false
            case 30...37: style.fg = .indexed(UInt8(v - 30))
            case 39: style.fg = .default
            case 40...47: style.bg = .indexed(UInt8(v - 40))
            case 49: style.bg = .default
            case 90...97: style.fg = .indexed(UInt8(v - 90 + 8))
            case 100...107: style.bg = .indexed(UInt8(v - 100 + 8))
            case 38, 48:
                var color: TermColor?
                if i + 1 < params.count && params[i + 1] == 5, i + 2 < params.count {
                    color = .indexed(UInt8(clamping: max(0, params[i + 2]))); i += 2
                } else if i + 1 < params.count && params[i + 1] == 2, i + 4 < params.count {
                    // 38;2;r;g;b（38:2::r:g:b の色空間の空欄は -1 として来る）
                    var j = i + 2
                    if params.count > i + 5 && params[j] == -1 { j += 1 }
                    if j + 2 < params.count {
                        color = .rgb(UInt8(clamping: max(0, params[j])), UInt8(clamping: max(0, params[j + 1])),
                                     UInt8(clamping: max(0, params[j + 2])))
                        i = j + 2
                    } else { i = params.count }
                }
                if let color { if v == 38 { style.fg = color } else { style.bg = color } }
            default: break
            }
            i += 1
        }
    }

    // MARK: - 大きさ

    public func resize(rows newRows: Int, cols newCols: Int) {
        let nr = max(1, newRows), nc = max(1, newCols)
        if nr == rows && nc == cols { return }
        func fit(_ l: [Cell]) -> [Cell] {
            l.count >= nc ? Array(l.prefix(nc)) : l + Array(repeating: Cell(), count: nc - l.count)
        }
        screen = screen.map(fit)
        mainScreen = mainScreen?.map(fit)
        scrollback = scrollback.map { $0.count > nc ? Array($0.prefix(nc)) : $0 }
        if nr < rows {
            // 下が空いていれば下から削る。足りなければ上の行を履歴へ送る（カーソルを見える所に保つ）
            var remove = rows - nr
            while remove > 0 && screen.count - 1 > cursorRow && isBlank(screen.last!) {
                screen.removeLast(); remove -= 1
            }
            if remove > 0 {
                let top = screen.prefix(remove)
                if !usingAltScreen { scrollback.append(contentsOf: top) }
                screen.removeFirst(remove)
                cursorRow -= remove
            }
            if let m = mainScreen {
                if m.count > nr {
                    scrollback.append(contentsOf: m.prefix(m.count - nr))
                }
                mainScreen = Array(m.suffix(nr))
            }
        } else if nr > rows {
            screen += Array(repeating: Array(repeating: Cell(), count: nc), count: nr - rows)
            if let m = mainScreen { mainScreen = m + Array(repeating: Array(repeating: Cell(), count: nc), count: nr - rows) }
        }
        rows = nr; cols = nc
        scrollTop = 0; scrollBottom = rows - 1
        cursorRow = max(0, min(rows - 1, cursorRow))
        cursorCol = max(0, min(cols - 1, cursorCol))
        pendingWrap = false
    }

    func isBlank(_ l: [Cell]) -> Bool { l.allSatisfy { $0.ch == " " && $0.style == .plain } }

    // MARK: - 読み出し（写し・検査用）

    /// 1 行を文字列にする。末尾の空白は落とす（minCols までは残す）。col → 文字位置の対応も返す
    static func text(of line: [Cell], minCols: Int = 0) -> (text: String, styles: [CellStyle], colToChar: [Int]) {
        var lastUsed = -1
        for (i, c) in line.enumerated() where c.ch != " " || c.style.bg != .default || c.style.inverse || c.style.underline {
            lastUsed = i
        }
        let upto = max(lastUsed + 1, min(minCols, line.count))
        var s = ""
        var styles: [CellStyle] = []
        var map: [Int] = []
        var n = 0
        var lastChar: Character?
        for i in 0..<upto {
            let c = line[i]
            if c.width == 0 {
                map.append(max(0, n - 1))
                continue
            }
            if let prev = lastChar, (String(prev) + String(c.ch)).count == 1 {
                // 2 セル以上が 1 つの書記素に結合した（国旗・ZWJ 絵文字など・S-59）
                s.append(c.ch)
                lastChar = s.last
                map.append(max(0, n - 1))
            } else {
                map.append(n)
                s.append(c.ch)
                lastChar = c.ch
                styles.append(c.style)
                n += 1
            }
        }
        map.append(n)
        return (s, styles, map)
    }

    /// 画面の各行の文字列（検査用）
    public var screenLines: [String] { screen.map { TerminalEmulator.text(of: $0).text } }
    public var scrollbackLines: [String] { scrollback.map { TerminalEmulator.text(of: $0).text } }
    public var scrollbackCount: Int { scrollback.count }
}

// MARK: - マウス（端末の中のアプリが DECSET 1000/1002/1003 で求めたときだけ送る）

public enum TerminalMouseEvent: String {
    case press, release, drag, move, wheelUp = "wheel-up", wheelDown = "wheel-down"
}

extension TerminalEmulator {
    /// マウスの事象を、アプリへ送るバイト列にする（送らない事象なら nil）。col・row は 0 始まり
    public func mouseBytes(_ ev: TerminalMouseEvent, button: Int, col: Int, row: Int,
                           shift: Bool = false, meta: Bool = false, control: Bool = false) -> [UInt8]? {
        guard mouseTracking != 0 else { return nil }
        if ev == .drag && mouseTracking < 1002 { return nil }
        if ev == .move && mouseTracking < 1003 { return nil }
        var b: Int
        switch ev {
        case .press, .release: b = max(0, min(2, button))
        case .drag: b = max(0, min(2, button)) + 32
        case .move: b = 3 + 32
        case .wheelUp: b = 64
        case .wheelDown: b = 65
        }
        if shift { b += 4 }
        if meta { b += 8 }
        if control { b += 16 }
        let x = max(0, min(cols - 1, col)) + 1, y = max(0, min(rows - 1, row)) + 1
        if sgrMouse {
            return Array("\u{1B}[<\(b);\(x);\(y)\(ev == .release ? "m" : "M")".utf8)
        }
        // 古い形（X10）: 離したときは 3。座標は 223 まで
        if ev == .release { b = 3 + (b & ~3) }
        guard x < 224, y < 224 else { return nil }
        return [0x1B, 0x5B, 0x4D, UInt8(32 + b), UInt8(32 + x), UInt8(32 + y)]
    }
}
