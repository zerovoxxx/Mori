import Foundation
import MoriCore
import WebKit

/// A local, nonpersistent WebKit context collects the browser facts used by Net.Coffee.
/// No website document, tracking scripts, credentials, or session-reporting code is loaded.
@MainActor
final class CoffeeBrowserProbe: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView?
    private var navigation: WKNavigation?
    private var completion: CheckedContinuation<CoffeeResult<CoffeeBrowserSnapshot>, Never>?
    private var timeout: Task<Void, Never>?
    private var identifier = ""
    private var phase = "载入浏览器环境"

    func inspect() async -> CoffeeResult<CoffeeBrowserSnapshot> {
        cancel()
        let requestID = UUID().uuidString
        identifier = requestID
        phase = "载入浏览器环境"
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: .failure("浏览器检测已取消")); return }
                completion = continuation
                let view: WKWebView
                if let webView { view = webView }
                else {
                    let configuration = WKWebViewConfiguration()
                    configuration.websiteDataStore = .nonPersistent()
                    view = WKWebView(frame: .zero, configuration: configuration)
                    webView = view
                }
                view.configuration.userContentController.add(self, name: "coffee")
                view.navigationDelegate = self
                let html = "<!doctype html><html><meta charset='utf-8'><body><script>const probeID = '"
                    + identifier + "';" + Self.script + "</script></body></html>"
                navigation = view.loadHTMLString(html, baseURL: CoffeeInspector.sourceURL)
                timeout = Task { [weak self] in
                    // Allow WebKit's first process launch in addition to the site's 5s ICE collection.
                    do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                    guard let self else { return }
                    self.finish(.failure("浏览器检测超时（\(self.phase)），请重新检测"))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.identifier == requestID else { return }
                self?.cancel()
            }
        }
    }

    func cancel() { finish(.failure("浏览器检测已取消")) }

    private func finish(_ result: CoffeeResult<CoffeeBrowserSnapshot>) {
        guard completion != nil else { return }
        identifier = ""
        navigation = nil
        timeout?.cancel()
        timeout = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "coffee")
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.loadHTMLString("", baseURL: nil)
        let pending = completion
        completion = nil
        pending?.resume(returning: result)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], body["id"] as? String == identifier else { return }
        if let phase = body["phase"] as? String { self.phase = phase; return }
        if body["error"] != nil { finish(.failure("浏览器检测脚本无法执行")); return }
        guard let payload = body["result"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: payload),
              data.count < 65_536,
              let result = try? JSONDecoder().decode(CoffeeBrowserSnapshot.self, from: data) else { return }
        finish(.success(result))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if self.webView === webView, self.navigation === navigation { phase = "等待浏览器检测结果" }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, self.navigation === navigation else { return }
        finish(.failure("无法建立浏览器检测环境"))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, self.navigation === navigation else { return }
        finish(.failure("浏览器检测环境加载失败"))
    }

    // Same STUN servers, candidate extraction, canvas contents and hash function as
    // the inspected Net.Coffee script. Risk decisions remain in CoffeeRules.
    static let script = #"""
    window.addEventListener('error', function () {
      window.webkit.messageHandlers.coffee.postMessage({id: probeID, error: true});
    });
    window.addEventListener('unhandledrejection', function () {
      window.webkit.messageHandlers.coffee.postMessage({id: probeID, error: true});
    });
    (async function () {
      window.webkit.messageHandlers.coffee.postMessage({id: probeID, phase: '读取浏览器信息'});
      function hash(text) {
        let result = 0;
        for (let i = 0; i < text.length; i++) result = ((result << 5) - result + text.charCodeAt(i)) | 0;
        return (result >>> 0).toString(16).toUpperCase();
      }
      const result = {
        candidates: [], timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone || '未知',
        offsetMinutes: -new Date().getTimezoneOffset(),
        languages: Array.from(navigator.languages || [navigator.language]),
        platform: navigator.platform || '未知', userAgent: navigator.userAgent,
        cookiesEnabled: navigator.cookieEnabled, touchPoints: navigator.maxTouchPoints || 0,
        doNotTrack: navigator.doNotTrack === '1' ? '已开启' : navigator.doNotTrack === '0' ? '已关闭' : '未设置',
        networkType: '不支持检测', webglRenderer: '不支持', canvasHash: '不支持', webglHash: '不支持',
        webRTCError: null
      };
      const connection = navigator.connection || navigator.mozConnection || navigator.webkitConnection;
      if (connection) result.networkType = connection.effectiveType || connection.type || '未知';
      try {
        const gl = document.createElement('canvas').getContext('webgl');
        if (gl) {
          const info = gl.getExtension('WEBGL_debug_renderer_info');
          const vendor = info ? gl.getParameter(info.UNMASKED_VENDOR_WEBGL) : '';
          const renderer = info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : '';
          if (renderer) result.webglRenderer = renderer;
          result.webglHash = hash(vendor + '~' + renderer + '~' + gl.getParameter(gl.VERSION) + '~' + gl.getParameter(gl.SHADING_LANGUAGE_VERSION));
        }
      } catch (_) {}
      try {
        const canvas = document.createElement('canvas');
        canvas.width = 200; canvas.height = 50;
        const ctx = canvas.getContext('2d');
        ctx.textBaseline = 'top'; ctx.font = '14px Arial'; ctx.fillStyle = '#f60';
        ctx.fillRect(50, 0, 100, 50); ctx.fillStyle = '#069'; ctx.fillText('net.coffee', 2, 15);
        ctx.fillStyle = 'rgba(102,204,0,0.7)'; ctx.fillText('canvas fp', 4, 30);
        result.canvasHash = hash(canvas.toDataURL());
      } catch (_) {}
      let peer;
      window.webkit.messageHandlers.coffee.postMessage({id: probeID, phase: '收集 WebRTC 候选'});
      try {
        peer = new RTCPeerConnection({iceServers: [
          {urls: 'stun:stun.l.google.com:19302'}, {urls: 'stun:stun.cloudflare.com:3478'}
        ]});
        const candidates = new Set();
        peer.createDataChannel('');
        await new Promise(async function (resolve, reject) {
          const timer = setTimeout(resolve, 5000);
          peer.onicecandidate = function (event) {
            if (!event.candidate) { clearTimeout(timer); resolve(); return; }
            const text = event.candidate.candidate;
            const v4 = text.match(/([0-9]{1,3}\.){3}[0-9]{1,3}/);
            if (v4 && !v4[0].startsWith('0.') && !v4[0].startsWith('127.')) candidates.add(v4[0]);
            const v6 = text.match(/([a-f0-9]{1,4}:){2,7}[a-f0-9]{1,4}/i);
            if (v6) candidates.add(v6[0]);
          };
          try { await peer.setLocalDescription(await peer.createOffer()); }
          catch (error) { clearTimeout(timer); reject(error); }
        });
        result.candidates = Array.from(candidates);
      } catch (_) { result.webRTCError = 'WebRTC 检测不可用'; }
      finally { if (peer) peer.close(); }
      window.webkit.messageHandlers.coffee.postMessage({id: probeID, result: result});
    })();
    """#
}
