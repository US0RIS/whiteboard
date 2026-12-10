import Cocoa
import WebKit

/// A real browser view that sits exactly over a browser window drawn on the board.
/// The board tells us where it is and how far it is zoomed; we report the page's
/// address, title and history back so the window's toolbar stays in sync.
final class WebPane: NSView {
    let id: String
    let web: WKWebView
    var requested = ""
    private var observers: [NSKeyValueObservation] = []
    private weak var host: BoardViewController?

    init(id: String, configuration: WKWebViewConfiguration, host: BoardViewController) {
        self.id = id
        self.host = host
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.white.cgColor

        web.frame = bounds
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = host
        web.uiDelegate = host
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = false
        if #available(macOS 13.3, *) { web.isInspectable = true }
        addSubview(web)

        let notify: () -> Void = { [weak self] in
            guard let self else { return }
            self.host?.reportPane(self)
        }
        observers = [
            web.observe(\.url, options: [.new]) { _, _ in notify() },
            web.observe(\.title, options: [.new]) { _, _ in notify() },
            web.observe(\.canGoBack, options: [.new]) { _, _ in notify() },
            web.observe(\.canGoForward, options: [.new]) { _, _ in notify() },
            web.observe(\.isLoading, options: [.new]) { _, _ in notify() }
        ]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    func load(_ address: String) {
        requested = address
        guard let url = URL(string: address) else { return }
        web.load(URLRequest(url: url))
    }

    func teardown() {
        observers.forEach { $0.invalidate() }
        observers = []
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }
}
