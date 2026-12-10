import Cocoa
import WebKit

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Avoids a retain cycle between WKUserContentController and the view controller.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class BoardViewController: NSViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let storage = Storage()
    private(set) var board: WKWebView!
    private var panes: [String: WebPane] = [:]
    private var paneOrder: [String] = []

    /// Shared by every browser window, so sign-ins and cookies persist between launches.
    private lazy var paneConfiguration: WKWebViewConfiguration = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        return config
    }()

    // MARK: - Setup

    override func loadView() {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        root.wantsLayer = true

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(AppSchemeHandler(storage: storage), forURLScheme: AppSchemeHandler.scheme)
        config.userContentController.add(WeakScriptHandler(self), name: "wb")
        config.preferences.isElementFullscreenEnabled = true

        let web = WKWebView(frame: root.bounds, configuration: config)
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsMagnification = false
        if #available(macOS 13.3, *) { web.isInspectable = true }
        root.addSubview(web)

        board = web
        view = root
        storage.backupBoard()
        loadBoardPage()
    }

    private func loadBoardPage() {
        board.load(URLRequest(url: URL(string: "\(AppSchemeHandler.scheme)://app/index.html")!))
    }

    @objc func reloadBoard(_ sender: Any?) {
        flushSave { [weak self] in
            guard let self else { return }
            self.removeAllPanes()
            self.loadBoardPage()
        }
    }

    /// Asks the page to save, then waits for the files to be written.
    func flushSave(_ done: @escaping () -> Void) {
        var finished = false
        let finish = { [weak self] in
            if finished { return }
            finished = true
            self?.storage.flush()
            done()
        }
        board.callAsyncJavaScript("if (typeof save === 'function') { await save(); } return true;", arguments: [:], in: nil, in: .page) { _ in
            DispatchQueue.main.async { finish() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { finish() }
    }

    // MARK: - Messages from the board

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "save":
            let boardJSON = body["board"] as? String ?? ""
            var changed: [(String, String)] = []
            if let list = body["assets"] as? [[Any]] {
                for pair in list where pair.count == 2 {
                    if let id = pair[0] as? String, let json = pair[1] as? String { changed.append((id, json)) }
                }
            }
            let keep = body["keep"] as? [String]
            if !boardJSON.isEmpty { storage.save(board: boardJSON, assets: changed, keep: keep) }

        case "download":
            saveDownload(name: body["name"] as? String ?? "download", base64: body["b64"] as? String ?? "")

        case "webs":
            applyWebs(body["items"] as? [[String: Any]] ?? [])

        case "webCmd":
            guard let id = body["id"] as? String, let pane = panes[id] else { return }
            switch (body["cmd"] as? String) ?? "" {
            case "back": pane.web.goBack()
            case "forward": pane.web.goForward()
            case "reload": pane.web.reload()
            default: break
            }

        case "openExternal":
            if let s = body["url"] as? String, let url = URL(string: s) { NSWorkspace.shared.open(url) }

        default:
            break
        }
    }

    private func saveDownload(name: String, base64: String) {
        guard let data = Data(base64Encoded: base64), let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
    }

    // MARK: - Browser windows

    private func number(_ value: Any?) -> CGFloat {
        CGFloat((value as? NSNumber)?.doubleValue ?? 0)
    }

    private func applyWebs(_ items: [[String: Any]]) {
        var live = Set<String>()
        var order: [String] = []
        for item in items {
            guard let id = item["id"] as? String else { continue }
            live.insert(id)
            order.append(id)

            let pane: WebPane
            if let existing = panes[id] {
                pane = existing
            } else {
                pane = WebPane(id: id, configuration: paneConfiguration, host: self)
                panes[id] = pane
                view.addSubview(pane, positioned: .above, relativeTo: nil)
            }

            let address = item["url"] as? String ?? ""
            let visible = (item["visible"] as? NSNumber)?.boolValue ?? false
            let rect = NSRect(x: number(item["x"]), y: number(item["y"]), width: number(item["w"]), height: number(item["h"]))
            let zoom = max(0.2, min(8, number(item["zoom"])))

            pane.isHidden = !visible || rect.width < 4 || rect.height < 4
            if !pane.isHidden {
                if pane.frame != rect { pane.frame = rect }
                if abs(pane.web.pageZoom - zoom) > 0.0005 { pane.web.pageZoom = zoom }
                pane.layer?.cornerRadius = min(12 * zoom, 14)
            }
            if !address.isEmpty, address != pane.requested, address != pane.web.url?.absoluteString {
                pane.load(address)
            }
        }

        for (id, pane) in panes where !live.contains(id) {
            pane.teardown()
            pane.removeFromSuperview()
            panes[id] = nil
        }

        if order != paneOrder {
            paneOrder = order
            for id in order {
                if let pane = panes[id] { view.addSubview(pane, positioned: .above, relativeTo: nil) }
            }
        }
    }

    private func removeAllPanes() {
        for pane in panes.values {
            pane.teardown()
            pane.removeFromSuperview()
        }
        panes = [:]
        paneOrder = []
    }

    func reportPane(_ pane: WebPane) {
        let address = pane.web.url?.absoluteString ?? ""
        if !address.isEmpty { pane.requested = address }
        let info: [String: Any] = [
            "id": pane.id,
            "url": address,
            "title": pane.web.title ?? "",
            "canBack": pane.web.canGoBack,
            "canFwd": pane.web.canGoForward,
            "loading": pane.web.isLoading
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: info),
              let json = String(data: data, encoding: .utf8) else { return }
        board.evaluateJavaScript("window.__nativeWeb && window.__nativeWeb(\(json))", completionHandler: nil)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if webView === board,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           !["whiteboard", "about", "blob", "data"].contains(scheme),
           navigationAction.targetFrame?.isMainFrame ?? true {
            // Links clicked on the board itself open in the default browser.
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === board {
            removeAllPanes()
            loadBoardPage()
        } else {
            webView.reload()
        }
    }

    // MARK: - WKDownloadDelegate (files downloaded inside browser windows go to ~/Downloads)

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        let name = suggestedFilename.isEmpty ? "download" : suggestedFilename
        var destination = folder.appendingPathComponent(name)
        let base = destination.deletingPathExtension().lastPathComponent
        let ext = destination.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        completionHandler(destination)
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            if webView === board {
                if let url = navigationAction.request.url { NSWorkspace.shared.open(url) }
            } else {
                // Links that would open a new tab load in the same browser window.
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = !parameters.allowsDirectories
        guard let window = view.window else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
            return
        }
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Whiteboard"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = view.window {
            alert.beginSheetModal(for: window) { _ in completionHandler() }
        } else {
            alert.runModal()
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Whiteboard"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window = view.window {
            alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
    }
}
