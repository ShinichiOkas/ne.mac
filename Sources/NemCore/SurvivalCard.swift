import Foundation

// nem の操作一覧（<f1> t）。GNU Emacs Survival Card と同じ粒度で、nem 独自の操作も載せる。
// キーは実際の割り当てから引く（割り当てを変えても一覧がずれない）。本格的なチュートリアルは機能が落ち着いてから（師匠 2026-11-29）。

extension Editor {
    /// 一覧の中身。AD-5（宣言は JS）により、同梱の survival-card.js が nem.setSurvivalCard で宣言する。
    /// 宣言が無ければ空（<f1> t は見出しと「一覧が宣言されていません」だけを出す）
    public struct SurvivalCard {
        public var title = "nem Survival Card"
        public var intro = ""
        /// （区分, [(コマンド, 説明)]）
        public var sections: [(String, [(String, String)])] = []
        /// キーが複数あるコマンドで、先に見せるキー（実際に割り当てがあるものだけ出す）
        public var preferredKeys: [String: [String]] = [:]
        public init() {}
    }

    /// カードに出すキー（好みのキー → モード・全体 → ミニバッファの割り当て）
    func cardKeys(_ cmd: String) -> String? {
        let pref = (survivalCard.preferredKeys[cmd] ?? []).filter { k in
            let seq = Keymap.parse(k)
            for map in [globalMap, minibufferMap] {
                if case .command(let c)? = map.lookup(sequence: seq), c == cmd { return true }
            }
            return false
        }
        if !pref.isEmpty { return pref.joined(separator: " / ") }
        // カードは参照の表なので、いまのバッファ（端末・マイナーモード）で隠れるかを見ない
        return referenceKeysFor(cmd) ?? minibufferMap.whereIs(cmd)
    }

    /// 操作一覧の本文（キーは実際の割り当てから）
    func survivalCardText() -> String {
        var t = survivalCard.title + "\n"
        if !survivalCard.intro.isEmpty { t += survivalCard.intro + "\n" }
        if survivalCard.sections.isEmpty { t += "\n（一覧が宣言されていません: 同梱の survival-card.js を読んでいない）\n" }
        for (section, items) in survivalCard.sections {
            t += "\n■ \(section)\n"
            for (cmd, desc) in items {
                let key = cardKeys(cmd) ?? (commands[cmd] != nil ? "M-x \(cmd)" : "（なし）")
                t += "  \(key.padding(toLength: max(key.count, 22), withPad: " ", startingAt: 0)) \(desc)\n"
            }
        }
        return t
    }
}
