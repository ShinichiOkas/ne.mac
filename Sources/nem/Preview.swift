import AppKit
import WebKit
import NemCore

/// プレビューの窓（Markdown など）。モードの preview が作る HTML を WebKit で出し、打つと追従する
final class PreviewWindow: NSObject, WKNavigationDelegate, NSWindowDelegate {
    let buffer: Buffer
    unowned let editor: Editor
    let window: NSWindow
    let web: WKWebView
    private var lastTick = -1
    private var pending: DispatchWorkItem?
    private var scrollY: Double = 0
    /// 読み込みが終わった回数（検証用）
    private(set) var loads = 0
    var onClose: (() -> Void)?

    init(editor: Editor, buffer: Buffer, beside: NSWindow?) {
        self.editor = editor
        self.buffer = buffer
        let conf = WKWebViewConfiguration()
        web = WKWebView(frame: .zero, configuration: conf)
        let size = beside?.frame.size ?? NSSize(width: 800, height: 700)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        window.contentView = web
        window.title = "Preview: \(buffer.name)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        if let b = beside { window.setFrameOrigin(NSPoint(x: b.frame.maxX + 8, y: b.frame.minY)) } else { window.center() }
        window.orderFront(nil)
        update(force: true)
    }

    /// 中身が変われば少し待ってから作り直す（打っているあいだは 0.25 秒ごと）
    func update(force: Bool = false) {
        guard force || buffer.changeTick != lastTick else { return }
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.render() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (force ? 0 : 0.25), execute: w)
    }

    private func render() {
        lastTick = buffer.changeTick
        let html: String
        do { html = try editor.previewHTML(buffer) ?? "<p>このモードにはプレビューがありません</p>" }
        catch { html = "<pre>\((error as? EditorError)?.message ?? "\(error)")</pre>" }
        // 位置を保って読み直す
        web.evaluateJavaScript("window.scrollY") { [weak self] y, _ in
            guard let self else { return }
            self.scrollY = (y as? Double) ?? 0
            self.web.loadHTMLString(html, baseURL: URL(fileURLWithPath: self.buffer.defaultDirectory + "/"))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loads += 1
        if scrollY > 0 { webView.evaluateJavaScript("window.scrollTo(0, \(scrollY))") }
    }

    /// リンクは既定のブラウザで開く（プレビューの中では移らない）
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    /// 検証用: 表示を PNG に書く
    func snapshot(to url: URL, done: @escaping () -> Void) {
        // 読み込みが終わるまで待つ（最大 5 秒）
        if loads == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self else { return }
                self.waited += 0.2
                if self.waited < 5 { self.snapshot(to: url, done: done) } else { print("preview: 読み込みが終わらない"); self.takeImage(url, done) }
            }
            return
        }
        web.evaluateJavaScript("document.body.innerText.length") { n, _ in print("preview text length: \(n ?? "nil")") }
        takeImage(url, done)
    }
    private var waited: Double = 0

    private func takeImage(_ url: URL, _ done: @escaping () -> Void) {
        web.takeSnapshot(with: nil) { image, _ in
            if let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            done()
        }
    }
}
