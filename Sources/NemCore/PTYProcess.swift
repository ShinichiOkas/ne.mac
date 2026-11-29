import Foundation
import Darwin

/// 擬似端末（PTY）の上で動く子プロセス。出力はメインスレッドで受け取る。
public final class PTYProcess {
    public let pid: pid_t
    public let master: Int32
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var writer: PTYWriter!
    private static let ioQueue = DispatchQueue(label: "app.nem.mac.pty")

    public var onOutput: (([UInt8]) -> Void)?
    public var onExit: ((Int32) -> Void)?

    /// argv[0] は表示名（"-zsh" ならログインシェル）
    public init(executable: String, argv: [String], env: [String: String], cwd: String, rows: Int, cols: Int) throws {
        // fork の後に Swift のメモリ確保をしないよう、C の文字列は先に用意する
        let cArgv: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        let cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let cPath = strdup(executable)
        let cCwd = strdup(cwd)
        defer {
            cArgv.forEach { free($0) }; cEnv.forEach { free($0) }; free(cPath); free(cCwd)
        }
        var ws = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
        var fd: Int32 = -1
        let pid = forkpty(&fd, nil, nil, &ws)
        if pid < 0 { throw EditorError("擬似端末を作れません（errno \(errno)）") }
        if pid == 0 {
            // 子プロセス: 非同期シグナル安全な呼び出しだけを使う
            _ = chdir(cCwd)
            cArgv.withUnsafeBufferPointer { a in
                cEnv.withUnsafeBufferPointer { e in
                    _ = execve(cPath, a.baseAddress, e.baseAddress)
                }
            }
            _exit(127)
        }
        self.pid = pid
        master = fd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let rs = DispatchSource.makeReadSource(fileDescriptor: fd, queue: PTYProcess.ioQueue)
        rs.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &buf, buf.count)
            if n > 0 {
                let chunk = Array(buf[0..<n])
                DispatchQueue.main.async { self?.onOutput?(chunk) }
            } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                rs.cancel()
            }
        }
        let wr = PTYWriter(fd: fd, queue: PTYProcess.ioQueue)
        writer = wr
        // fd を閉じるのは、読み書き両方のソースを止めた後に 1 回だけ
        rs.setCancelHandler { wr.close { close(fd) } }
        rs.resume()
        readSource = rs

        let es = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        es.setEventHandler { [weak self] in
            var status: Int32 = 0
            waitpid(pid, &status, 0)
            self?.onExit?(status)
            self?.exitSource?.cancel()
        }
        es.resume()
        exitSource = es
    }

    /// 子へ書く。書けない間は待ち行列にためて、書けるようになったら送り切る（捨てない。2026-11-29 に直した。
    /// 以前は約 1 秒書けないと大きな貼り付けの残りを黙って捨てていた）。順序は呼んだ順に保つ
    public func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        let w = writer!
        PTYProcess.ioQueue.async { w.enqueue(bytes) }
    }

    /// まだ子へ送っていないバイト数（検査用）
    public var pendingWriteCount: Int {
        let w = writer!
        return PTYProcess.ioQueue.sync { w.pendingCount }
    }

    public func resize(rows: Int, cols: Int) {
        var ws = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &ws)
    }

    public func terminate() {
        kill(pid, SIGHUP)
    }

    deinit {
        readSource?.cancel()   // fd は cancel ハンドラで閉じる
        exitSource?.cancel()
    }
}

/// PTY への書き込みの待ち行列。すべて ioQueue の上で動く
final class PTYWriter {
    let fd: Int32
    let queue: DispatchQueue
    private var pending: [UInt8] = []
    private var offset = 0
    private var source: DispatchSourceWrite?
    private var sourceRunning = false
    private var closed = false

    init(fd: Int32, queue: DispatchQueue) { self.fd = fd; self.queue = queue }

    var pendingCount: Int { pending.count - offset }

    func enqueue(_ bytes: [UInt8]) {
        guard !closed else { return }
        if offset > 0 && offset == pending.count { pending.removeAll(keepingCapacity: true); offset = 0 }
        pending += bytes
        flush()
    }

    /// 書けるだけ書く。書けなければ書ける知らせを待つ
    private func flush() {
        while offset < pending.count {
            let n = pending[offset...].withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n > 0 { offset += n; continue }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { waitWritable(); return }
            // 子が居なくなった（EIO など）: 送れないので捨てる
            pending.removeAll(); offset = 0
            break
        }
        pending.removeAll(keepingCapacity: true); offset = 0
        if sourceRunning { source?.suspend(); sourceRunning = false }
    }

    private func waitWritable() {
        if source == nil {
            let ws = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
            ws.setEventHandler { [weak self] in self?.flush() }
            source = ws
            ws.resume(); sourceRunning = true
            return
        }
        if !sourceRunning { source?.resume(); sourceRunning = true }
    }

    /// 書き込みを止め、ソースの後始末が済んでから then を呼ぶ（fd はそこで閉じる）。ioQueue の上で呼ぶ
    func close(then: @escaping () -> Void) {
        closed = true
        pending.removeAll(); offset = 0
        guard let s = source else { then(); return }
        s.setCancelHandler(handler: then)
        if !sourceRunning { s.resume() }   // 止めたまま cancel・解放すると落ちる
        s.cancel()
        source = nil; sourceRunning = false
    }
}
