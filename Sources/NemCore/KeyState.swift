import Foundation

// AD-1 キー状態（docs/spec/ad1-commands.md §5）:
// 読み取りの状態（isearch・query-replace・y-or-n-p・universal-argument・kmacro-repeat・supersession-threat・isearch-help・recursive-edit）を
// 「キーマップを持つ一時の状態」に統一する。

public final class KeyState {
    public enum UnboundAction {
        /// 状態を外して、そのキーを普通に処理する（isearch・query-replace・universal-argument・kmacro-repeat）
        case exitAndProcess
        /// 状態を保ったまま指定コマンドを呼ぶ（y-or-n-p → y-or-n-p-insert-other 等）
        case call(String)
        /// 状態を保ったまま、下のキーマップで普通に処理する（recursive-edit）
        case passThrough
    }

    public let name: String
    public var keymap: Keymap
    public var unbound: UnboundAction
    /// 文字キー・SPC・IME 確定列の暗黙のコマンド（isearch-printing-char 等）
    public var printingCommand: String?
    /// 未割り当てキーが前置引数コマンド（universal-argument / digit-argument / negative-argument）なら状態を終えずに積む（isearch）
    public var allowPrefix: Bool
    /// この状態の間は入力ソースを英字にする（y-or-n-p・supersession-threat。keys §7.2・S-62）
    public var wantsASCIIInput: Bool
    /// exitAndProcess や keyboard-quit で外れるときの後処理
    public var onExit: ((Editor) -> Void)?
    /// 状態固有のデータ（y-or-n-p のコールバックなど）
    public var payload: Any?

    public init(name: String, keymap: Keymap, unbound: UnboundAction = .exitAndProcess,
                printingCommand: String? = nil, allowPrefix: Bool = false,
                wantsASCIIInput: Bool = false, onExit: ((Editor) -> Void)? = nil, payload: Any? = nil) {
        self.name = name
        self.keymap = keymap
        self.unbound = unbound
        self.printingCommand = printingCommand
        self.allowPrefix = allowPrefix
        self.wantsASCIIInput = wantsASCIIInput
        self.onExit = onExit
        self.payload = payload
    }
}

struct YOrNPayload {
    let prompt: String
    let done: (Bool) -> Void
}

extension Editor {
    // MARK: - キー状態のスタック

    public var activeKeyState: KeyState? { keyStates.last }

    public func pushKeyState(_ state: KeyState) {
        keyStates.append(state)
    }

    @discardableResult
    public func popKeyState(named name: String) -> KeyState? {
        guard let idx = keyStates.lastIndex(where: { $0.name == name }) else { return nil }
        return keyStates.remove(at: idx)
    }

    public func topKeyState(named name: String) -> KeyState? {
        guard let last = keyStates.last, last.name == name else { return nil }
        return last
    }

    public func hasKeyState(_ name: String) -> Bool {
        keyStates.contains { $0.name == name }
    }

    /// キーマップの when 条件を評価する（js-api §3.2・ad1-commands §5.1）
    func evalKeyWhen(_ condition: String) -> Bool {
        switch condition {
        case "prefix-not-integer":
            return prefixState?.digits.isEmpty ?? true
        default:
            return false
        }
    }

    // MARK: - y-or-n-p

    /// 1 打の y/n 質問（y-or-n-p キー状態。S-82・S-62）
    public func readYOrN(_ prompt: String, _ done: @escaping (Bool) -> Void) {
        let full = prompt.hasSuffix("(y or n) ") ? prompt : prompt + "(y or n) "
        let km = namedKeymaps["y-or-n-p"] ?? Keymap()
        let st = KeyState(name: "y-or-n-p", keymap: km, unbound: .call("y-or-n-p-insert-other"),
                          wantsASCIIInput: true,
                          payload: YOrNPayload(prompt: full, done: done))
        pushKeyState(st)
        message(full, log: false)
    }

    func registerKeyStateCommands() {
        // y-or-n-p（S-82）
        define("y-or-n-p-insert-y", doc: "y-or-n-p の質問の途中だけ。はい（y・SPC）", recordable: false) { e, _ in
            guard let st = e.topKeyState(named: "y-or-n-p"), let p = st.payload as? YOrNPayload else {
                throw EditorError("y-or-n-p is not active")
            }
            _ = e.popKeyState(named: "y-or-n-p")
            e.echo = ""
            p.done(true)
            return .null
        }
        define("y-or-n-p-insert-n", doc: "y-or-n-p の質問の途中だけ。いいえ（n・DEL）", recordable: false) { e, _ in
            guard let st = e.topKeyState(named: "y-or-n-p"), let p = st.payload as? YOrNPayload else {
                throw EditorError("y-or-n-p is not active")
            }
            _ = e.popKeyState(named: "y-or-n-p")
            e.echo = ""
            p.done(false)
            return .null
        }
        define("y-or-n-p-insert-other", doc: "y-or-n-p の質問の途中だけ。y・n 以外のキー。「Please answer y or n.」を出して質問を続ける",
               recordable: false) { e, _ in
            guard let st = e.topKeyState(named: "y-or-n-p"), let p = st.payload as? YOrNPayload else {
                throw EditorError("y-or-n-p is not active")
            }
            e.message("Please answer y or n.  \(p.prompt)", log: false)
            e.beepHandler?()
            return .null
        }

        // universal-argument-more（S-82）
        define("universal-argument-more",
               doc: "前置引数の入力の途中だけ。C-u を続けて打った（数字・- が無ければ 4 倍。あれば数字の入力を終える）（universal-argument-map の C-u）",
               recordable: false) { e, _ in
            guard var s = e.prefixState else { throw EditorError("universal-argument is not active") }
            if s.digits.isEmpty {
                s.universal += 1
                e.prefixState = s
                e.echo = e.prefixEcho
            } else {
                // 数字・- があるときの C-u は数字入力の終了（前置引数の値は保持したまま universal-argument 状態だけ外す）
                // Emacs: C-u 3 C-u 5 → 5 を 3 回挿入。C-u 5 6 C-u M-4 → 564。C-u - C-u → -1
                _ = e.popKeyState(named: "universal-argument")
                e.echo = e.prefixEcho
            }
            return .null
        }
    }

    // MARK: - universal-argument キー状態の積み直し

    func pushUniversalArgumentState() {
        guard topKeyState(named: "universal-argument") == nil else { return }
        let km = namedKeymaps["universal-argument"] ?? Keymap()
        pushKeyState(KeyState(name: "universal-argument", keymap: km, unbound: .exitAndProcess))
    }

    // MARK: - kmacro-repeat キー状態（<repeat-key> を呼んだキーに解く）

    func pushKmacroRepeatState(repeatKey: String) {
        _ = popKeyState(named: "kmacro-repeat")
        let template = namedKeymaps["kmacro-repeat"] ?? Keymap()
        let resolved = Keymap()
        for entry in template.flattenEntries() {
            let k = entry.key == "<repeat-key>" ? repeatKey : entry.key
            resolved.bind(k, entry.command, when: entry.when)
        }
        if resolved.table.isEmpty { resolved.bind(repeatKey, "call-last-kbd-macro") }
        pushKeyState(KeyState(name: "kmacro-repeat", keymap: resolved, unbound: .exitAndProcess, payload: repeatKey))
    }
}
