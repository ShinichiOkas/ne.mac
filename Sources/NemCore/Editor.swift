import Foundation

/// コマンドの中で起きた利用者向けの誤り（"Beginning of buffer" など）
public struct EditorError: Error, CustomStringConvertible {
    public let message: String
    public init(_ m: String) { message = m }
    /// "\(error)" で利用者に見せても、型の名前を出さずに文言だけになる
    public var description: String { message }
}

/// エディタ全体の状態（Emacs の frame ＋ グローバル状態）。表示側に依存しない。
public final class Editor {
    public private(set) var buffers: [Buffer] = []
    /// フレーム（macOS の窓）。窓の並びと選んでいる窓はいまのフレームのもの（C-x 5）
    private var nextFrameID = 1
    func allocateFrameID() -> Int { defer { nextFrameID += 1 }; return nextFrameID }
    public internal(set) var frames: [Frame] = []
    public internal(set) var currentFrame: Frame
    /// コマンド本体に入ったときの通知（台本カバレッジ計測用）
    public var onCommandEntered: ((String) -> Void)?
    public internal(set) var layout: Layout {
        get { currentFrame.layout }
        set { currentFrame.layout = newValue }
    }
    public internal(set) var selectedWindow: Window {
        get { currentFrame.selectedWindow }
        set { currentFrame.selectedWindow = newValue }
    }
    /// ミニバッファを開いたフレーム
    public internal(set) var minibufferFrame: Frame?
    /// フレームを作った・閉じた・前に出す（表示側が macOS の窓を開く・閉じる・前へ）
    public var frameCreated: ((Frame) -> Void)?
    public var frameDeleted: ((Frame) -> Void)?
    public var frameRaised: ((Frame) -> Void)?
    /// プレビューの窓を開く（表示側。preview-buffer）
    public var previewHandler: ((Buffer) -> Void)?
    /// OS の入力ソース操作（表示側が TIS へつなぐ。toggle-input-method 系）
    public var inputMethodList: (() -> [String])?
    public var inputMethodCurrent: (() -> String?)?
    public var inputMethodSelect: ((String?) -> String?)?
    /// isearch の履歴（文字列・正規表現それぞれ最大 16）
    var searchRing: [String] = []
    var regexpSearchRing: [String] = []
    /// C-q の引用読み取り（8 進の連続読み取り）
    var isearchQuoteState: ISearchQuoteState? = nil
    /// C-g のときに呼ぶ（走っている AI を止めるなど）
    public var keyboardQuitHandler: (() -> Void)?
    /// JS のファイルを読み込む（拡張言語が与える。誤りの文言を返す。load-file）
    public var loadFileHandler: ((String) -> String?)?
    /// JS の nem.generate（LLM を 1 回呼ぶ）。request の JSON の文字列と完了（ok・応答か誤りの JSON の文字列。main で呼ぶ）。
    /// 検査に当たれば EditorError を投げる。NemAssist が与える（無ければ未実装）
    public var generateStart: ((String, @escaping (Bool, String) -> Void) throws -> Void)?
    /// 走っている nem.generate を取り消す（nil で全部）。取り消した件数を返す
    public var generateCancel: ((String?) -> Int)?
    /// AI の組（M-x ai の指示とツール。JS の nem.defineAIPreset で定義）
    public internal(set) var aiPresets: [String: AIPreset] = [:]

    // ミニバッファ
    public let minibufferBuffer = Buffer(name: " *Minibuf*")
    public let minibufferWindow: Window
    public internal(set) var minibufferPrompt: String?
    /// 入力を伏せ字で表示する（API キーなど）
    public internal(set) var minibufferSecret = false
    var minibufferCallback: ((String) -> Void)?
    var minibufferOnCancel: (() -> Void)?
    public internal(set) var minibufferReturnWindow: Window?
    public var minibufferActive: Bool { minibufferPrompt != nil }
    /// ミニバッファの補完の表（nil なら補完なし）
    public internal(set) var minibufferCompletion: CompletionTable?
    /// 入力の後ろに一時的に出す文言（" [No match]" など。次の入力で消える）
    public internal(set) var minibufferNote = ""
    var completionsShown = false
    /// ミニバッファの履歴（名前ごと）
    var minibufferHistories: [String: [String]] = [:]
    /// いまのミニバッファが使う履歴の名前（nil なら履歴なし: 伏せ字の入力など）
    public internal(set) var minibufferHistoryName: String?
    var minibufferHistoryIndex: Int?
    var minibufferHistoryStash = ""
    /// 前置きキー（ESC・C-x など）や前置引数の途中か。表示側はこの間 IME を通さずにキーを受ける
    public var keySequencePending: Bool { !pendingKeys.isEmpty }
    /// 英字だけを打つ入力の最中か（M-x・y-or-n-p・yes-or-no-p・supersession-threat）。表示側は入力ソースを英字に切り替える
    public var wantsASCIIInput: Bool {
        if let st = keyStates.last, st.wantsASCIIInput { return true }
        return minibufferActive && selectedWindow === minibufferWindow && ((minibufferCompletion?.asciiOnly ?? false) || minibufferIsYesOrNo)
    }
    var minibufferIsYesOrNo = false
    /// AD-1 キー状態のスタック（最上位が有効）
    public internal(set) var keyStates: [KeyState] = []
    /// 直近のコマンドを呼んだキー列（kmacro-repeat の <repeat-key> 用）
    var lastCommandKeys: [String] = []
    /// 直前に消費した前置引数の生の形（isearch-yank-pop-only 等の C-u 1 回判定用）
    var lastConsumedPrefixState: PrefixState? = nil
    /// 連続入力の結合カウント（20 文字で取り消し境界。S-90 項目 4）
    var amalgamateCount = 0
    /// *Messages* の直前の文言と繰り返し回数（[N times] 用。S-88）
    var lastLoggedMessage: (text: String, count: Int)? = nil
    var completionsRestore: CompletionsRestore?

    /// エコー領域の文言
    public internal(set) var echo: String = ""

    public let globalMap = Keymap()
    public let minibufferMap = Keymap()
    /// 端末のバッファで、全体の割り当てより先に引く割り当て（C-c C-j など）
    public let terminalMap = Keymap()
    /// 名前付きキーマップの登録簿（global・minibuffer・terminal・isearch・query-replace など。AD-1・S-92）
    public internal(set) var namedKeymaps: [String: Keymap] = [:]
    /// built-in の faces.js を評価中か（true の間の setFace は既定 Faces.builtin にも入る）
    public var definingBuiltinFaces = false
    /// faces.js の読み込みが終わったか（custom.json の @faces を当てるタイミングに使う）
    public internal(set) var facesLoaded = false
    /// faces.js より前に custom.json から読んだ @faces
    var pendingCustomFaces: [String: CellStyle] = [:]
    /// キーマップを名前で引く（名前付き登録簿 → メジャーモードのキーマップ）
    public func findKeymap(_ name: String) -> Keymap? {
        namedKeymaps[name] ?? majorModes[name]?.keymap
    }
    /// キーマップを作り、割り当てを足す（nem.defineKeymap。js-api §3.2・S-92・S-95）。command が nil は下位へ譲る印（null）
    public func defineKeymap(name: String, parent: String?, keys: [(String, String?)], source: String? = nil) throws {
        guard !name.isEmpty else { throw EditorError("defineKeymap: name が要ります") }
        if let m = majorModes[name] {
            if parent != nil {
                throw EditorError("defineKeymap: モード \(name) には parent を付けられません（モードの親を使います）")
            }
            for (k, c) in keys {
                if let c { m.keymap.bind(k, c, source: source) } else { m.keymap.bindPassThrough(k) }
            }
            return
        }
        let map = namedKeymaps[name] ?? Keymap()
        if let pName = parent {
            guard pName != name else { throw EditorError("defineKeymap: parent に自分自身は指定できません: \(name)") }
            guard let pMap = namedKeymaps[pName] else {
                throw EditorError("defineKeymap: 親のキーマップがありません: \(pName)")
            }
            // 循環チェック
            var cur: Keymap? = pMap
            while let c = cur {
                if c === map { throw EditorError("defineKeymap: 親のキーマップが輪になります: \(name) -> \(pName)") }
                cur = c.parent
            }
            map.parent = pMap
        }
        namedKeymaps[name] = map
        for (k, c) in keys {
            if let c { map.bind(k, c, source: source) } else { map.bindPassThrough(k) }
        }
    }
    /// キーを割り当てる（nem.bindKey。js-api §3.2・S-92・S-95）
    public func bindKey(sequence: String, command: String, keymap: String? = nil, when: String? = nil, source: String? = nil) throws {
        let kmName = keymap ?? "global"
        guard let map = findKeymap(kmName) else {
            throw EditorError("bindKey: キーマップ \(kmName) がありません（nem.defineKeymap で作る）")
        }
        if let w = when, w != "prefix-not-integer" {
            throw EditorError("bindKey: when は prefix-not-integer だけです: \(w)")
        }
        map.bind(sequence, command, when: when, source: source)
    }
    public internal(set) var commands: [String: Command] = [:]
    /// 設定項目の登録簿と全体の値（AD-5 の界面 1）
    public internal(set) var options: [String: Option] = [:]
    var globalOptions: [String: Value] = [:]
    /// custom.json に保存してある値（customize の「保存済み」の判定）
    var savedOptions: [String: Value] = [:]
    /// 宣言の時点で型が合わずに捨てた値（"名前（値 は 型 ではない）"）。起動の終わりにまとめて知らせる
    public internal(set) var droppedOptionValues: [String] = []
    var savedFaces: [String: CellStyle] = [:]
    /// モードの登録簿（AD-5 の界面 2）
    public internal(set) var majorModes: [String: MajorMode] = [:]
    public internal(set) var minorModes: [String: MinorMode] = [:]
    /// ファイル名 → モード（auto-mode-alist）
    var autoModes: [(pattern: NSRegularExpression, mode: String)] = []
    /// ファイル名からモードを選ぶ規則（登録順。後のものが先に効く）
    /// 操作一覧（<f1> t）の中身（survival-card.js が宣言する）
    public var survivalCard = SurvivalCard()
    /// 出力の行を読む設定（compilation-error-regexp・grep-result-regexp）を正規表現にしたもの（文字列が変わったら作り直す）
    var outputLineCache: [String: (pattern: String, regex: NSRegularExpression?)] = [:]
    public var autoModeRules: [(pattern: String, mode: String)] { autoModes.map { ($0.pattern.pattern, $0.mode) } }
    /// 登録済みのフックの名前と、付いている関数の id
    public var hookTable: [String: [String]] { hooks.mapValues { $0.map(\.id) } }
    var hooks: [String: [(id: String, run: (Editor, Buffer) throws -> Void)]] = [:]
    /// 全体で入っているマイナーモード
    public internal(set) var globalMinorModes: [String] = []
    /// 設定項目が変わったとき（表示側がフォントなどを当て直す）
    public var optionChanged: ((String) -> Void)?
    /// customize の書き先（アプリが ~/.nem/custom.json を与える。検証では与えない）
    public var customFile: URL?
    /// 起動のときに読めなかった custom.json（上書きしない。options-modes §1.6・S-30）
    public internal(set) var unreadableCustomFile: URL?
    /// custom.json へ書かない理由（-q の起動。save-options・customize-save がこの文言の誤りになる）
    public var customFileRefusal: String?
    /// 起動時に読んだパッケージの記録（nem.packages()。built-in → user の読んだ順）
    public var packages: [Packages.Entry] = []
    /// 再起動しても残すもの（名前を付けたマクロ・compile のコマンド）の置き場（アプリが ~/.ne を与える。検証では与えない）
    public var stateDirectory: URL?

    var pendingKeys: [String] = []
    /// 直前に受けたキー（digit-argument が数字を知るため）
    public internal(set) var lastKey: String = ""
    var prefixState: PrefixState?
    var recordableDepth = 0
    /// 対話で実行されたコマンド呼び出しを受け取る口（キーボードマクロの記録に使う。AD-2）
    public var invocationObserver: ((Invocation) -> Void)?
    /// キーボードマクロ: 記録中の列・最後のマクロ・名前を付けたマクロ・再生中か・e で繰り返せるか
    var definingMacro: [Invocation]?
    public internal(set) var lastMacro: [Invocation] = []
    var namedMacros: [String: [Invocation]] = [:]
    public func hasNamedMacro(_ name: String) -> Bool { namedMacros[name] != nil }
    var executingMacro = false
    var macroRepeatArmed = false
    public internal(set) var lastCommand: String?
    public internal(set) var thisCommand: String?
    /// いま走っているコマンドが対話（キー・M-x・マクロの再生）で呼ばれたか（Emacs の called-interactively-p）。
    /// 外の口・JS・ツールからの呼び出しでは false。検索がマークを置くか・describe-command が窓を変えるかに使う
    public internal(set) var calledInteractively = false
    /// self-insert-command が挿入する文字列
    var pendingInsert: String = ""

    public internal(set) var killRing: [String] = []
    var lastClipboardRead: String?
    /// 直前の C-y・M-y が貼った範囲と kill ring の番号（M-y が使う）
    var yankRange: Range<Int>?
    var yankIndex = 0
    /// レジスタ（C-x r）
    public internal(set) var registers: [String: RegisterValue] = [:]
    /// 1 文字を待っているとき（レジスタの名前など）
    var charReader: ((String) -> Void)?
    /// キー列を読んでいるとき（<f1> k）
    var keyDescriber: (prompt: String, keys: [String], done: (String, String?) -> Void)?

    public internal(set) var isearch: ISearchState?
    var lastSearch = ""
    var lastRegexpSearch = ""
    /// 置換の対話（M-%）
    public internal(set) var queryReplace: QueryReplaceState?
    var lastQueryReplaceCount = 0
    /// save-buffer の対話確認で上書き承認済み（1 回限り）
    var saveOverwriteConfirmed = false
    /// M-x compile: プロジェクトの種類・プロジェクトごとのコマンド・走っているもの・いまのエラーの行
    public internal(set) var projectTypes: [ProjectType] = []
    var compileCommands: [String: String] = [:]
    /// 走っている compile・grep（バッファの名前ごと）と、C-x ` が見るバッファ
    var compilations: [String: CompilationRun] = [:]
    var errorBufferName = "*compilation*"
    var compilationErrorLine: Int?
    /// M-/ の続き
    var dabbrev: DabbrevState?
    /// Dired のバッファの状態
    var diredStates: [ObjectIdentifier: DiredState] = [:]
    /// *Customize* のバッファの状態
    var customizeStates: [ObjectIdentifier: CustomizeState] = [:]
    /// 強調して見せる一致（isearch・query-replace）
    public var searchHighlight: Range<Int>? { isearch?.match ?? queryReplace?.match }

    // 表示・環境側から差し込む口
    public var quitHandler: (() -> Void)?
    public var beepHandler: (() -> Void)?
    public var clipboardWrite: ((String) -> Void)?
    public var clipboardRead: (() -> String?)?
    /// 拡張言語の式を評価して結果の文字列を返す（M-:）
    public var evalHandler: ((String) -> String)?
    /// 文章を LLM に渡し、応答を返す（M-x llm・M-x siri）。
    /// 第 1 引数は提供元の名前（nil なら利用者が選んだもの。"apple" は端末内モデル）。
    /// 第 3 引数は表示用の提供元名を返す。完了は main スレッドで呼ぶこと。
    public var assistantHandler: ((String?, String, @escaping (Result<String, Error>) -> Void) -> Void)?
    /// 表示用: 提供元の名前（nil なら選ばれているもの）→ "anthropic:claude-opus-5-5" など
    public var assistantLabel: ((String?) -> String)?
    /// 端末の既定の前景色・背景色（表示側が外観から答える）
    public var terminalColors: (() -> (fg: (UInt8, UInt8, UInt8), bg: (UInt8, UInt8, UInt8)))?
    /// 非同期の処理が終わったときに再描画を頼む口
    public var redisplayHandler: (() -> Void)?
    /// OS の共有シートへ送る口（share-region）
    public var shareHandler: ((String) -> Void)?
    /// OS のドラッグで外へ出す口（drag-region）
    public var dragRegionHandler: ((String) -> Void)?
    /// 活性領域の中を左押ししたときのドラッグ保留（mouse-drag-and-drop-region 用）
    var pendingRegionDrag: (window: Window, range: Range<Int>, downPos: Int)?
    /// いま処理中のイベント名（<drag-motion-mouse-1> か <drag-mouse-1> かの区別に使う）
    var lastEventName: String?
    /// auto-revert-buffer-mode 用の監視タイマー
    var autoRevertTimer: Timer?
    /// 実行中の非同期 grep（pattern 付き。S-29）
    var activeAsyncGreps: [AsyncGrepRun] = []
    /// 同期呼び出しの grep（JS / call-command）の完了を主ループで待っている深さ（S-29）
    var waitingForSyncGrep = 0
    /// 長い処理（compile・grep・AI）の完了通知コールバック（タイトル, 本文。S-34）
    public var notificationHandler: ((String, String) -> Void)?

    deinit {
        autoRevertTimer?.invalidate()
        for r in activeAsyncGreps { r.abortOnDeinit() }
    }

    public init() {
        let scratch = Buffer(name: "*scratch*",
                             text: "// nem — macOS ネイティブの Emacs 系エディタ\n// M-x でコマンド、M-: で JavaScript を評価します。\n\n")
        scratch.modified = false
        scratch.undoList.removeAll()
        buffers = [scratch]
        let w = Window(buffer: scratch)
        w.goto(scratch.count)
        let f = Frame(id: 1, window: w)
        nextFrameID = 2
        frames = [f]
        currentFrame = f
        minibufferWindow = Window(buffer: minibufferBuffer, id: 0)
        namedKeymaps = ["global": globalMap, "minibuffer": minibufferMap, "terminal": terminalMap]
        registerBuiltinCommands()
    }

    public var currentBuffer: Buffer { selectedWindow.buffer }
    public var point: Int {
        get { selectedWindow.point.position }
        set { selectedWindow.goto(newValue) }
    }

    // MARK: - バッファ管理

    public func buffer(named name: String) -> Buffer? { buffers.first { $0.name == name } }

    /// 同名があれば <2> などを付けて一意にする
    public func uniqueBufferName(_ base: String) -> String {
        if buffer(named: base) == nil { return base }
        var i = 2
        while buffer(named: "\(base)<\(i)>") != nil { i += 1 }
        return "\(base)<\(i)>"
    }

    @discardableResult
    public func createBuffer(_ name: String, text: String = "") -> Buffer {
        let b = Buffer(name: uniqueBufferName(name), text: text)
        // 新しいバッファは、いま使っているバッファのディレクトリを受け継ぐ
        b.defaultDirectory = workingBuffer.defaultDirectory
        b.modified = false
        b.undoList.removeAll()
        buffers.append(b)
        return b
    }

    public func switchTo(_ b: Buffer) {
        // 最近使ったものを末尾へ（C-x b の既定に使う）
        buffers.removeAll { $0 === b }
        buffers.append(b)
        selectedWindow.show(b)
    }

    /// 直前に使っていた（今表示していない）バッファ
    public func otherBuffer() -> Buffer? {
        let shown = Set(layout.windows.map { ObjectIdentifier($0.buffer) })
        return buffers.reversed().first { !shown.contains(ObjectIdentifier($0)) }
            ?? buffers.reversed().first { $0 !== currentBuffer }
    }

    /// バッファを一覧の先頭（最も古い側）へ回す（C-x b の既定にならないように）
    public func buryBuffer(_ b: Buffer) {
        guard buffers.contains(where: { $0 === b }) else { return }
        buffers.removeAll { $0 === b }
        buffers.insert(b, at: 0)
    }

    public func killBuffer(_ b: Buffer) {
        diredStates[ObjectIdentifier(b)] = nil
        customizeStates[ObjectIdentifier(b)] = nil
        b.terminal?.terminate()
        b.terminal = nil
        buffers.removeAll { $0 === b }
        if buffers.isEmpty { buffers.append(createBufferDetached("*scratch*")) }
        for w in allWindows where w.buffer === b {
            w.show(otherBufferFor(excluding: b))
        }
        updateAutoRevertTimer()
    }

    private func createBufferDetached(_ name: String) -> Buffer {
        let b = Buffer(name: name)
        b.modified = false
        return b
    }

    private func otherBufferFor(excluding b: Buffer) -> Buffer {
        buffers.reversed().first { $0 !== b } ?? buffers[0]
    }

    /// ファイルを開く（既に開いていればそのバッファ）。
    /// display を渡すと、新しいバッファを先に窓に出してから、モードのフックと find-file-hook を走らせる
    /// （フックの中の「いまのバッファ」が開いたバッファになる。2026-11-29 に直した。以前は出す前に走らせていた）
    public func findFile(_ path: String, display: ((Buffer) -> Void)? = nil) throws -> Buffer {
        let url = URL(fileURLWithPath: expandPath(path)).standardizedFileURL
        if let b = buffers.first(where: { $0.fileURL == url }) { display?(b); return b }
        var text = ""
        var coding = FileCoding()
        var exists = false
        if FileManager.default.fileExists(atPath: url.path) {
            exists = true
            do {
                (text, coding) = try FileCoding.decode(try Data(contentsOf: url))
            } catch let err as EditorError {
                throw EditorError("Cannot read \(url.path): \(err.message)")
            }
        }
        let b = createBuffer(url.lastPathComponent, text: text)
        b.coding = coding
        b.setFile(url)
        b.visitedModTime = exists ? Editor.fileModTime(url) : nil
        b.confirmedDiskModTime = nil
        display?(b)
        setModeFromFileName(b)
        runHooks("find-file-hook", b)
        if !exists { message("(New file)") }
        return b
    }

    public func save(_ b: Buffer) throws {
        guard let url = b.fileURL else { throw EditorError("Buffer has no file") }
        try b.coding.encode(b.string).write(to: url, options: .atomic)
        b.modified = false
        b.visitedModTime = Editor.fileModTime(url)
        b.confirmedDiskModTime = nil
        message("Wrote \(url.path)")
        runHooks("after-save-hook", b)
    }

    // MARK: - 窓

    public func splitWindow(sideBySide: Bool) {
        let w = selectedWindow
        guard w !== minibufferWindow else { return }
        let n = Window(buffer: w.buffer)
        n.goto(w.point.position)
        n.visibleLines = w.visibleLines
        n.visibleColumns = w.visibleColumns
        layout = layout.replacing(w, with: sideBySide ? .sideBySide([.leaf(w), .leaf(n)])
                                                       : .stacked([.leaf(w), .leaf(n)]))
    }

    public func deleteWindow(_ w: Window) throws {
        guard let l = layout.removing(w) else { throw EditorError("Attempt to delete minibuffer or sole ordinary window") }
        let ws = layout.windows
        let idx = ws.firstIndex { $0 === w } ?? 0
        layout = l
        if selectedWindow === w {
            let rest = layout.windows
            selectedWindow = rest[min(idx, rest.count - 1)]
        }
    }

    public func deleteOtherWindows() {
        let w = selectedWindow === minibufferWindow ? (minibufferReturnWindow ?? layout.windows[0]) : selectedWindow
        layout = .leaf(w)
        if !minibufferActive { selectedWindow = w }
    }

    public func selectWindow(_ w: Window) {
        if let f = frame(of: w), f !== currentFrame { selectFrame(f) }
        if minibufferActive && selectedWindow === minibufferWindow && w !== minibufferWindow {
            minibufferReturnWindow = w
        }
        selectedWindow = w
    }

    public func otherWindow(_ n: Int = 1) {
        var ws = layout.windows
        if minibufferActive { ws.append(minibufferWindow) }
        guard let i = ws.firstIndex(where: { $0 === selectedWindow }) else { return }
        selectedWindow = ws[((i + n) % ws.count + ws.count) % ws.count]
    }

    /// concepts.md §7.4「別の窓」の選び方（いまのフレーム内）:
    /// 1. 対象バッファが既にいま選んでいる窓以外の窓に表示されていれば、その窓を使う
    /// 2. そうでなければ、窓が 2 つ以上あるときは、いま選んでいる窓以外の最初の窓を使う
    /// 3. 窓が 1 つだけのときは、いまの窓を上下に分割して新しい窓を作る
    @discardableResult
    public func displayInOtherWindow(_ b: Buffer, select: Bool) -> Window {
        let cur = selectedWindow === minibufferWindow ? (minibufferReturnWindow ?? layout.windows[0]) : selectedWindow
        let target: Window
        if let existing = layout.windows.first(where: { $0 !== cur && $0.buffer === b }) {
            target = existing
        } else if let other = layout.windows.first(where: { $0 !== cur }) {
            target = other
        } else {
            splitWindow(sideBySide: false)
            target = layout.windows.first(where: { $0 !== cur }) ?? cur
        }
        if target.buffer !== b { target.show(b) }
        if select { selectWindow(target) }
        return target
    }

    // MARK: - 文言

    public func message(_ s: String, log: Bool = true) {
        echo = s
        if log && !s.isEmpty { logMessage(s) }
    }

    /// *Messages* バッファにメッセージを追記する（concepts §10・S-88: 同じ文言は [N times]、最大 1000 行）
    private func logMessage(_ s: String) {
        let mb: Buffer
        if let existing = buffer(named: "*Messages*") {
            mb = existing
        } else {
            let b = Buffer(name: "*Messages*")
            b.majorMode = "special-mode"
            b.readOnly = true
            b.undoEnabled = false
            // 最も古いバッファとして先頭に置く（concepts §2.3）
            buffers.insert(b, at: 0)
            mb = b
        }
        let wasAtEnd = mb.point.position == mb.count
        let ro = mb.readOnly
        mb.readOnly = false
        let prevUndo = mb.undoEnabled
        mb.undoEnabled = false
        if let last = lastLoggedMessage, last.text == s, mb.count > 0 {
            let newCount = last.count + 1
            lastLoggedMessage = (s, newCount)
            // 最後の非空行を書き換える（末尾の \n の直前の行）
            let lineIdx = max(0, mb.lineCount - 2)
            let ls = mb.lineStart(lineIdx)
            let le = mb.lineEnd(lineIdx)
            mb.delete(ls..<le)
            mb.insert("\(s) [\(newCount) times]", at: ls)
        } else {
            lastLoggedMessage = (s, 1)
            mb.insert("\(s)\n", at: mb.count)
            // 最大 1000 行（末尾の空行を含めて 1001 行超なら先頭から削る）
            while mb.lineCount > 1001 {
                let firstEnd = mb.lineStart(1)
                mb.delete(0..<firstEnd)
            }
        }
        mb.modified = false
        mb.undoEnabled = prevUndo
        mb.readOnly = ro
        if wasAtEnd {
            mb.point.position = mb.count
            for w in allWindows where w.buffer === mb { w.goto(mb.count) }
        }
    }

    func notImplemented(_ name: String) {
        message("未実装: \(name)")
        beepHandler?()
    }

    /// コマンドの中から誤りを報告する
    public func signal(_ e: EditorError) {
        message(e.message)
        beepHandler?()
    }

    // MARK: - 入力

    /// 修飾つきのキー・特殊キー（"C-f", "RET" など）を 1 つ処理する
    public func handleKey(_ rawKey: String) {
        // 修飾の順をそろえる（Ctrl+Option も M-C- も C-M- に。割り当ての側も同じ。Keymap.normalize）
        let key = Keymap.normalize(rawKey)
        // 同期の grep（JS / call-command）を主ループで待っている間は C-g だけ受け付ける（features.md §3・S-29）
        if waitingForSyncGrep > 0 {
            if Keymap.isQuitKey(key) { run("keyboard-quit") }
            return
        }
        minibufferNote = ""
        if pendingKeys.isEmpty && !minibufferActive && !prefixPending { echo = "" }

        // 1 打読み取り（KeyValueReader: read-char / describe-key / isearch-quote-char）はキー状態より常に先（S-82・S-83）
        if isearchQuoteState != nil && feedISearchQuote(key) { return }
        if charReader != nil && feedCharReader(key) { return }
        if keyDescriber != nil && feedKeyDescriber(key) { return }

        // 最上位に KeyState があるとき（universal-argument / kmacro-repeat / y-or-n-p / isearch / query-replace 等）
        if let st = keyStates.last, handleKeyInState(st, key: key) { return }

        dispatchNormalKey(key)
    }

    /// KeyState の中で 1 打を処理する。処理し切ったら true、通常キー引きへフォールスルーするなら false
    private func handleKeyInState(_ st: KeyState, key rawKey: String) -> Bool {
        // 前置き途中の C-g は前置きを取り消す
        if Keymap.isQuitKey(rawKey) && !pendingKeys.isEmpty {
            pendingKeys.removeAll()
            prefixState = nil
            message("Quit")
            beepHandler?()
            return true
        }
        // 状態のキーマップで ESC を Meta に畳むか
        var key = rawKey
        if let last = pendingKeys.last, Keymap.isEscKey(last) {
            pendingKeys.removeLast()
            key = Keymap.applyMetaPrefix(to: key)
        } else if Keymap.isEscKey(key) && st.keymap.lookup(sequence: pendingKeys + [key], predicate: evalKeyWhen) == nil {
            pendingKeys.append(key)
            echo = (prefixPending ? prefixEcho.dropLast() + " " : "") + pendingKeys.joined(separator: " ") + "-"
            return true
        }
        let seq = pendingKeys + [key]
        if let b = st.keymap.lookup(sequence: seq, predicate: evalKeyWhen) {
            switch b {
            case .prefix:
                pendingKeys = seq
                echo = (prefixPending ? prefixEcho.dropLast() + " " : "") + pendingKeys.joined(separator: " ") + "-"
                return true
            case .command(let cmd):
                lastKey = seq.last ?? key
                lastCommandKeys = seq
                pendingKeys.removeAll()
                if !minibufferActive || selectedWindow === minibufferWindow { if echo.hasSuffix("-") { echo = "" } }
                // kmacro-repeat の 1 回限りの状態は、コマンド実行後に積み直されなければ外れるように先に pop する
                let repeatKeyPayload = (st.name == "kmacro-repeat") ? (st.payload as? String) : nil
                if st.name == "kmacro-repeat" { _ = popKeyState(named: "kmacro-repeat") }
                if let rk = repeatKeyPayload { lastCommandKeys = ["<repeat>", rk] }
                run(cmd)
                return true
            }
        }
        // 文字キーの暗黙の割り当て（isearch-printing-char 等）
        if let printing = st.printingCommand, seq.count == 1, let txt = Keymap.insertedText(for: key) {
            lastKey = key
            lastCommandKeys = seq
            pendingKeys.removeAll()
            pendingInsert = txt
            run(printing)
            pendingInsert = ""
            return true
        }
        // 未割り当ての規則
        switch st.unbound {
        case .call(let cmd):
            lastKey = seq.last ?? key
            lastCommandKeys = seq
            pendingKeys.removeAll()
            run(cmd)
            return true
        case .passThrough:
            // 状態を外さず通常のキー引きへ（seq は pendingKeys にまだ積んでいないので key を渡す）
            if !pendingKeys.isEmpty {
                // ESC を積んでいた場合、元の key として dispatchNormalKey に流す
                return false
            }
            return false
        case .exitAndProcess:
            // isearch の allowPrefix: 前置引数コマンドなら状態を外さずに積む
            if st.allowPrefix, seq.count == 1,
               case .command(let c)? = resolveNormalBinding(seq),
               ["universal-argument", "digit-argument", "negative-argument"].contains(c) {
                lastKey = key
                lastCommandKeys = seq
                pendingKeys.removeAll()
                run(c)
                return true
            }
            // 状態を外し、後処理を呼んでからこのキー列を普通に処理する
            _ = popKeyState(named: st.name)
            st.onExit?(self)
            // universal-argument 以外の状態（isearch 等）なら pendingKeys を保って再処理
            if pendingKeys.isEmpty {
                // まだ別の状態（例: universal-argument の下に isearch がある）が最上位ならそちらへ
                if let next = keyStates.last { return handleKeyInState(next, key: key) }
                dispatchNormalKey(key)
            } else {
                let saved = pendingKeys
                pendingKeys.removeAll()
                for k in saved { handleKey(k) }
                handleKey(key)
            }
            return true
        }
    }

    private func dispatchNormalKey(_ rawKey: String) {
        var key = rawKey
        // 端末のバッファ（char モード）: terminal-char キーマップで引く（AD-1 段 4・S-83）
        if let t = currentBuffer.terminal, t.charMode, selectedWindow !== minibufferWindow,
           pendingKeys.isEmpty, !prefixPending {
            let tcMap = namedKeymaps["terminal-char"]
            if let b = tcMap?.lookup(sequence: [key], predicate: evalKeyWhen) {
                if case .command(let cmd) = b {
                    lastKey = key
                    lastCommandKeys = [key]
                    run(cmd)
                    return
                }
            }
            let pass = tcMap?.passThroughKeys.contains(key) ?? Keymap.defaultTerminalPassThroughKeys.contains(key)
            if !pass {
                run("terminal-send-key", args: ["key": .string(key)])
                return
            }
        }

        // 前置きの途中の C-g は前置きを静かに取り消す（Emacs と同じ。以前は「… is undefined」だった。2026-11-29 に直した）
        if Keymap.isQuitKey(key) && !pendingKeys.isEmpty {
            pendingKeys.removeAll()
            prefixState = nil
            message("Quit")
            beepHandler?()
            return
        }
        // ESC は Meta の前置き（ESC x → M-x）
        guard let k = foldEscape(&pendingKeys, key) else {
            echo = (prefixPending ? prefixEcho.dropLast() + " " : "") + pendingKeys.joined(separator: " ") + "-"
            return
        }
        key = k
        pendingKeys.append(key)
        lastKey = key

        let binding = resolveNormalBinding(pendingKeys)

        switch binding {
        case .prefix?:
            echo = (prefixPending ? prefixEcho.dropLast() + " " : "") + pendingKeys.joined(separator: " ") + "-"
        case .command(let name)?:
            lastCommandKeys = pendingKeys
            pendingKeys.removeAll()
            if !minibufferActive || selectedWindow === minibufferWindow { if echo.hasSuffix("-") { echo = "" } }
            run(name)
        case nil:
            let seq = pendingKeys.joined(separator: " ")
            lastCommandKeys = pendingKeys
            pendingKeys.removeAll()
            if let txt = Keymap.insertedText(for: seq) {
                insertText(txt, fromKey: true)
            } else if Keymap.isQuitKey(seq) {
                run("keyboard-quit")
            } else {
                // 割り当ての無い列は前置引数も捨てる（Emacs と同じ）
                prefixState = nil
                message("\(seq) is undefined")
                beepHandler?()
            }
        }
    }

    /// ESC を Meta の前置きとして畳む（handleKey と describe-key で同じ規則。2026-11-29 に直した）。
    /// 前置きとして待つなら nil（keys の末尾に "ESC" を足す）、そうでなければ引くべきキーを返す。
    /// - ESC の後の普通のキーは M- を付ける。C-x → C-M-x。すでに Meta のもの（M-x・C-M-x）はそのまま（Meta は重ならない）
    /// - ESC ESC は M-ESC（Emacs と同じ。ESC ESC ESC が keyboard-escape-quit、ESC ESC : が eval-expression）
    /// - ESC を足した列に割り当てがあれば（M-ESC ESC など）、ESC はそのキーとして引く
    func foldEscape(_ keys: inout [String], _ key: String) -> String? {
        if let last = keys.last, Keymap.isEscKey(last) {
            keys.removeLast()
            return Keymap.applyMetaPrefix(to: key)
        }
        if Keymap.isEscKey(key) && resolveBinding(keys + [key]) == nil {
            keys.append(key)
            return nil
        }
        return key
    }

    /// キー列に割り当てられたものを引く（キー状態 → ミニバッファ → 端末 → モード → 全体）。describe-key・where-is が使う
    func resolveBinding(_ keys: [String]) -> Keymap.Binding? {
        if let st = keyStates.last {
            if let b = st.keymap.lookup(sequence: keys, predicate: evalKeyWhen) { return b }
            if let printing = st.printingCommand, keys.count == 1, Keymap.insertedText(for: keys[0]) != nil {
                return .command(printing)
            }
            switch st.unbound {
            case .passThrough, .exitAndProcess:
                return resolveNormalBinding(keys)
            case .call:
                return nil
            }
        }
        return resolveNormalBinding(keys)
    }

    /// キー状態の後ろ（ミニバッファ → 端末 → モード → 全体）を引く
    func resolveNormalBinding(_ keys: [String]) -> Keymap.Binding? {
        let inMinibuffer = minibufferActive && selectedWindow === minibufferWindow
        let inTerminal = !inMinibuffer && currentBuffer.terminal != nil
        let mbMap: Keymap = (inMinibuffer && (minibufferCompletion?.spaceCompletes == true))
            ? (namedKeymaps["minibuffer-completion"] ?? minibufferMap)
            : minibufferMap
        return (inMinibuffer ? mbMap.lookup(sequence: keys, predicate: evalKeyWhen) : nil)
            ?? (inTerminal ? terminalMap.lookup(sequence: keys, predicate: evalKeyWhen) : nil)
            ?? (inMinibuffer ? nil : modeLookup(currentBuffer, keys))
            ?? globalMap.lookup(sequence: keys, predicate: evalKeyWhen)
    }

    /// キー列の定義元を引く（describe-key 用）
    func resolveBindingSource(_ keys: [String]) -> String? {
        if let st = keyStates.last {
            if let s = st.keymap.lookupSource(sequence: keys, predicate: evalKeyWhen) { return s }
            if case .passThrough = st.unbound { /* fall through */ } else { return nil }
        }
        let inMinibuffer = minibufferActive && selectedWindow === minibufferWindow
        let inTerminal = !inMinibuffer && currentBuffer.terminal != nil
        let mbMap: Keymap = (inMinibuffer && (minibufferCompletion?.spaceCompletes == true))
            ? (namedKeymaps["minibuffer-completion"] ?? minibufferMap)
            : minibufferMap
        if inMinibuffer, let s = mbMap.lookupSource(sequence: keys, predicate: evalKeyWhen) { return s }
        if inTerminal, let s = terminalMap.lookupSource(sequence: keys, predicate: evalKeyWhen) { return s }
        if !inMinibuffer {
            for m in activeMinorModes(currentBuffer) {
                if let s = m.keymap.lookupSource(sequence: keys, predicate: evalKeyWhen) { return s }
            }
            for m in modeChain(currentBuffer.majorMode).reversed() {
                if let s = m.keymap.lookupSource(sequence: keys, predicate: evalKeyWhen) { return s }
            }
        }
        return globalMap.lookupSource(sequence: keys, predicate: evalKeyWhen)
    }

    /// IME・通常の文字入力
    public func insertText(_ s: String) { insertText(s, fromKey: false, skipKeymap: false) }

    /// JS の nem.insert から呼ぶ（キーマップを引かずに self-insert-command を走らせる。読み取り専用はエコーだけ）
    public func insertTextFromJS(_ s: String) { insertText(s, fromKey: false, skipKeymap: true) }

    func insertText(_ s: String, fromKey: Bool, skipKeymap: Bool = false) {
        // 1 打読み取り（KeyValueReader）はキー状態より常に先（S-82 独立レビュー）
        if isearchQuoteState != nil, s.count == 1, feedISearchQuote(s == " " ? "SPC" : s) { return }
        if charReader != nil, s.count == 1, feedCharReader(s) { return }
        if keyDescriber != nil, s.count == 1, feedKeyDescriber(s) { return }

        if !fromKey && (!pendingKeys.isEmpty || prefixPending) && s.count == 1 {
            // 前置き・前置引数の途中に文字が来たらキーとして扱う（C-x b、C-u 4 など）
            handleKey(s); return
        }
        if !pendingKeys.isEmpty { pendingKeys.removeAll() }
        minibufferNote = ""

        // 最上位に KeyState があるとき（IME 確定列・1 文字も状態へ渡す）
        if !fromKey, let st = keyStates.last {
            if let printing = st.printingCommand {
                pendingInsert = s
                run(printing)
                pendingInsert = ""
                return
            }
            if s.count == 1 {
                let k = s == " " ? "SPC" : s
                if handleKeyInState(st, key: k) { return }
            } else if case .exitAndProcess = st.unbound {
                _ = popKeyState(named: st.name)
                st.onExit?(self)
            }
        }

        // 補完のあるミニバッファでは minibuffer-completion キーマップ（SPC・?）を引く
        if !skipKeymap && minibufferActive && selectedWindow === minibufferWindow && isearch == nil,
           minibufferCompletion?.spaceCompletes == true, s == " " || s == "?" {
            handleKey(s == " " ? "SPC" : "?")
            return
        }
        if let t = currentBuffer.terminal, t.charMode, selectedWindow !== minibufferWindow {
            run("terminal-send-string", args: ["text": .string(s)])
            return
        }
        // 修飾の無い 1 文字に、モードが割り当てを持っていればそちらを呼ぶ（Dired の d・special-mode の q など）。
        // 実機の普通の文字は IME から insertText で来るので、キーマップをここで引く
        if !fromKey && !skipKeymap && s.count == 1 && !(minibufferActive && selectedWindow === minibufferWindow) {
            let key = s == " " ? "SPC" : s
            if modeLookup(currentBuffer, [key]) != nil { handleKey(key); return }
        }
        if skipKeymap && currentBuffer.readOnly {
            message("Buffer is read-only: \(currentBuffer.name)")
            return
        }
        if skipKeymap {
            do { try checkSupersessionForModify(currentBuffer) }
            catch let err as EditorError { message(err.message); return }
            catch { message("\(error)"); return }
        }
        if !minibufferActive && !prefixPending { echo = "" }
        pendingInsert = s
        run("self-insert-command")
        pendingInsert = ""
    }

    /// 「C-x C-f」のような列を順に流す（台本・テスト用。kbd 書式）
    public func feedKeys(_ sequence: String) {
        let keys = (try? Keymap.parseKbd(sequence)) ?? Keymap.parse(sequence)
        for k in keys { handleKey(k) }
    }

    /// kbd 書式で検証してからキー列を流す。不正な語があれば何も打たず EditorError を投げる
    public func feedKeysChecked(_ sequence: String) throws {
        let keys = try Keymap.parseKbd(sequence)
        for k in keys { handleKey(k) }
    }

    // MARK: - ミニバッファ

    public func readString(_ prompt: String, initial: String = "", secret: Bool = false,
                           completion: CompletionTable? = nil, history: String? = nil,
                           onCancel: (() -> Void)? = nil,
                           _ done: @escaping (String) -> Void) {
        guard !minibufferActive else {
            signal(EditorError("Command attempted to use minibuffer while in minibuffer"))
            return
        }
        minibufferBuffer.setText(initial)
        minibufferBuffer.modified = false
        minibufferPrompt = prompt
        minibufferSecret = secret
        minibufferCompletion = completion
        minibufferNote = ""
        minibufferHistoryName = secret ? nil : (history ?? completion?.history ?? "minibuffer")
        minibufferHistoryIndex = nil
        minibufferHistoryStash = ""
        minibufferCallback = done
        minibufferOnCancel = onCancel
        minibufferReturnWindow = selectedWindow
        minibufferFrame = currentFrame
        selectedWindow = minibufferWindow
        minibufferWindow.goto(minibufferBuffer.count)
        echo = ""
    }

    func exitMinibuffer(abort: Bool) {
        guard minibufferActive else { return }
        let text = minibufferBuffer.string
        let cb = minibufferCallback
        let cancelCb = minibufferOnCancel
        if !abort, let h = minibufferHistoryName { addHistory(h, text) }
        minibufferHistoryName = nil
        minibufferHistoryIndex = nil
        minibufferPrompt = nil
        minibufferSecret = false
        minibufferIsYesOrNo = false
        minibufferCallback = nil
        minibufferOnCancel = nil
        minibufferCompletion = nil
        minibufferNote = ""
        hideCompletions()
        // ミニバッファを開いたフレームに戻す
        let mf = minibufferFrame.flatMap { f in frames.contains { $0 === f } ? f : nil } ?? currentFrame
        let ret = minibufferReturnWindow ?? mf.layout.windows[0]
        mf.selectedWindow = mf.layout.contains(ret) ? ret : mf.layout.windows[0]
        if mf.selectedWindow === minibufferWindow { mf.selectedWindow = mf.layout.windows[0] }
        minibufferReturnWindow = nil
        minibufferFrame = nil
        if abort {
            cancelCb?()
            if echo.isEmpty { message("Quit") }
        } else {
            cb?(text)
        }
    }
}
