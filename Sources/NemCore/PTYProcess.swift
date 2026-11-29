import Foundation
import Darwin

/// 擬似端末（PTY）の上で動く子プロセス。出力はメインスレッドで受け取る。
public final class PTYProcess {
    public let pid: pid_t
    public let master: Int32
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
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
        rs.setCancelHandler { close(fd) }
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

    public func write(_ bytes: [UInt8]) {
        var off = 0
        var spins = 0
        while off < bytes.count {
            let n = bytes[off...].withUnsafeBufferPointer { Darwin.write(master, $0.baseAddress, $0.count) }
            if n > 0 { off += n; spins = 0 }
            else if errno == EAGAIN || errno == EINTR { spins += 1; if spins > 2000 { break }; usleep(500) }
            else { break }
        }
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
