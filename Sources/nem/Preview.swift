import AppKit
import WebKit
import NemCore

/// プレビューの窓（Markdown など）。モードの preview が作る HTML を WebKit で出し、打つと追従する
final class PreviewWindow: NSObject, WKNavigationDelegate, NSWindowDelegate, WKURLSchemeHandler {
    let buffer: Buffer
    unowned let editor: Editor
    let window: NSWindow
    let web: WKWebView
    private var lastTick = -1
    private var pending: DispatchWorkItem?
    private var scrollY: Double = 0
    private var base = PreviewPolicy.baseURL(directory: "/")
    /// 外へ開く処理（撮影のときは開かずに知らせる）。渡るのは PreviewPolicy.openTarget が許したものだけ
    var openExternally: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// 弱い参照で包む（WKWebViewConfiguration は scheme handler を強く持つので、窓との循環を作らない）
    private final class SchemeProxy: NSObject, WKURLSchemeHandler {
        weak var owner: PreviewWindow?
        func webView(_ w: WKWebView, start task: WKURLSchemeTask) { owner?.webView(w, start: task) ?? task.didFailWithError(URLError(.cancelled)) }
        func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}
    }
    /// 読み込みが終わった回数（検証用）
    private(set) var loads = 0
    var onClose: (() -> Void)?

    init(editor: Editor, buffer: Buffer, beside: NSWindow?) {
        self.editor = editor
        self.buffer = buffer
        let conf = WKWebViewConfiguration()
        // 頁の基準の場所は nem-preview://local/<ディレクトリ>/。相対の参照は画像と CSS だけを返す（S-31）
        let proxy = SchemeProxy()
        conf.setURLSchemeHandler(proxy, forURLScheme: PreviewPolicy.scheme)
        // 頁の JS は走らせない（作る HTML に script は無い。javascript: のリンクを押しても何も起こさない。evaluateJavaScript は効く）
        conf.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: .zero, configuration: conf)
        let size = beside?.frame.size ?? NSSize(width: 800, height: 700)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        proxy.owner = self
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
            self.base = PreviewPolicy.baseURL(directory: self.buffer.defaultDirectory)
            self.web.loadHTMLString(html, baseURL: self.base)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loads += 1
        if scrollY > 0 { webView.evaluateJavaScript("window.scrollTo(0, \(scrollY))") }
    }

    /// 文書の中への移動（脚注・見出しの #…）はプレビューの中で移り、ほかのリンクはプレビューの中で移らずに既定のアプリ・ブラウザで開く。
    /// 開くのは http・https・mailto と、実行されない種類のローカルのファイルだけ（S-31。ほかは何もしない）
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url, !Editor.isSameDocumentLink(url, base: base) {
            if let target = PreviewPolicy.openTarget(url) { openExternally(target) } else { refused(url) }
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    /// 開かなかったリンク（撮影のときだけ知らせる）
    var refused: (URL) -> Void = { _ in }

    /// 相対の参照: 画像と CSS だけをファイルから返す（ほかは返さない）
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let path = PreviewPolicy.localPath(url), let mime = PreviewPolicy.resourceMIME(path: path),
              let data = FileManager.default.contents(atPath: path) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: mime == "text/css" ? "utf-8" : nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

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
        // 検証用: NEM_PREVIEW_CLICK=CSS の選び方。そのリンクを押してから撮り、スクロールの位置と外へ開こうとした先を出す
        guard let selector = ProcessInfo.processInfo.environment["NEM_PREVIEW_CLICK"] else { takeImage(url, done); return }
        openExternally = { print("preview open external: \($0.absoluteString)") }
        refused = { print("preview refused: \($0.absoluteString)") }
        let quoted = (try? JSONSerialization.data(withJSONObject: selector, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        web.evaluateJavaScript("document.querySelector(\(quoted)).click()") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.web.evaluateJavaScript("window.scrollY") { y, _ in
                    print("preview scrollY after click: \(y ?? "nil")")
                    self?.takeImage(url, done)
                }
            }
        }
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
