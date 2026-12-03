import Foundation

/// バッファ内の位置を指し、編集に追従する目印（Emacs の marker）。
public final class Marker {
    public var position: Int
    /// true なら、ちょうどこの位置への挿入で後ろへ押される（insertion-type）
    public var advancesOnInsert: Bool
    public init(_ position: Int, advancesOnInsert: Bool = false) {
        self.position = position
        self.advancesOnInsert = advancesOnInsert
    }
}

private final class WeakMarker {
    weak var marker: Marker?
    init(_ m: Marker) { marker = m }
}

/// 取り消しの記録の 1 件
enum UndoRecord {
    case inserted(at: Int, text: String)
    case deleted(at: Int, text: String)
    case boundary
}

/// テキストを保持するバッファ。位置は書記素（Character）単位。
/// 骨格段階では [Character] で持つ。性能はインタフェースを保ったまま後で差し替える。
public final class Buffer {
    public var name: String
    public var fileURL: URL?
    /// 開いた・保存した・読み直した時点のファイルの最終更新時刻（外変更の検知用・S-37）
    public internal(set) var visitedModTime: Date?
    /// supersession-threat で y を答えて確認済みのディスク時刻
    public internal(set) var confirmedDiskModTime: Date?
    /// カレントディレクトリ（Emacs の default-directory）。絶対パス・末尾の / なし。
    /// 相対パスの解決・C-x C-f の初期値・端末を開く場所に使う。M-x cd で変える
    public var defaultDirectory: String = Buffer.initialDirectory

    /// 起動したときのディレクトリ（Finder から起動したときなど "/" ならホーム）。
    /// 起動の口がディレクトリを渡したら（--cwd）、起動の最初にそれで置き換える
    public static var initialDirectory: String = {
        let cwd = FileManager.default.currentDirectoryPath
        return cwd == "/" ? FileManager.default.homeDirectoryForCurrentUser.path : cwd
    }()
    public var modified = false {
        didSet {
            if !modified { savedEditCount = undoEditCount }
        }
    }
    public var mark: Marker?
    /// マークの履歴（Emacs の mark-ring・最大 16。concepts §4.2・S-88）
    public var markRing: [Marker] = []
    public var markActive = false
    /// 取り消しで変更の印を下ろすための編集回数と保存時点の回数（S-90 項目 1）
    private var undoEditCount = 0
    private var savedEditCount: Int? = 0

    /// 既存の mark を markRing の先頭に積んでから pos にマークを置く（Emacs の push-mark）
    public func pushMark(_ pos: Int) {
        if let m = mark {
            markRing.insert(m, at: 0)
            if markRing.count > 16 { markRing.removeLast() }
        }
        mark = makeMarker(pos)
    }
    /// 編集コマンドを受け付けない（端末のバッファなど）
    public var readOnly = false
    /// 利用者が read-only-mode（C-x C-q）で読み取り専用にした。モードを変えても外さない
    public internal(set) var readOnlyByUser = false
    /// バッファごとの設定値（モードを変えると消える。Emacs の buffer-local variables）
    public internal(set) var localOptions: [String: Value] = [:]
    /// メジャーモードの名前とマイナーモード（AD-5 の界面 2）
    public internal(set) var majorMode = "fundamental-mode"
    public internal(set) var minorModes: [String] = []
    /// ファイルの文字コードと改行（バッファの中は LF）
    public var coding = FileCoding()
    /// 読むときに明示した文字コード（revert-buffer-with-coding-system で指定したもの）。revert-buffer はこれで読み、nil なら判定し直す
    /// （Emacs の buffer-file-coding-system-explicit の car と同じ。2026-11-29）
    public internal(set) var readCodingExplicit: TextEncoding?
    /// 保存の側で明示した文字コード・改行（set-buffer-file-coding-system で指定したもの）。revert-buffer で判定した値に上書きさせず、
    /// 読み直した後もこれで保存する（Emacs の buffer-file-coding-system-explicit の cdr と同じ。2026-11-30 に直した）
    public internal(set) var writeCodingExplicit: FileCoding?
    /// 一覧のバッファの行（0 始まり）が指すもの（*Buffer List* の行 → バッファ名）
    public internal(set) var lineItems: [Int: String] = [:]
    /// *Occur* の各行が指す元の場所
    var occurLocations: [Int: OccurLocation] = [:]
    /// hi-lock の強調規則（highlight-regexp・highlight-lines-matching-regexp）
    public internal(set) var hiLockRules: [HiLockRule] = []
    /// モードラインのモード名の後ろに足す文字（Dired の " by date" など）
    public internal(set) var majorModeLighterSuffix = ""
    /// 見た目を自分で付けるバッファ（*Customize* など。色付けの処理は触れない）
    public internal(set) var ownsStyles = false
    /// g（revert-buffer）で読み直す方法（Dired・*compilation*・*Customize* など。nil ならファイルから）
    public internal(set) var revertHandler: ((Editor) throws -> Void)?
    /// このバッファで動いている端末（AD-4）
    public internal(set) var terminal: TerminalSession?
    /// 表示されていないときのポイント（Emacs の buffer の point）
    public let point = Marker(0)

    public private(set) var chars: [Character] = []
    /// 文字ごとの見た目（StyleTable の番号。0 は既定）。一度も色を付けていなければ空（text properties）
    public private(set) var styles: [UInt32] = []
    public var hasStyles: Bool { !styles.isEmpty }
    private var lineStartsCache: [Int]?
    /// 色付け（段 3）: 色の付いている行の数・各行の頭の状態・いちばん前の変更位置・色付けしたモード
    public internal(set) var fontValidLines = 0
    var fontStates: [UInt8] = [0]
    var fontChangedFrom: Int?
    var fontMode: String?
    /// 表の置き方の覚え（行 → 置き方。中身かモードが変わったら捨てる）
    var tableCache: [Int: TableLine?] = [:]
    var tableCacheTick = -1
    var tableCacheMode = ""
    /// 中身が変わるたびに増える（プレビューの追従などに使う）
    public private(set) var changeTick = 0
    private var markers: [WeakMarker] = []
    var undoList: [UndoRecord] = []
    var undoEnabled = true
    /// 読み取り専用の見張り（2026-11-29）。コマンドの実行の間（execute が armReadOnlyGuard で立てる）に、
    /// 読み取り専用のバッファを insert・delete で書き換えたら、最初の書き換えの直前の状態を控える。
    /// execute はコマンドの後でこれを見て、書き換えを元に戻して「Buffer is read-only」の誤りにする。
    /// 表示のために書き換える正当な経路（Dired の印・*compilation* の追記など）は withInhibitReadOnly で包むか、
    /// readOnly を一時的に外す。setText（中身の作り直し）は見張らない
    var readOnlyGuardDepth = 0
    /// 正当な書き換えの間（Emacs の inhibit-read-only）
    var inhibitReadOnlyDepth = 0
    var readOnlySnapshot: ReadOnlySnapshot?

    public init(name: String, text: String = "") {
        self.name = name
        self.chars = Array(text)
        track(point)
    }

    public var count: Int { chars.count }
    public var string: String { String(chars) }

    public func text(_ range: Range<Int>) -> String {
        let r = clamp(range)
        return String(chars[r])
    }

    public func char(at pos: Int) -> Character? {
        (pos >= 0 && pos < chars.count) ? chars[pos] : nil
    }

    func clamp(_ r: Range<Int>) -> Range<Int> {
        let lo = max(0, min(r.lowerBound, chars.count))
        let hi = max(lo, min(r.upperBound, chars.count))
        return lo..<hi
    }

    public func clamp(_ pos: Int) -> Int { max(0, min(pos, chars.count)) }

    // MARK: - 目印

    public func makeMarker(_ pos: Int, advancesOnInsert: Bool = false) -> Marker {
        let m = Marker(clamp(pos), advancesOnInsert: advancesOnInsert)
        track(m)
        return m
    }

    public func track(_ m: Marker) {
        markers.removeAll { $0.marker == nil }
        markers.append(WeakMarker(m))
    }

    // MARK: - 編集

    /// pos に s を挿入する。挿入した文字数を返す。
    @discardableResult
    public func insert(_ s: String, at pos: Int) -> Int { insert(s, at: pos, styles: nil) }

    /// 見た目つきで挿入する（styles は文字ごと。nil なら既定）
    @discardableResult
    public func insert(_ s: String, at pos: Int, styles st: [UInt32]?) -> Int {
        let p = clamp(pos)
        let new = Array(s)
        guard !new.isEmpty else { return 0 }
        noteWrite()
        chars.insert(contentsOf: new, at: p)
        if let st, st.contains(where: { $0 != 0 }) || hasStyles {
            if styles.isEmpty { styles = Array(repeating: 0, count: chars.count - new.count) }
            let fitted = st.count == new.count ? st : Array((st + Array(repeating: 0, count: new.count)).prefix(new.count))
            styles.insert(contentsOf: fitted, at: p)
        } else if hasStyles {
            styles.insert(contentsOf: Array(repeating: 0, count: new.count), at: p)
        }
        lineStartsCache = nil
        modified = true
        changeTick += 1
        fontChangedFrom = min(fontChangedFrom ?? p, p)
        for w in markers {
            guard let m = w.marker else { continue }
            if m.position > p || (m.position == p && m.advancesOnInsert) {
                m.position += new.count
            }
        }
        if undoEnabled {
            if let s = savedEditCount, undoEditCount < s { savedEditCount = nil }
            undoList.append(.inserted(at: p, text: s))
            undoEditCount += 1
        }
        return new.count
    }

    /// range を削除し、削除した文字列を返す。
    @discardableResult
    public func delete(_ range: Range<Int>) -> String {
        let r = clamp(range)
        guard !r.isEmpty else { return "" }
        noteWrite()
        let removed = String(chars[r])
        chars.removeSubrange(r)
        if hasStyles { styles.removeSubrange(r) }
        lineStartsCache = nil
        modified = true
        changeTick += 1
        fontChangedFrom = min(fontChangedFrom ?? r.lowerBound, r.lowerBound)
        for w in markers {
            guard let m = w.marker else { continue }
            if m.position >= r.upperBound {
                m.position -= r.count
            } else if m.position > r.lowerBound {
                m.position = r.lowerBound
            }
        }
        if undoEnabled {
            if let s = savedEditCount, undoEditCount < s { savedEditCount = nil }
            undoList.append(.deleted(at: r.lowerBound, text: removed))
            undoEditCount += 1
        }
        return removed
    }

    /// 中身をすべて置き換える（取り消しの記録は捨てる）
    public func setText(_ s: String) {
        chars = Array(s)
        styles = []
        lineStartsCache = nil
        changeTick += 1
        fontChangedFrom = 0
        undoList.removeAll()
        undoEditCount = 0
        savedEditCount = modified ? nil : 0
        for w in markers { w.marker?.position = 0 }
    }

    // MARK: - 読み取り専用の見張り

    struct ReadOnlySnapshot {
        let chars: [Character]
        let styles: [UInt32]
        let undoList: [UndoRecord]
        let modified: Bool
        let markers: [(Marker, Int)]
    }

    /// 書き換えの直前に呼ぶ。見張りの中で読み取り専用を破る最初の書き換えなら、元の状態を控える
    private func noteWrite() {
        guard readOnly, readOnlyGuardDepth > 0, inhibitReadOnlyDepth == 0, terminal == nil, readOnlySnapshot == nil else { return }
        // 配列は書き換えるまで写されない（copy-on-write）ので、控えは安い
        readOnlySnapshot = ReadOnlySnapshot(chars: chars, styles: styles, undoList: undoList, modified: modified,
                                            markers: markers.compactMap { w in w.marker.map { ($0, $0.position) } })
    }

    /// 読み取り専用でも書き換えてよい間（表示のための書き換え。Emacs の inhibit-read-only）
    @discardableResult
    public func withInhibitReadOnly<T>(_ f: () throws -> T) rethrows -> T {
        inhibitReadOnlyDepth += 1
        defer { inhibitReadOnlyDepth -= 1 }
        return try f()
    }

    /// 控えた状態へ戻す（読み取り専用を破った書き換えを無かったことにする）
    func restoreReadOnlySnapshot() {
        guard let s = readOnlySnapshot else { return }
        readOnlySnapshot = nil
        chars = s.chars
        styles = s.styles
        undoList = s.undoList
        modified = s.modified
        lineStartsCache = nil
        changeTick += 1
        fontChangedFrom = 0
        for (m, p) in s.markers { m.position = p }
        for w in markers { if let m = w.marker { m.position = clamp(m.position) } }
    }

    // MARK: - 見た目（色付け）

    /// 文字の見た目を書き換える（変更の印・取り消し・目印には触れない）
    public func setStyles(_ ids: [UInt32], at pos: Int) {
        guard !ids.isEmpty, pos >= 0, pos + ids.count <= chars.count else { return }
        if styles.isEmpty {
            if !ids.contains(where: { $0 != 0 }) { return }
            styles = Array(repeating: 0, count: chars.count)
        }
        styles.replaceSubrange(pos..<(pos + ids.count), with: ids)
    }

    /// 見た目をすべて消す
    public func clearStyles() { styles = [] }

    // MARK: - 取り消し

    public func undoBoundary() {
        if let last = undoList.last, case .boundary = last { return }
        if undoList.isEmpty { return }
        undoList.append(.boundary)
    }

    /// 直近の 1 コマンド分を取り消す。取り消した後のポイント候補を返す。
    public func undoOnce() -> Int? {
        while let last = undoList.last, case .boundary = last { undoList.removeLast() }
        guard !undoList.isEmpty else { return nil }
        undoEnabled = false
        defer { undoEnabled = true }
        var pos: Int?
        while let rec = undoList.popLast() {
            switch rec {
            case .boundary:
                if let s = savedEditCount, undoEditCount == s { modified = false }
                return pos
            case let .inserted(at, text):
                delete(at..<(at + text.count))
                undoEditCount -= 1
                pos = at
            case let .deleted(at, text):
                insert(text, at: at)
                undoEditCount -= 1
                pos = at + text.count
            }
        }
        if let s = savedEditCount, undoEditCount == s { modified = false }
        return pos
    }

    // MARK: - 行

    private var lineStarts: [Int] {
        if let c = lineStartsCache { return c }
        var starts = [0]
        for (i, ch) in chars.enumerated() where ch == "\n" || ch == "\r\n" {
            starts.append(i + 1)
        }
        lineStartsCache = starts
        return starts
    }

    public var lineCount: Int { lineStarts.count }

    /// pos を含む行の番号（0 始まり）
    public func line(of pos: Int) -> Int {
        let starts = lineStarts
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= pos { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    public func lineStart(_ line: Int) -> Int {
        let starts = lineStarts
        return starts[max(0, min(line, starts.count - 1))]
    }

    /// 行末（改行文字の手前）
    public func lineEnd(_ line: Int) -> Int {
        let starts = lineStarts
        let l = max(0, min(line, starts.count - 1))
        return l + 1 < starts.count ? starts[l + 1] - 1 : chars.count
    }

    public func lineText(_ line: Int) -> String {
        text(lineStart(line)..<lineEnd(line))
    }

    public func column(of pos: Int) -> Int { pos - lineStart(line(of: pos)) }
}

extension Buffer {
    /// ファイルを結び付け、カレントディレクトリをファイルのあるディレクトリにする
    public func setFile(_ url: URL) {
        if fileURL != url {
            visitedModTime = nil
            confirmedDiskModTime = nil
        }
        fileURL = url
        defaultDirectory = url.deletingLastPathComponent().path
    }
}

extension String {
    var trimmingSlash: String {
        var s = self
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
