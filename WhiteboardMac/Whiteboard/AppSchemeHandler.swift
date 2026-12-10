import Foundation
import WebKit

/// Serves the whiteboard page and its saved data at whiteboard://app/…
///   /index.html        → the bundled whiteboard.html
///   /__board.json      → saved boards
///   /__asset/<id>      → one saved image or file
final class AppSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "whiteboard"
    private let storage: Storage
    private var stopped = Set<ObjectIdentifier>()
    private let io = DispatchQueue(label: "whiteboard.scheme", qos: .userInitiated, attributes: .concurrent)

    init(storage: Storage) {
        self.storage = storage
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let key = ObjectIdentifier(urlSchemeTask)
        let path = url.path
        io.async { [weak self] in
            guard let self else { return }
            var data: Data?
            var mime = "application/json"
            if path.isEmpty || path == "/" || path == "/index.html" {
                if let file = Bundle.main.url(forResource: "whiteboard", withExtension: "html") {
                    data = try? Data(contentsOf: file)
                }
                mime = "text/html; charset=utf-8"
            } else if path == "/__board.json" {
                data = self.storage.readBoard()
            } else if path.hasPrefix("/__asset/") {
                data = self.storage.readAsset(String(path.dropFirst("/__asset/".count)))
            }
            DispatchQueue.main.async {
                guard !self.stopped.contains(key) else { self.stopped.remove(key); return }
                let body = data ?? Data()
                let headers = [
                    "Content-Type": mime,
                    "Content-Length": String(body.count),
                    "Cache-Control": "no-store"
                ]
                guard let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    urlSchemeTask.didFailWithError(URLError(.unknown))
                    return
                }
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(body)
                urlSchemeTask.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(urlSchemeTask))
    }
}
