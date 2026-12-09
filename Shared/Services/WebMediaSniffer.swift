#if os(macOS)
import AppKit
import WebKit

/// Видеопоток, замеченный на странице.
struct SniffedMedia: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case hls = "HLS", dash = "DASH", file = "Файл" }

    var url: URL
    var kind: Kind
    var pageURL: URL
    var id: String { url.absoluteString }

    var shortName: String {
        let name = url.deletingPathExtension().lastPathComponent
        return "\(url.host ?? "") · \(name.prefix(40))"
    }

    static func kind(of url: URL) -> Kind? {
        let ext = url.pathExtension.lowercased()
        let path = url.path.lowercased()
        if ext == "m3u8" || path.contains(".m3u8") { return .hls }
        if ext == "mpd" || path.contains(".mpd") { return .dash }
        if ["mp4", "m4v", "mov", "webm", "mkv"].contains(ext) { return .file }
        return nil
    }
}

/// Открывает страницу в WKWebView и отслеживает, какие видеопотоки запрашивает плеер.
/// Используется для сайтов, которые yt-dlp не знает. Защищённые DRM потоки не обходятся —
/// только определяются, чтобы честно сообщить пользователю.
@MainActor
@Observable
final class WebMediaSniffer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let userAgent = FileDownloader.userAgent

    let webView: WKWebView
    private(set) var media: [SniffedMedia] = []
    private(set) var drmDetected = false
    private(set) var pageTitle: String?
    private(set) var currentURL: URL?
    private(set) var isLoading = false

    @ObservationIgnored private var offscreenWindow: NSWindow?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // логины из встроенного браузера сохраняются
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController = controller
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        webView.customUserAgent = Self.userAgent
        super.init()
        controller.add(WeakHandler(self), name: "fdSniffer")
        webView.navigationDelegate = self
    }

    func load(_ url: URL) {
        media = []
        drmDetected = false
        currentURL = url
        webView.load(URLRequest(url: url))
    }

    /// Автоматический поиск: открывает страницу невидимо, пробует запустить плеер и ждёт потоки.
    func sniff(_ url: URL, timeout: Duration = .seconds(20)) async -> [SniffedMedia] {
        // WebKit надёжнее воспроизводит медиа, когда view находится в окне.
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1280, height: 800),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderBack(nil)
        offscreenWindow = window
        defer {
            webView.stopLoading()
            window.contentView = nil
            window.orderOut(nil)
            offscreenWindow = nil
        }

        load(url)
        let start = ContinuousClock.now
        var lastCount = 0
        var stableSince = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            try? await Task.sleep(for: .milliseconds(700))
            if Task.isCancelled { break }
            _ = try? await webView.evaluateJavaScript("window.__fdTryPlay && window.__fdTryPlay(); true")
            if media.count != lastCount {
                lastCount = media.count
                stableSince = .now
            }
            // Нашли манифест и 3 секунды ничего нового — достаточно.
            if media.contains(where: { $0.kind != .file }) && ContinuousClock.now - stableSince > .seconds(3) { break }
            if !media.isEmpty && ContinuousClock.now - stableSince > .seconds(5) { break }
        }
        return media
    }

    /// cookies сайта в формате Netscape — чтобы yt-dlp качал «как браузер».
    func makeContext(pageURL: URL) async -> PageContext {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        var lines = ["# Netscape HTTP Cookie File"]
        for cookie in cookies {
            let domain = cookie.domain
            let includeSub = domain.hasPrefix(".") ? "TRUE" : "FALSE"
            let expiry = cookie.expiresDate.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
            lines.append([domain, includeSub, cookie.path, cookie.isSecure ? "TRUE" : "FALSE",
                          expiry, cookie.name, cookie.value].joined(separator: "\t"))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fd-cookies-\(UUID().uuidString).txt")
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        return PageContext(pageURL: pageURL, userAgent: Self.userAgent, cookiesFile: file)
    }

    // MARK: - WKScriptMessageHandler

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let urlString = body["url"] as? String
        let pageString = body["page"] as? String
        MainActor.assumeIsolated {
            switch type {
            case "drm":
                drmDetected = true
            case "media":
                guard let urlString, let url = URL(string: urlString), let kind = SniffedMedia.kind(of: url) else { return }
                if media.contains(where: { $0.url == url }) { return }
                let page = pageString.flatMap(URL.init(string:)) ?? currentURL ?? url
                media.append(SniffedMedia(url: url, kind: kind, pageURL: currentURL ?? page))
            default:
                break
            }
        }
    }

    // MARK: - WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        MainActor.assumeIsolated { isLoading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            isLoading = false
            pageTitle = webView.title
            if let url = webView.url { currentURL = url }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { isLoading = false }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { isLoading = false }
    }

    // MARK: - JS

    /// Скрипт следит за сетевыми запросами страницы (fetch, XHR, Resource Timing) и тегами <video>,
    /// сообщая о манифестах HLS/DASH и видеофайлах. Также отмечает использование EME (DRM).
    private static let script = #"""
    (function () {
      if (window.__fdSniffer) return;
      window.__fdSniffer = true;
      const post = (m) => { try { window.webkit.messageHandlers.fdSniffer.postMessage(m); } catch (e) {} };
      const seen = new Set();
      const media = /\.(m3u8|mpd|mp4|m4v|mov|webm|mkv)(\?|#|$)/i;
      function report(u) {
        try {
          if (!u || typeof u !== 'string' || u.startsWith('blob:') || u.startsWith('data:')) return;
          const abs = new URL(u, location.href).href;
          if (seen.has(abs) || !media.test(abs)) return;
          seen.add(abs);
          post({ type: 'media', url: abs, page: location.href });
        } catch (e) {}
      }
      try {
        new PerformanceObserver((list) => list.getEntries().forEach((e) => report(e.name)))
          .observe({ type: 'resource', buffered: true });
      } catch (e) {}
      const origFetch = window.fetch;
      if (origFetch) {
        window.fetch = function (input, init) {
          try { report(typeof input === 'string' ? input : (input && input.url)); } catch (e) {}
          return origFetch.apply(this, arguments);
        };
      }
      const origOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        try { report(String(url)); } catch (e) {}
        return origOpen.apply(this, arguments);
      };
      function scan() {
        document.querySelectorAll('video, audio, source').forEach((el) => report(el.currentSrc || el.src));
        document.querySelectorAll('meta[property="og:video"], meta[property="og:video:url"], meta[property="og:video:secure_url"], meta[name="twitter:player:stream"]')
          .forEach((m) => report(m.content));
      }
      const startObserver = () => {
        scan();
        new MutationObserver(scan).observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ['src'] });
      };
      if (document.documentElement) startObserver(); else document.addEventListener('DOMContentLoaded', startObserver);
      // Определяем DRM (EME / FairPlay), чтобы честно сообщить, что видео защищено.
      if (navigator.requestMediaKeySystemAccess) {
        const orig = navigator.requestMediaKeySystemAccess.bind(navigator);
        navigator.requestMediaKeySystemAccess = function (key, configs) { post({ type: 'drm', key: String(key) }); return orig(key, configs); };
      }
      if (window.WebKitMediaKeys) {
        const Orig = window.WebKitMediaKeys;
        const Wrapped = function (key) { post({ type: 'drm', key: String(key) }); return new Orig(key); };
        Wrapped.isTypeSupported = Orig.isTypeSupported ? Orig.isTypeSupported.bind(Orig) : undefined;
        window.WebKitMediaKeys = Wrapped;
      }
      // Попытка запустить плеер без звука — многие сайты грузят поток только при воспроизведении.
      window.__fdTryPlay = function () {
        document.querySelectorAll('video').forEach((v) => { try { v.muted = true; const p = v.play(); if (p) p.catch(() => {}); } catch (e) {} });
        if (!document.querySelector('video')) {
          const btn = document.querySelector('[class*="play" i]:not(a), [aria-label*="play" i], .vjs-big-play-button, .jw-display-icon-container, .plyr__control--overlaid');
          if (btn && !btn.__fdClicked) { btn.__fdClicked = true; try { btn.click(); } catch (e) {} }
        }
      };
    })();
    """#
}

/// WKUserContentController удерживает обработчик сильной ссылкой — разрываем цикл.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
#endif
