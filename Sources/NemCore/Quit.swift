import Foundation

/// 終了の確かめ（concepts.md §8）: 閉じるボタン・メニューの終了・OS の終了（ログアウト・システム終了）の口。
/// isearch・query-replace・キーの読み取りは打鍵をミニバッファより先に取るので、残したまま問うと答えが問いに届かない（S-17）。
extension Editor {
    /// ファイルを持つ未保存のバッファ（buffers の順）。終了の確かめが引く
    public var unsavedFileBuffers: [Buffer] { buffers.filter { $0.modified && $0.fileURL != nil } }

    /// 打鍵を先に取る対話（isearch・query-replace・1 字の読み取り・describe-key の読み取り）と前置きを、いまの位置のまま終える。
    /// 打鍵でない操作（閉じるボタン・メニュー・OS の終了）で問いを出す前に呼ぶ。ミニバッファの問いはここでは終えない
    public func endKeyInteractions() {
        if isearch != nil { isearchExit() }
        if queryReplace != nil { qrFinish() }
        keyStates.removeAll()
        charReader = nil
        keyDescriber = nil
        macroRepeatArmed = false
        pendingKeys.removeAll()
        prefixState = nil
    }

    /// 終了を求める（未保存があれば save-buffers-kill-terminal が問う。無ければ quitHandler）。
    /// ミニバッファで別の問いの最中なら、尋ねられない誤り（Command attempted to use minibuffer while in minibuffer）を出して、その問いを残す（nem.win と同じ）
    public func requestQuit() {
        endKeyInteractions()
        run("save-buffers-kill-terminal")
    }
}
