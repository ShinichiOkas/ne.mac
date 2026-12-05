import Foundation

// ファイル安全（files-state.md §3.3・concepts.md §2.5・ad1-commands §7.2.1・S-37・S-38）
// - save-buffer の外変更確認（yes-or-no-p / 非対話エラー）
// - write-file / 保存先問いの既存ファイル上書き確認（y-or-n-p）
// - 最初の変更の前の確認（supersession-threat キー状態・全入口の checkSupersessionForModify）
// - 対話の kill-buffer の未保存ファイル確認（yes / no / save and then kill）

final class SupersessionThreatState {
    let buffer: Buffer
    let diskModTime: Date
    let retry: () -> Void
    init(buffer: Buffer, diskModTime: Date, retry: @escaping () -> Void) {
        self.buffer = buffer
        self.diskModTime = diskModTime
        self.retry = retry
    }
}

extension Editor {
    /// ファイルの最終更新時刻（存在しなければ nil。APFS 等のナノ秒精度を保つため POSIX stat を使う）
    static func fileModTime(_ url: URL) -> Date? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let sec = Double(st.st_mtimespec.tv_sec)
        let nsec = Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return Date(timeIntervalSince1970: sec + nsec)
    }

    /// auto-revert-buffer-mode（files-state.md §3.7）の対象条件を満たすか
    func isAutoRevertEligible(_ b: Buffer) -> Bool {
        guard minorModeEnabled(b, "auto-revert-buffer-mode") else { return false }
        guard b.fileURL != nil else { return false }
        guard b.readOnly else { return false }
        guard !b.modified else { return false }
        return modeChain(b.majorMode).contains { $0.name == "text-mode" }
    }

    /// いずれかのバッファで auto-revert-buffer-mode が有効なら監視タイマーを動かし、無ければ止める
    func updateAutoRevertTimer() {
        let needed = buffers.contains { minorModeEnabled($0, "auto-revert-buffer-mode") }
        if needed {
            guard autoRevertTimer == nil else { return }
            let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.pollAutoRevert()
            }
            RunLoop.main.add(t, forMode: .common)
            autoRevertTimer = t
        } else {
            autoRevertTimer?.invalidate()
            autoRevertTimer = nil
        }
    }

    /// 対象バッファのディスク更新を調べて自動読み直しする（files-state.md §3.7）
    public func pollAutoRevert() {
        var changedAny = false
        for b in buffers where isAutoRevertEligible(b) {
            guard let url = b.fileURL, let disk = Editor.fileModTime(url) else { continue }
            if let visited = b.visitedModTime, disk == visited { continue }
            // 書き込み途中などで一時的に読めない場合は誤りで止めず visitedModTime を保ったまま次回再試行する
            guard let data = try? Data(contentsOf: url),
                  let (decoded, coding) = try? FileCoding.decode(data, as: b.readCodingExplicit) else { continue }
            if decoded == b.string {
                b.visitedModTime = disk
                continue
            }
            let winPoints = allWindows.filter { $0.buffer === b }.map { ($0, $0.point.position) }
            let bufPt = b.point.position
            b.withInhibitReadOnly { b.setText(decoded) }
            b.coding = coding
            b.modified = false
            b.visitedModTime = disk
            b.confirmedDiskModTime = nil
            b.syntaxChanged()
            for (w, p) in winPoints { w.goto(min(p, b.count)) }
            b.point.position = min(bufPt, b.count)
            changedAny = true
        }
        if changedAny { redisplayHandler?() }
    }

    /// バッファが開いた・保存した時点からファイルが外で書き換わっているか調べる。
    /// ファイルが無くなっているときは確かめない（false）。
    /// checkContent が真のとき、中身を読んでバッファと同じなら visitedModTime を更新して false を返す。
    func diskChangeState(of b: Buffer, checkContent: Bool) -> (changed: Bool, diskModTime: Date?) {
        guard let url = b.fileURL, let visited = b.visitedModTime else { return (false, nil) }
        guard let disk = Editor.fileModTime(url) else { return (false, nil) }
        if disk == visited { return (false, disk) }
        if checkContent {
            if let data = try? Data(contentsOf: url),
               let (decoded, _) = try? FileCoding.decode(data, as: b.readCodingExplicit),
               decoded == b.string {
                b.visitedModTime = disk
                return (false, disk)
            }
        }
        return (true, disk)
    }

    /// バッファ書き換えの直前の確かめ（非対話・コマンド入口を通らない道: prepare_to_modify_buffer）。
    /// 未変更のファイル付きバッファが外で書き換わっていて y で確認済みでなければ誤りにする。
    func checkSupersessionForModify(_ b: Buffer) throws {
        guard !b.modified, let url = b.fileURL else { return }
        let (changed, disk) = diskChangeState(of: b, checkContent: true)
        guard changed, let disk else { return }
        if b.confirmedDiskModTime == disk { return }
        throw EditorError("\(url.lastPathComponent) changed on disk; edit not confirmed")
    }

    /// 対話コマンドの入口での確かめ。外で書き換わっていれば supersession-threat の問いを出して true を返す。
    @discardableResult
    func askSupersessionIfNeeded(for b: Buffer, retry: @escaping () -> Void) -> Bool {
        guard !b.modified, let url = b.fileURL else { return false }
        let (changed, disk) = diskChangeState(of: b, checkContent: true)
        guard changed, let disk else { return false }
        if b.confirmedDiskModTime == disk { return false }
        let st = SupersessionThreatState(buffer: b, diskModTime: disk, retry: retry)
        let km = findKeymap("supersession-threat") ?? Keymap()
        pushKeyState(KeyState(
            name: "supersession-threat",
            keymap: km,
            unbound: .call("supersession-threat-other"),
            wantsASCIIInput: true,
            payload: st
        ))
        message("\(url.lastPathComponent) changed on disk; really edit the buffer? (y, n, r or C-h) ")
        return true
    }

    /// yes-or-no-p のミニバッファ入力（入力ソースは英字。yes / no 以外は聞き直す）
    func readYesOrNo(_ prompt: String, _ done: @escaping (Bool) -> Void) {
        minibufferIsYesOrNo = true
        readString(prompt + "(yes or no) ") { [weak self] ans in
            guard let self else { return }
            let trimmed = ans.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "yes" {
                done(true)
            } else if trimmed == "no" {
                done(false)
            } else {
                self.readYesOrNo("Please answer yes or no.  " + prompt, done)
            }
        }
    }

    private func activeSupersessionThreat() throws -> SupersessionThreatState {
        guard let st = topKeyState(named: "supersession-threat"),
              let payload = st.payload as? SupersessionThreatState else {
            throw EditorError("supersession-threat is not active")
        }
        return payload
    }

    func registerSupersessionCommands() {
        define("supersession-threat-yes",
               doc: "外で書き換わったファイルの最初の編集の問いの途中だけ。そのまま編集する（y）",
               recordable: false) { e, _ in
            let s = try e.activeSupersessionThreat()
            _ = e.popKeyState(named: "supersession-threat")
            s.buffer.confirmedDiskModTime = s.diskModTime
            s.retry()
            return .null
        }
        define("supersession-threat-no",
               doc: "外で書き換わったファイルの最初の編集の問いの途中だけ。編集しない（n）。誤り「File changed on disk: <ファイル>」",
               recordable: false) { e, _ in
            let s = try e.activeSupersessionThreat()
            _ = e.popKeyState(named: "supersession-threat")
            throw EditorError("File changed on disk: \(s.buffer.fileURL?.path ?? s.buffer.name)")
        }
        define("supersession-threat-revert",
               doc: "外で書き換わったファイルの最初の編集の問いの途中だけ。ディスクから読み直して編集はしない（r）。誤り「File reverted: <ファイル>」",
               recordable: false) { e, _ in
            let s = try e.activeSupersessionThreat()
            _ = e.popKeyState(named: "supersession-threat")
            try e.revert(s.buffer, as: s.buffer.readCodingExplicit)
            throw EditorError("File reverted: \(s.buffer.fileURL?.path ?? s.buffer.name)")
        }
        define("supersession-threat-help",
               doc: "外で書き換わったファイルの最初の編集の問い（「changed on disk; really edit the buffer?」）の途中だけ。説明を *Help* に出して質問を続ける（?・C-h）",
               recordable: false) { e, _ in
            let s = try e.activeSupersessionThreat()
            let fn = s.buffer.fileURL?.lastPathComponent ?? s.buffer.name
            let text = """
            File `\(fn)' has changed on disk since you visited or saved it.

            Type:
              y   to edit the buffer anyway (superseding the disk changes when you save)
              n   to abort this editing command
              r   to revert the buffer from disk (discarding nothing, since the buffer is unmodified)
              C-g to quit
            """
            e.showHelp(text)
            e.message("\(fn) changed on disk; really edit the buffer? (y, n, r or C-h) ")
            return .null
        }
        define("supersession-threat-other",
               doc: "外で書き換わったファイルの最初の編集の問いの途中だけ。y・n・r・?・C-h 以外のキー。何もせず質問を続ける",
               recordable: false) { e, _ in
            _ = try e.activeSupersessionThreat()
            return .null
        }
    }
}
