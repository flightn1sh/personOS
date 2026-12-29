import AppKit
import WebKit

final class Dashboard: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let browser: WKWebView
    private let endpoint: URL

    init(_ settings: Settings) {
        endpoint = settings.PERSONOS_API_URL.appendingPathComponent("")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Only attach session credentials to the configured API's own main page.
        let literal = try! JSONEncoder().encode([endpoint.absoluteString, settings.PERSONOS_TOKEN])
        let args = String(decoding: literal, as: UTF8.self)
        let script = "((url,key)=>{if(location.href===url)sessionStorage.setItem('access',key)})(...\(args))"
        config.userContentController.addUserScript(WKUserScript(source: script,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        browser = WKWebView(frame: .zero, configuration: config)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 530, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "personOS"
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.center()
        browser.navigationDelegate = self
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        browser.load(URLRequest(url: endpoint))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url == endpoint ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        webView.stopLoading()
    }
}
