import Foundation
import MoriCore
import WebKit

/// Single-instance non-persistent WKWebView probe stripped of WebRTC.
/// Collects UA/Client Hints, 4x4 WebGL shader readback + software renderer check,
/// 96x32 Canvas 2D check + FNV-1a checksum, audio output devices, timezone & languages in <1s (8s cap).
@MainActor
final class BrowserRenderProbe: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView?
    private var navigation: WKNavigation?
    private var completion: CheckedContinuation<ProbeOutcome<BrowserRenderSnapshot>, Never>?
    private var timeout: Task<Void, Never>?
    private var identifier = ""
    private var phase = "载入浏览器环境"

    func inspect() async -> ProbeOutcome<BrowserRenderSnapshot> {
        cancel()
        let requestID = UUID().uuidString
        identifier = requestID
        phase = "载入浏览器环境"
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: .failure("浏览器环境检测已取消"))
                    return
                }
                completion = continuation
                let view: WKWebView
                if let webView {
                    view = webView
                } else {
                    let configuration = WKWebViewConfiguration()
                    configuration.websiteDataStore = .nonPersistent()
                    view = WKWebView(frame: CGRect(x: 0, y: 0, width: 120, height: 60), configuration: configuration)
                    webView = view
                }
                view.configuration.userContentController.add(self, name: "moriRender")
                view.navigationDelegate = self
                let html = "<!doctype html><html><meta charset='utf-8'><body><script>const probeID = '"
                    + identifier + "';" + Self.script + "</script></body></html>"
                navigation = view.loadHTMLString(html, baseURL: nil)
                timeout = Task { [weak self] in
                    do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
                    guard let self, self.identifier == requestID else { return }
                    self.finish(.failure("浏览器环境检测超时（\(self.phase)），请重新检测"))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.identifier == requestID else { return }
                self?.cancel()
            }
        }
    }

    func cancel() {
        finish(.failure("浏览器环境检测已取消"))
    }

    private func finish(_ result: ProbeOutcome<BrowserRenderSnapshot>) {
        guard completion != nil else { return }
        identifier = ""
        navigation = nil
        timeout?.cancel()
        timeout = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "moriRender")
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.loadHTMLString("", baseURL: nil)
        let pending = completion
        completion = nil
        pending?.resume(returning: result)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], body["id"] as? String == identifier else { return }
        if let phase = body["phase"] as? String {
            self.phase = phase
            return
        }
        if body["error"] != nil {
            finish(.failure("浏览器环境检测异常，请重新检测"))
            return
        }
        guard let payload = body["result"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: payload),
              data.count < 65_536,
              let snapshot = try? JSONDecoder().decode(BrowserRenderSnapshot.self, from: data) else {
            finish(.failure("未获取到有效的浏览器检测结果，请重试"))
            return
        }
        finish(.success(snapshot))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if self.webView === webView, self.navigation === navigation {
            phase = "等待浏览器绘图结果"
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, self.navigation === navigation else { return }
        finish(.failure("无法开始浏览器图形测试，请重新检测"))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView, self.navigation === navigation else { return }
        finish(.failure("无法载入浏览器测试页面，请重新检测"))
    }

    /// Lightweight, zero-WebRTC local diagnostic script: UA/Client Hints + 4x4 WebGL #115dc9 shader + 96x32 Canvas 2D FNV-1a + Audio.
    static let script = #"""
    window.addEventListener('error', function () {
      window.webkit.messageHandlers.moriRender.postMessage({id: probeID, error: true});
    });
    window.addEventListener('unhandledrejection', function () {
      window.webkit.messageHandlers.moriRender.postMessage({id: probeID, error: true});
    });
    (async function () {
      window.webkit.messageHandlers.moriRender.postMessage({id: probeID, phase: '正在检查浏览器环境'});
      function fnv1a(bytes) {
        let h = 2166136261;
        for (let i = 0; i < bytes.length; i++) h = Math.imul(h ^ bytes[i], 16777619) >>> 0;
        return h.toString(16).padStart(8, '0').toUpperCase();
      }
      function textHash(text) {
        let h = 2166136261;
        for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619) >>> 0;
        return h.toString(16).padStart(8, '0').toUpperCase();
      }
      const ch = navigator.userAgentData || null;
      const result = {
        timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone || '',
        offsetMinutes: -new Date().getTimezoneOffset(),
        languages: Array.from(navigator.languages || [navigator.language || '']).filter(Boolean),
        platform: navigator.platform || '',
        userAgent: navigator.userAgent || '',
        clientHintsPlatform: ch ? (ch.platform || null) : null,
        clientHintsMobile: ch ? Boolean(ch.mobile) : null,
        clientHintsBrands: ch && Array.isArray(ch.brands) ? ch.brands.map(b => b.brand + '/' + b.version) : [],
        cookiesEnabled: Boolean(navigator.cookieEnabled),
        doNotTrack: navigator.doNotTrack === '1' ? '已开启' : navigator.doNotTrack === '0' ? '已关闭' : '未设置',
        touchPoints: navigator.maxTouchPoints || 0,
        screenWidth: screen.width || 0,
        screenHeight: screen.height || 0,
        colorDepth: screen.colorDepth || 0,
        pixelRatio: window.devicePixelRatio || 1,
        webglState: 'unavailable',
        webglVendor: '',
        webglRenderer: '',
        webglVersion: '',
        webglHash: '',
        canvasState: 'unavailable',
        canvasHash: '',
        audioState: 'unavailable',
        audioLabels: []
      };
      try {
        const canvas = document.createElement('canvas');
        canvas.width = 96; canvas.height = 32;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        if (ctx) {
          ctx.fillStyle = 'rgb(17,93,201)';
          ctx.fillRect(0, 0, 96, 32);
          const sample = ctx.getImageData(0, 0, 1, 1).data;
          const ok = sample[0] === 17 && sample[1] === 93 && sample[2] === 201 && sample[3] === 255;
          ctx.font = '14px sans-serif';
          ctx.fillStyle = '#fff';
          ctx.fillText('Render check 0123', 3, 21);
          const pixels = ctx.getImageData(0, 0, 96, 32).data;
          result.canvasState = ok ? 'passed' : 'failed';
          result.canvasHash = fnv1a(pixels);
        }
      } catch (_) { result.canvasState = 'blocked'; }

      for (const kind of ['webgl2', 'webgl']) {
        let gl;
        try {
          const canvas = document.createElement('canvas');
          canvas.width = 4; canvas.height = 4;
          gl = canvas.getContext(kind, { antialias: false, preserveDrawingBuffer: true });
          if (!gl) continue;
          const debug = gl.getExtension('WEBGL_debug_renderer_info');
          const vendor = String(gl.getParameter(debug ? debug.UNMASKED_VENDOR_WEBGL : gl.VENDOR) || '').slice(0, 256);
          const renderer = String(gl.getParameter(debug ? debug.UNMASKED_RENDERER_WEBGL : gl.RENDERER) || '').slice(0, 512);
          const version = String(gl.getParameter(gl.VERSION) || '').slice(0, 256);
          result.webglVendor = vendor;
          result.webglRenderer = renderer;
          result.webglVersion = version;
          result.webglHash = textHash(vendor + '~' + renderer + '~' + version);
          const program = gl.createProgram();
          const shaders = [];
          const vertex = kind === 'webgl2'
            ? '#version 300 es\nin vec2 position;void main(){gl_Position=vec4(position,0.0,1.0);}'
            : 'attribute vec2 position;void main(){gl_Position=vec4(position,0.0,1.0);}';
          const fragment = kind === 'webgl2'
            ? '#version 300 es\nprecision mediump float;out vec4 color;void main(){color=vec4(17.0/255.0,93.0/255.0,201.0/255.0,1.0);}'
            : 'precision mediump float;void main(){gl_FragColor=vec4(17.0/255.0,93.0/255.0,201.0/255.0,1.0);}';
          for (const pair of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
            const shader = gl.createShader(pair[0]);
            shaders.push(shader);
            gl.shaderSource(shader, pair[1]);
            gl.compileShader(shader);
            if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error('shader compile failed');
            gl.attachShader(program, shader);
          }
          gl.linkProgram(program);
          if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error('shader link failed');
          gl.useProgram(program);
          const buf = gl.createBuffer();
          gl.bindBuffer(gl.ARRAY_BUFFER, buf);
          gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
          const loc = gl.getAttribLocation(program, 'position');
          gl.enableVertexAttribArray(loc);
          gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
          gl.viewport(0, 0, 4, 4);
          gl.disable(gl.DITHER);
          gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
          const pixels = new Uint8Array(64);
          gl.readPixels(0, 0, 4, 4, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
          const expected = [17, 93, 201, 255];
          const ok = gl.getError() === gl.NO_ERROR && pixels.every((v, i) => Math.abs(v - expected[i % 4]) <= 2);
          result.webglState = ok ? 'passed' : (result.canvasState === 'blocked' ? 'readback_blocked' : 'failed');
          gl.deleteBuffer(buf);
          for (const s of shaders) gl.deleteShader(s);
          gl.deleteProgram(program);
        } catch (_) {
          if (gl) result.webglState = 'failed';
        } finally {
          try { if (gl) { const ext = gl.getExtension('WEBGL_lose_context'); if (ext) ext.loseContext(); } } catch (_) {}
        }
        if (gl) break;
      }

      try {
        if (navigator.mediaDevices && navigator.mediaDevices.enumerateDevices) {
          const devices = await Promise.race([
            navigator.mediaDevices.enumerateDevices(),
            new Promise(resolve => setTimeout(() => resolve([]), 500))
          ]);
          result.audioLabels = devices
            .filter(d => d.kind === 'audiooutput' && d.label)
            .slice(0, 8)
            .map(d => String(d.label).slice(0, 128));
          result.audioState = result.audioLabels.length ? 'observed' : 'permission_required';
        }
      } catch (_) { result.audioState = 'unavailable'; }

      window.webkit.messageHandlers.moriRender.postMessage({id: probeID, result: result});
    })();
    """#
}
