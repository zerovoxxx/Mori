import AppKit
import SwiftUI
import Vision
import XCTest
@testable import MoriCore
@testable import MoriApp

func assertCleanMoriCopy(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
    let compact = text.filter { !$0.isWhitespace }
    let retired = [
        "已掩码", "重检", "外联", "ASN", "权威DNS", "权威侧", "解析器", "采样", "负载均衡节点", "新基准",
        "许可指纹漂移", "指纹不一致", "离线IP表", "离线中国大陆IP表", "映射表", "字段", "接口", "画像", "旁路",
        "2000::/3", "Fake-IP", "STUN", "主实例", "写入权", "身份变化", "待核实", "脚本", "渲染指纹", "白名单",
        "黑名单", "在主窗查看", "尚不能", "极度纯净", "全部健康", "立即启用", "禁止启动", "物理网卡", "等待出口检测",
        "查看当前保护状态并安全启动", "检查代理、出口IP、防泄露与本机环境", "设置目标地区、出口IP与保护对象",
        "模拟异常触发流程", "查看保护状态变化、拦截与恢复记录", "确认急停并锁定", "真实测试会关闭Claude",
    ]
    let matches = retired.filter { compact.localizedCaseInsensitiveContains($0) }
    XCTAssertTrue(matches.isEmpty, "Retired copy \(matches):\n\(text)", file: file, line: line)
    XCTAssertNil(compact.range(of: #"F[1-4]|PX(?:1[0-2]|[1-9])|HTTP[1-5][0-9]{2}|主窗(?!口)"#,
                               options: [.regularExpression, .caseInsensitive]), text, file: file, line: line)
}

private final class PresentationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var valueStorage = 0
    var value: Int { lock.withLock { valueStorage } }
    func increment() { lock.withLock { valueStorage += 1 } }
}

final class EnvironmentGatePresentationTests: XCTestCase {
    @MainActor
    private func makeFixtureModel(transport: NetworkTransport = .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7890)!),
                                  initialState: ProtectionState? = nil,
                                  connection: (() async -> NetworkInspection)? = nil,
                                  nicDNSFailing: Bool = false,
                                  dnsResolvers: [DNSLeakResolver] = [
                                      DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
                                  ],
                                  trustScore: Double = 92,
                                  isResidential: Bool? = true,
                                  isDatacenter: Bool? = false,
                                  useRuntimeConsistency: Bool = false,
                                  targets: [ProcessIdentity] = [],
                                  udpIP: String = "8.8.4.4",
                                  onSTUN: (@Sendable () -> Void)? = nil,
                                  onTrustScoreQuery: (@Sendable () -> Void)? = nil,
                                  onExitProbe: (@Sendable () -> Void)? = nil) throws -> (MoriModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let now = Date()
        var probes = ProtectionProbes()
        probes.connection = connection ?? { NetworkInspection(health: .healthy(interface: transport.summary), transport: transport) }
        if useRuntimeConsistency {
            probes.runtimeConsistency = { _ in
                let exit = ExitObservation(ip: "8.8.4.4", country: "JP")
                return EgressConsistencyObservation(cloudflare: .success(exit), claude: .success(exit))
            }
        }
        probes.exit = { _ in
            onExitProbe?()
            return .known(ExitObservation(ip: "8.8.4.4", country: "JP", timestamp: now))
        }
        probes.processes = { _, _ in
            let url = URL(fileURLWithPath: "/bin/echo")
            let installs = ClaudeInstallations(cliCommands: [url], nativeExecutables: [InstallationDiscovery.canonical(url.path)])
            return (installs, ProcessInspection(targets: targets), LaunchTarget.select(installs))
        }
        probes.auditProbes = GateAuditRunner.Probes(
            consistency: { _ in
                EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.4.4", country: "JP", timestamp: now)),
                    claude: .success(ExitObservation(ip: "8.8.4.4", country: "JP", timestamp: now)),
                    domesticIP: "114.114.114.114"
                )
            },
            ecosystem: { _ in
                EcosystemObservation(
                    endpoints: [
                        EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 85, reachable: true),
                        EcosystemEndpointProbe(host: "api.anthropic.com", httpStatus: 401, milliseconds: 95, reachable: true),
                        EcosystemEndpointProbe(host: "www.anthropic.com", httpStatus: 200, milliseconds: 90, reachable: true),
                    ],
                    serviceIndicator: "none"
                )
            },
            intelligence: { ip, _, _, _ in
                onTrustScoreQuery?()
                return .success(IPIntelligenceData(
                    providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                    country: "Japan", countryCode: "JP", city: "Tokyo",
                    cidr: "8.8.4.0/24",
                    asn: 15169, organization: "Example ISP", timezone: "Asia/Tokyo",
                    trustScore: trustScore, isResidential: isResidential, isDatacenter: isDatacenter,
                    isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
                ))
            },
            dnsLeak: { _ in .success(DNSLeakObservation(resolvers: dnsResolvers)) },
            stun: { transport, force in
                onSTUN?()
                if case .systemHTTPS = transport, !force {
                    return STUNObservation(mode: .skippedSystemHTTPS)
                }
                return STUNObservation(mode: force ? .forcedSystemHTTPS : .autoTunnel,
                                       mappedIPs: [udpIP], respondedServers: ["stun.cloudflare.com:3478"])
            },
            ipv6: {
                HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", device: "en0", ipv6Enabled: false, active: true)])
            },
            nicDNS: {
                HostNICDNSObservation(services: [
                    RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                                      state: .active, staticDNS: nicDNSFailing ? ["223.5.5.5"] : ["1.1.1.1"],
                                      scopedLiveDNS: nicDNSFailing ? ["202.96.128.86"] : ["1.1.1.1"]),
                    RawPhysicalNICDNS(serviceName: "USB LAN", hardwarePort: "USB LAN", device: "en7", priority: 2,
                                      state: .disconnected, staticDNS: []),
                    RawPhysicalNICDNS(serviceName: "Disabled Ethernet", hardwarePort: "Ethernet", device: "en6", priority: 3,
                                      state: .disabled, staticDNS: ["223.5.5.5"]),
                ])
            },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"], desktopLanguages: ["ja-JP"]) },
            hostDevice: { HostDeviceObservation(matchedChineseFonts: [], vmPresent: false, gpuModel: "Apple M3", resolution: "2560x1600", virtualGPUDetected: false) },
            browserRender: {
                .success(BrowserRenderSnapshot(
                    timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                    platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
                    webglState: "passed", webglVendor: "Apple", webglRenderer: "Apple GPU", webglHash: "11223344",
                    canvasState: "passed", canvasHash: "AABBCCDD"
                ))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation(cliInstallationPaths: ["/opt/homebrew/bin/claude"], detectedAuthEnvKeys: []) }
        )
        let store = StateStore(directory: dir)
        if let initialState { try store.save(initialState) }
        let model = MoriModel(store: store, startMonitoring: false, probes: probes)
        return (model, dir)
    }

    @MainActor
    private func renderView<V: View>(_ view: V, width: CGFloat = 1080,
                                     scheme: ColorScheme = .light) throws -> (String, CGImage) {
        _ = NSApplication.shared
        let palette = MoriPalette.resolved(for: scheme)
        let wrapped = view
            .frame(width: width)
            .background(palette.windowBg)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "Failed to render SwiftUI view")
        return (try ocrImage(image), image)
    }

    @MainActor
    private func renderInWindow<V: View>(_ view: V, width: CGFloat = 1080, height: CGFloat = 800,
                                         scheme: ColorScheme = .light) async throws -> (String, CGImage) {
        let window = try await hostInWindow(view, width: width, height: height, scheme: scheme)
        defer { window.close() }
        return try capture(window)
    }

    @MainActor
    private func hostInWindow<V: View>(_ view: V, width: CGFloat, height: CGFloat,
                                       scheme: ColorScheme = .light) async throws -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: width, height: height),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(
            rootView: view
                .frame(width: width, height: height)
                .environment(\.colorScheme, scheme)
        )
        window.orderFrontRegardless()
        window.display()
        try await Task.sleep(nanoseconds: 80_000_000)
        return window
    }

    @MainActor
    private func capture(_ window: NSWindow) throws -> (String, CGImage) {
        let image = try windowImage(window)
        return (try ocrImage(image), image)
    }

    @MainActor
    private func windowImage(_ window: NSWindow, scale: CGFloat = 3) throws -> CGImage {
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        window.display()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.cgImage)
    }

    private func ocrImage(_ image: CGImage) throws -> String {
        var lines: [String] = []
        for y in stride(from: 0, to: image.height, by: 1100) {
            let height = min(1300, image.height - y)
            let band = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height)))
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.customWords = [
                "保护概览", "环境检测", "检测规则", "保护测试", "事件记录", "Claude 网络保护",
                "重新检测", "隐藏 IP", "打开 Net.Coffee", "导出诊断报告", "手动测试 UDP",
                "Cloudflare 出口", "Claude 出口", "环境检测总览", "当前生效 DNS",
                "启动 Claude Desktop", "启动 Claude Code", "触发阻断", "设为阻断后", "网卡 DNS", "保护未开启", "保护已开启", "急停", "均衡模式", "严格模式", "连接状态", "Wi-Fi", "USB LAN", "Net.Coffee",
            ]
            try VNImageRequestHandler(cgImage: band).perform([request])
            lines += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        let text = lines.joined(separator: "\n")
        assertCleanMoriCopy(text)
        return text
    }

    private func meanLuminance(_ image: CGImage) -> Double {
        let width = min(image.width, 64)
        let height = min(image.height, 64)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.5 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            sum += 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return sum / Double(width * height)
    }

    private func norm(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "eno", with: "en0")
            .replacingOccurrences(of: "claude al", with: "claude ai")
            .replacingOccurrences(of: "clouaflare", with: "cloudflare")
            .filter { $0.isLetter || $0.isNumber }
    }

    private func assertContains(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(norm(text).contains(norm(needle)), "Missing rendered text: \(needle)\n--- OCR ---\n\(text)", file: file, line: line)
    }

    @MainActor
    private func assertWindowPhrase(_ phrase: String, firstCapture: String, in window: NSWindow,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        // Small Chinese glyphs can resolve differently across raster sizes. Check the same window at each size.
        var samples = [firstCapture]
        for scale: CGFloat in [2, 4, 5] where !samples.contains(where: { norm($0).contains(norm(phrase)) }) {
            samples.append(try ocrImage(windowImage(window, scale: scale)))
        }
        assertContains(samples.joined(separator: "\n"), phrase, file: file, line: line)
    }

    private func assertExcludes(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(norm(text).contains(norm(needle)), "Unexpected rendered text: \(needle)\n--- OCR ---\n\(text)", file: file, line: line)
    }

    @MainActor
    private func scrollView(in root: NSView) -> NSScrollView? {
        if let scrollView = root as? NSScrollView { return scrollView }
        for child in root.subviews {
            if let match = scrollView(in: child) { return match }
        }
        return nil
    }

    private func backgroundRun(in image: CGImage, atX x: CGFloat, throughY y: CGFloat, scale: CGFloat) throws -> Range<Int> {
        let column = Int(x * scale)
        let row = Int(y * scale)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let seed = try XCTUnwrap(bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
        let runs = pixelRuns(in: image, atX: column) { pixel in
            abs(pixel.redComponent - seed.redComponent) < 0.010 &&
            abs(pixel.greenComponent - seed.greenComponent) < 0.010 &&
            abs(pixel.blueComponent - seed.blueComponent) < 0.010
        }
        return try XCTUnwrap(runs.first { $0.contains(row) }, "Background sample at (\(x), \(y))")
    }

    private func pixelRuns(in image: CGImage, atX x: Int, matching: (NSColor) -> Bool) -> [Range<Int>] {
        let bitmap = NSBitmapImageRep(cgImage: image)
        var runs: [Range<Int>] = []
        var start: Int?
        for y in 0..<image.height {
            let matches = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map(matching) ?? false
            if matches {
                start = start ?? y
            } else if let first = start {
                runs.append(first..<y)
                start = nil
            }
        }
        if let start { runs.append(start..<image.height) }
        return runs
    }

    @MainActor
    private func click(_ window: NSWindow, x: CGFloat, fromTop y: CGFloat) throws {
        let host = try XCTUnwrap(window.contentView)
        let location = host.convert(CGPoint(x: x, y: host.isFlipped ? y : host.bounds.height - y), to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: kind, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            window.sendEvent(event)
        }
    }

    @MainActor
    private func textPoint(
        _ label: String, in window: NSWindow, sidebar: Bool = false, below minimumY: CGFloat = 0
    ) throws -> CGPoint {
        let host = try XCTUnwrap(window.contentView)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.customWords = [label]
        try VNImageRequestHandler(cgImage: windowImage(window)).perform([request])
        let candidates = (request.results ?? []).filter { result in
            (!sidebar || result.boundingBox.midX * host.bounds.width < 214) &&
                (1 - result.boundingBox.midY) * host.bounds.height > minimumY &&
                result.topCandidates(1).first.map { norm($0.string).contains(norm(label)) } == true
        }
        let match = try XCTUnwrap(candidates.first { $0.topCandidates(1).first.map { norm($0.string) == norm(label) } == true } ?? candidates.first, "Visible label \(label); observed \(request.results?.compactMap { $0.topCandidates(1).first?.string } ?? [])")
        return CGPoint(x: match.boundingBox.midX * host.bounds.width,
                       y: (1 - match.boundingBox.midY) * host.bounds.height)
    }

    @MainActor
    private func clickLabel(_ label: String, in window: NSWindow, sidebar: Bool = false) throws {
        let point = try textPoint(label, in: window, sidebar: sidebar)
        try click(window, x: point.x, fromTop: point.y)
    }

    @MainActor
    private func nativeControls<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        guard !root.isHidden else { return [] }
        if let control = root as? T { return [control] }
        return root.subviews.flatMap { nativeControls(type, in: $0) }
    }

    @MainActor
    private func dialogCropRect(in window: NSWindow, size: CGSize = CGSize(width: 420, height: 280)) throws -> (crop: CGRect, originPt: CGPoint, scale: CGFloat) {
        let host = try XCTUnwrap(window.contentView)
        let image = try windowImage(window)
        let scale = CGFloat(image.width) / host.bounds.width
        let width = min(host.bounds.width, size.width)
        let height = min(host.bounds.height, size.height)
        let originPt = CGPoint(x: (host.bounds.width - width) / 2, y: (host.bounds.height - height) / 2)
        let crop = CGRect(x: originPt.x * scale, y: originPt.y * scale, width: width * scale, height: height * scale)
        return (crop, originPt, scale)
    }

    @MainActor
    private func dialogText(in window: NSWindow, boxSize: CGSize = CGSize(width: 420, height: 280)) throws -> String {
        XCTAssertNil(window.attachedSheet, "Unified Mori dialogs must render in-window rather than via native NSAlert sheets")
        let image = try windowImage(window)
        let (crop, _, _) = try dialogCropRect(in: window, size: boxSize)
        let cropped = try XCTUnwrap(image.cropping(to: crop))
        let ocr = try ocrImage(cropped)
        assertCleanMoriCopy(ocr)
        return ocr
    }

    @MainActor
    private func waitUntilDialogContains(_ expected: String, in window: NSWindow, timeout: TimeInterval = 3) async throws -> String {
        var lastOCR = ""
        try await waitUntil("dialog contains \(expected)", timeout: timeout) {
            let ocr = (try? self.dialogText(in: window)) ?? ""
            lastOCR = ocr
            return self.norm(ocr).contains(self.norm(expected))
        }
        return lastOCR
    }

    @MainActor
    private func waitUntilDialogDismissed(_ excluded: String, in window: NSWindow, timeout: TimeInterval = 3) async throws {
        try await waitUntil("dialog dismissed (\(excluded))", timeout: timeout) {
            guard let ocr = try? self.dialogText(in: window) else { return false }
            return !self.norm(ocr).contains(self.norm(excluded))
        }
    }

    @MainActor
    private func clickDialogButton(_ title: String, in window: NSWindow, boxSize: CGSize = CGSize(width: 420, height: 280)) throws {
        let image = try windowImage(window)
        let (crop, originPt, scale) = try dialogCropRect(in: window, size: boxSize)
        let cropped = try XCTUnwrap(image.cropping(to: crop))
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.customWords = [title]
        try VNImageRequestHandler(cgImage: cropped).perform([request])
        let cropWidthPt = crop.width / scale
        let cropHeightPt = crop.height / scale
        let candidates = (request.results ?? []).filter { result in
            result.topCandidates(1).first.map { norm($0.string).contains(norm(title)) } == true
        }
        // Prefer exact match in the lower action bar of the dialog card (largest y from top).
        let exact = candidates.filter { $0.topCandidates(1).first.map { norm($0.string) == norm(title) } == true }
        let pool = exact.isEmpty ? candidates : exact
        let match = try XCTUnwrap(
            pool.min(by: { $0.boundingBox.midY < $1.boundingBox.midY }),
            "Missing dialog button \(title); observed \(request.results?.compactMap { $0.topCandidates(1).first?.string } ?? [])"
        )
        let x = originPt.x + match.boundingBox.midX * cropWidthPt
        let y = originPt.y + (1 - match.boundingBox.midY) * cropHeightPt
        try click(window, x: x, fromTop: y)
    }

    @MainActor
    private func clickLastPassingMatrixCell(in window: NSWindow, compact: Bool = false) throws {
        let host = try XCTUnwrap(window.contentView)
        let size = host.bounds.size
        let image = try windowImage(window)
        let scale = CGFloat(image.width) / size.width
        let x: CGFloat
        if compact {
            x = size.width - 20
        } else {
            let scroll = try XCTUnwrap(scrollView(in: host))
            let viewport = host.convert(scroll.contentView.bounds, from: scroll.contentView)
            x = viewport.maxX - 52
        }
        // Capture uses the window's display color profile, so recognize the green fill by hue and height.
        let cells = pixelRuns(in: image, atX: Int(x * scale)) { pixel in
            pixel.greenComponent > pixel.redComponent + 0.14 && pixel.greenComponent > pixel.blueComponent + 0.07
        }
        let cell = try XCTUnwrap(cells.first { abs(CGFloat($0.count) / scale - (compact ? 15 : 22)) < 2 },
                                 "Final matrix cell at x=\(x), green pixel spans=\(cells)")
        try click(window, x: x, fromTop: CGFloat(cell.lowerBound + cell.upperBound) / (2 * scale))
    }

    @MainActor
    private func assertFinalCheckScrolledIntoView(in window: NSWindow, from initial: CGFloat) async throws {
        let host = try XCTUnwrap(window.contentView)
        try await waitUntil("matrix click scrolls the native document") {
            guard let scroll = scrollView(in: host) else { return false }
            return abs(scroll.documentVisibleRect.minY - initial) > 100
        }
        try await Task.sleep(for: .milliseconds(250))
        let (visible, _) = try capture(window)
        assertContains(visible, CheckID.gateCLIEnv.title)
        assertContains(visible, "检查 Claude Code 安装与终端登录、代理设置是否冲突")
    }

    @MainActor
    func testMatrixClickRevealsAnOffscreenCheckInTheWindow() async throws {
        for height: CGFloat in [720, 800] {
            let (model, _) = try makeFixtureModel()
            model.startFullAudit(forceRefresh: true)
            try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
            XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .pass)
            let window = try await hostInWindow(MoriView(model: model), width: height == 720 ? 980 : 1080, height: height)
            defer { window.close() }
            try clickLabel(MoriPage.environmentGate.title, in: window, sidebar: true)
            try await waitUntil { model.activePage == .environmentGate }
            try await Task.sleep(for: .milliseconds(90))
            XCTAssertNil(model.focusedCheckID)
            let scroll = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))
            let initial = scroll.documentVisibleRect.minY
            let foldedHeight = try XCTUnwrap(scroll.documentView).bounds.height
            XCTAssertGreaterThan(foldedHeight, scroll.documentVisibleRect.height + 200)
            if height == 800 {
                let allFilter = try textPoint("全部（22）", in: window)
                try click(window, x: allFilter.x + 100, fromTop: allFilter.y)
                try await waitUntil("attention filter hides passing rows") {
                    (scroll.documentView?.bounds.height ?? foldedHeight) < foldedHeight - 200
                }
            }
            try clickLastPassingMatrixCell(in: window)
            try await assertFinalCheckScrolledIntoView(in: window, from: initial)
            XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).bounds.height, foldedHeight)

            try clickLabel(MoriPage.overview.title, in: window, sidebar: true)
            try await waitUntil { model.activePage == .overview }
            try await Task.sleep(for: .milliseconds(90))
            try clickLastPassingMatrixCell(in: window)
            try await waitUntil { model.activePage == .environmentGate && model.focusedCheckID == .gateCLIEnv }
            try await assertFinalCheckScrolledIntoView(in: window, from: initial)

            try clickLabel(MoriPage.overview.title, in: window, sidebar: true)
            try await waitUntil { model.activePage == .overview }
            try await Task.sleep(for: .milliseconds(90))
            try clickLabel(MoriPage.environmentGate.title, in: window, sidebar: true)
            try await waitUntil { model.activePage == .environmentGate }
            try await Task.sleep(for: .milliseconds(90))
            let reentered = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))
            XCTAssertEqual(try XCTUnwrap(reentered.documentView).bounds.height, foldedHeight, accuracy: 1)
            XCTAssertNil(model.focusedCheckID)
        }
    }

    @MainActor
    func testStrategyFiltersFollowInlineSwitches() async throws {
        let (model, _) = try makeFixtureModel()
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        let window = try await hostInWindow(MoriView(model: model, initialPage: .environmentGate), width: 1080, height: 800)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(scrollView(in: host))
        let viewport = host.convert(scroll.contentView.bounds, from: scroll.contentView)

        try clickLabel("告警策略（10）", in: window)
        try await Task.sleep(for: .milliseconds(90))
        let row = try textPoint(CheckID.egressIPChurn.title, in: window)
        try click(window, x: viewport.maxX - 95, fromTop: row.y)
        let firstConfirm = try await waitUntilDialogContains("将「出口 IP 变化」设为阻断", in: window)
        assertContains(firstConfirm, "将「出口 IP 变化」设为阻断")
        XCTAssertFalse(model.auditReport.check(.egressIPChurn)!.isBlockingStrategy)
        try clickDialogButton("取消", in: window)
        try await waitUntilDialogDismissed("将「出口 IP 变化」设为阻断", in: window)
        XCTAssertFalse(model.auditReport.check(.egressIPChurn)!.isBlockingStrategy)
        try click(window, x: viewport.maxX - 95, fromTop: row.y)
        let confirmation = try await waitUntilDialogContains("将「出口 IP 变化」设为阻断", in: window)
        assertContains(confirmation, "设为阻断")
        assertContains(confirmation, "手动解锁后将以当前 IP 为准")
        assertContains(confirmation, "建议保持「告警」")
        assertExcludes(confirmation, "Mori")
        try clickDialogButton("设为阻断", in: window)
        try await waitUntil { model.auditReport.check(.egressIPChurn)?.isBlockingStrategy == true }
        let (warnings, _) = try capture(window)
        assertContains(warnings, "阻断策略（13）")
        assertContains(warnings, "告警策略（9）")
        assertExcludes(warnings, CheckID.egressIPChurn.title)

        assertContains(warnings, "恢复默认")
        let allFilter = try textPoint("全部（22）", in: window)
        try click(window, x: allFilter.x + 205, fromTop: allFilter.y)
        try await Task.sleep(for: .milliseconds(90))
        // Scroll far enough to see the last row of the egress group.
        let visible = scroll.documentVisibleRect
        scroll.contentView.scroll(to: CGPoint(x: visible.minX, y: visible.minY + 200))
        scroll.reflectScrolledClipView(scroll.contentView)
        let (blockers, _) = try capture(window)
        assertContains(blockers, CheckID.egressIPChurn.title)
        assertExcludes(blockers, CheckID.egressEcosystem.title)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        try clickLabel("恢复默认", in: window)
        try await waitUntil { model.state.settings.auditPolicy.isDefaultPolicy }
        let (reset, _) = try capture(window)
        assertContains(reset, "阻断策略（12）")
        assertContains(reset, "告警策略（10）")
        assertExcludes(reset, "恢复默认")
    }

    @MainActor
    func testMenuBarMatrixOpensMainWindowAndScrollsToCheck() async throws {
        let (model, _) = try makeFixtureModel()
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        let window = try await hostInWindow(MoriView(model: model), width: 980, height: 720)
        defer { window.close() }
        let initial = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView))).documentVisibleRect.minY
        let popover = try await hostInWindow(
            MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false,
                                  onOpenGate: { model.navigateToGate(checkID: $0) }),
            width: 364, height: 600
        )
        defer { popover.close() }
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .pass)
        try clickLastPassingMatrixCell(in: popover, compact: true)
        try await waitUntil { model.activePage == .environmentGate && model.focusedCheckID == .gateCLIEnv }
        try await assertFinalCheckScrolledIntoView(in: window, from: initial)
    }

    @MainActor
    func testEnvironmentChecksStartFoldedFromSidebar() async throws {
        let (model, _) = try makeFixtureModel()
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        let (text, _) = try renderView(EnvironmentGateView(model: model), width: 840)
        assertContains(text, CheckID.leakNICDNS.title)
        assertExcludes(text, "连接状态")
        assertExcludes(text, "Disabled Ethernet")
    }

    // MARK: - AC-04 & AC-05: Dual-Pane Shell, Light/Dark Adaptive Appearance, Overview Hero + 22-Cell Matrix + 2-Col Ledger

    @MainActor
    func testAC04AndAC05_DualPaneShellLightDarkAndOverviewLayout() async throws {
        XCTAssertEqual(MoriPage.allCases.count, 5)
        let process = ProcessIdentity(pid: Int32.max, uid: getuid(), started: "fixture", executable: "/bin/echo", kernelStart: 1)
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), targets: [process])
        defer { model.cancelAudit() }
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        // Render Overview in real NSWindow at 1080x800 (Light)
        let lightWindow = try await hostInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        defer { lightWindow.close() }
        let (lightText, lightImg) = try capture(lightWindow)
        for tab in ["保护概览", "环境检测", "检测规则", "保护测试", "事件记录"] {
            assertContains(lightText, tab)
        }
        assertExcludes(lightText, "出口与规则")
        assertContains(lightText, "Mori")
        assertContains(lightText, "Claude 网络保护")
        assertContains(lightText, "上次检测")
        assertContains(lightText, "保护运行中")
        try assertWindowPhrase("启动 Claude Desktop", firstCapture: lightText, in: lightWindow)
        assertContains(lightText, "启动 Claude Code")
        assertContains(lightText, "环境检测总览")
        assertContains(lightText, "阻断项 11/12 通过")
        assertContains(lightText, "查看全部")
        assertContains(lightText, "白点为固定阻断项（不可改为告警）")
        for stateLabel in ["通过", "告警", "失败", "未知"] {
            assertContains(lightText, stateLabel)
        }
        assertContains(lightText, "当前出口与网络")
        assertContains(lightText, "保护已开启")
        assertContains(lightText, "重新检测")
        assertContains(lightText, "1 个 Claude 进程运行中")
        assertContains(lightText, "受保护应用")
        assertContains(lightText, "网卡 DNS")
        for legacyCopy in ["统一环境门禁", "环境门禁检测", "旧门禁缓存已作废", "缓存有效", "L1", "L2", "硬门禁",
                           "本机 2 秒 / 出口 10 秒", "2s/10s", "受管启动", "全景矩阵", "已枚举", "归属 ASN",
                           "等待全量门禁检测", "跳过", String(model.currentConfigFingerprint.prefix(8))] {
            assertExcludes(lightText, legacyCopy)
        }
        assertExcludes(lightText, "ACCOUNT")
        assertExcludes(lightText, "Coffee检测")
        assertExcludes(lightText, "VPN检测")

        // Render Overview in real NSWindow at 980x720 (Dark)
        let (darkText, darkImg) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 980, height: 720, scheme: .dark
        )
        assertContains(darkText, "保护概览")
        assertContains(darkText, "环境检测总览")
        assertContains(darkText, "上次检测")
        assertContains(darkText, "保护已开启")

        // Verify genuine Light vs Dark palette adaptation (cool porcelain light vs deep pine charcoal dark)
        let lightLum = meanLuminance(lightImg)
        let darkLum = meanLuminance(darkImg)
        XCTAssertGreaterThan(lightLum, 0.72, "Light mode should render bright porcelain canvas (got \(lightLum))")
        XCTAssertLessThan(darkLum, 0.30, "Dark mode should render deep pine charcoal canvas (got \(darkLum))")

        // L1 Lock state must disable canLaunchManaged and render unlock CTA
        model.realStopTest()
        XCTAssertFalse(model.canLaunchManaged)
        let (lockedText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        assertContains(lockedText, "保护已锁定")
        assertContains(lockedText, "检查并解锁")
    }

    @MainActor
    func testColdStartPopoverExcludesPendingChecksFromReminders() async throws {
        let (model, _) = try makeFixtureModel(useRuntimeConsistency: true)
        model.enableProtection()
        try await waitUntil { model.canLaunchManaged }
        await model.runColdStartLocalAudit()
        XCTAssertFalse(model.auditReport.isCompleteL2)
        // The unused USB adapter has a DNS warning. Other unknown items have not run yet.
        XCTAssertEqual(model.gatePresentation.reminderCount, 1)
        XCTAssertEqual(model.gatePresentation.attention.map(\.id), [.leakNICDNS])
        let (text, _) = try renderView(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false), width: 364)
        assertContains(text, "保护运行中")
        assertContains(text, "通过 · 1 项提醒")
        assertContains(text, "需关注（1）")
        assertExcludes(text, "一切正常")
    }

    @MainActor
    func testMixedPathLabelsHTTPSAndTUNAndRemovesManualAction() async throws {
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7897))
        let both = LocalInspector.evaluate(proxy: .https(endpoint), routes: ["utun0", "utun0"],
                                           interfaces: ["utun0", "en0"], reachability: { _ in .reachable })
        let (model, _) = try makeFixtureModel(transport: .systemHTTPS(endpoint), connection: { both })
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertTrue(model.hasProxyAndTunnel)
        XCTAssertTrue(model.connectionSummary.contains("HTTPS"))
        XCTAssertTrue(model.connectionSummary.contains("TUN"))
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .pass)
        let (text, _) = try renderView(EnvironmentGateView(model: model, initialExpandedCheckID: .leakWebRTCUDP).padding(20))
        assertContains(text, "utun0")
        assertContains(text, "全检时自动检测")
        assertExcludes(text, "手动测试 UDP")
    }

    @MainActor
    func testTogglingSameTunnelInvalidatesUDPAndWakeKeepsOnlyHistory() async throws {
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7897))
        let https = NetworkTransport.systemHTTPS(endpoint)
        let toggles = PresentationCounter()
        let calls = PresentationCounter()
        let (model, _) = try makeFixtureModel(transport: https, connection: {
            let route = toggles.value.isMultiple(of: 2) ? "utun0" : "en0"
            return LocalInspector.evaluate(proxy: .https(endpoint), routes: [route, route],
                                           interfaces: ["utun0", "en0"], reachability: { _ in .reachable })
        }, useRuntimeConsistency: true, onSTUN: { calls.increment() })
        defer { model.cancelAudit() }
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(calls.value, 1)
        toggles.increment()
        await model.refreshLocal()
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .skip)
        toggles.increment()
        model.startFullAudit(forceRefresh: false)
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(calls.value, 2)
        toggles.increment()
        await model.refreshLocal()
        model.runForcedSTUNProbe()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .pass)
        let measured = try XCTUnwrap(model.lastManualUDPAt)
        model.didWake()
        XCTAssertNil(model.udpTransport)
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.lastManualUDPAt, measured)
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .skip)
        XCTAssertEqual(calls.value, 3)
    }

    @MainActor
    func testSwitchingManualUDPFailureToBlockEnforcesItImmediately() async throws {
        var state = ProtectionState()
        for id in CheckID.configurableChecks { state.settings.auditPolicy.setAction(.warn, for: id) }
        let calls = PresentationCounter()
        let (model, _) = try makeFixtureModel(initialState: state, useRuntimeConsistency: true,
                                             udpIP: "1.1.1.1", onSTUN: { calls.increment() })
        defer { model.cancelAudit() }
        model.enableProtection()
        try await waitUntil { model.state.enabled && model.currentObservation != nil && !model.checking }
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        model.runForcedSTUNProbe()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .fail)
        XCTAssertNil(model.state.lockedReason)
        model.updateCheckAction(.block, for: .leakWebRTCUDP)
        XCTAssertTrue(model.state.lockedReason?.contains(CheckID.leakWebRTCUDP.title) == true)
        XCTAssertEqual(calls.value, 1)
    }

    @MainActor
    func testDNSWarningShowsOnlyPendingResolversAndMasksAddresses() async throws {
        let (model, _) = try makeFixtureModel(dnsResolvers: [
            DNSLeakResolver(ip: "8.8.8.8", countryCode: "US", isp: "Google"),
            DNSLeakResolver(ip: "9.9.9.9", lookupError: "查询超时")
        ])
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        model.hideIP = false
        let (visible, _) = try renderView(EnvironmentGateView(model: model, initialExpandedCheckID: .leakDNS).padding(20))
        for token in ["地区待确认", "9.9.9.9", "查询超时"] { assertContains(visible, token) }
        assertExcludes(visible, "8.8.8.8")
        model.hideIP = true
        let (masked, _) = try renderView(EnvironmentGateView(model: model, initialExpandedCheckID: .leakDNS).padding(20))
        assertExcludes(masked, "9.9.9.9")
        assertContains(masked, "查询超时")
    }

    @MainActor
    func testDNSPageShowsOneProviderAndSeparatesOldLockFromCurrentResult() async throws {
        var state = ProtectionState()
        state.lockedReason = "DNS 出口防泄露：曾检测到受限地区"
        state.settings.auditPolicy.setAction(.block, for: .leakDNS)
        let (model, _) = try makeFixtureModel(initialState: state, dnsResolvers: [
            DNSLeakResolver(ip: "8.8.8.8", countryCode: "US", isp: "Google"),
            DNSLeakResolver(ip: "9.9.9.9", countryCode: "US", isp: "Quad9")
        ], useRuntimeConsistency: true)
        model.enableProtection()
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        model.hideIP = false
        let (dns, _) = try renderView(EnvironmentGateView(model: model, initialExpandedCheckID: .leakDNS).padding(20))
        for text in ["未检测到泄露", "DNS 服务器地址", "8.8.8.8", "Google"] { assertContains(dns, text) }
        assertExcludes(dns, "9.9.9.9")
        assertExcludes(dns, "Quad9")
        model.hideIP = true
        let (locked, _) = try renderView(EnvironmentGateView(model: model, initialExpandedCheckID: .gateStatePermit).padding(20))
        for text in ["等待手动解锁", "锁定时", "曾检测到受限地区", "检查并解锁"] { assertContains(locked, text) }
        XCTAssertFalse(model.canLaunchManaged)
    }

    @MainActor
    func testLockedProxyConflictExplainsWaitingChecksAndOpensCurrentIssue() async throws {
        var state = ProtectionState()
        state.lockedReason = "连续 2 次出口检测失败，暂时无法确认出口：请求失败或超时"
        for id in [CheckID.egressIPChurn, .egressConsistency, .leakDNS, .ipRiskFlags] {
            XCTAssertTrue(state.settings.auditPolicy.setAction(.block, for: id))
        }
        let reason = "Wi-Fi（en1）未开启 HTTPS 代理。请在「系统设置 → 网络」中统一代理和忽略列表。"
        let restored = PresentationCounter()
        let (model, dir) = try makeFixtureModel(initialState: state, connection: {
            if restored.value == 0 { return NetworkInspection(health: .unknown(reason)) }
            return NetworkInspection(health: .healthy(interface: "utun4"), transport: .tunnel(["utun4"]))
        }, useRuntimeConsistency: true)
        defer { model.cancelAudit() }
        model.enableProtection()
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.blockingFailures.count, 9)
        XCTAssertFalse(model.canLaunchManaged)
        let window = try await hostInWindow(MoriView(model: model), width: 1080, height: 800)
        defer { window.close() }
        let top = try capture(window).0
        for phrase in ["代理与隧道连接", "未开启 HTTPS 代理", "系统设置", "7 项等待网络", "查看详情"] {
            try assertWindowPhrase(phrase, firstCapture: top, in: window)
        }
        assertExcludes(top, "9 项阻断")
        let (popover, _) = try renderView(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false), width: 364)
        assertContains(popover, "未开启 HTTPS 代理")
        assertExcludes(popover, "连续 2 次出口检测失败")

        try clickLabel("检查并解锁", in: window)
        let dialog = try await waitUntilDialogContains("暂无法解锁", in: window)
        assertContains(dialog, "代理与隧道连接")
        assertContains(dialog, "未开启 HTTPS 代理")
        assertExcludes(dialog, "本次检查未完成")
        XCTAssertEqual(try StateStore(directory: dir).load().lockedReason, state.lockedReason)
        try clickDialogButton("查看详情", in: window)
        try await waitUntil { model.activePage == .environmentGate && model.focusedCheckID == .netTransport && !model.auditRunning }
        let detail = try capture(window).0
        try assertWindowPhrase(CheckID.netTransport.explanation, firstCapture: detail, in: window)
        try assertWindowPhrase("等待网络", firstCapture: detail, in: window)

        restored.increment()
        await model.refreshLocal()
        XCTAssertNotNil(model.state.lockedReason)
        model.navigateToOverview()
        try await Task.sleep(for: .milliseconds(200))
        assertExcludes(try capture(window).0, "未开启 HTTPS 代理")
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertEqual(model.notice, "检查通过，已解锁")
    }

    @MainActor
    func testLockedEnvironmentCanRecoverFromBannerAndExpandedProtectionState() async throws {
        let (model, _) = try makeFixtureModel()
        model.enableProtection()
        try await waitUntil { model.canLaunchManaged }
        model.realStopTest()
        let window = try await hostInWindow(MoriView(model: model, initialPage: .environmentGate), width: 1080, height: 800)
        defer { window.close() }

        let banner = "保护已锁定，确认环境正常后点击解锁"
        let inline = "锁定后不会自动解除，修复异常后手动解锁"
        let top = try capture(window).0
        assertContains(top, banner)
        assertContains(top, "检查并解锁")
        try clickLabel("检查并解锁", in: window)
        try await waitUntil { model.state.lockedReason == nil }
        model.clearNotice()
        assertExcludes(try capture(window).0, banner)

        model.realStopTest()
        model.navigateToGate(checkID: .gateStatePermit)
        let scroll = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))
        try await waitUntil { scroll.documentVisibleRect.minY > 600 }
        try await Task.sleep(for: .milliseconds(250))
        let expanded = try capture(window).0
        assertContains(expanded, "锁定后不会自动解除，需手动检查并解锁")
        assertContains(expanded, inline)
        try clickLabel("检查并解锁", in: window)
        try await waitUntil { model.state.lockedReason == nil }
        model.clearNotice()
        XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .pass)
        assertExcludes(try capture(window).0, inline)
        for copy in [CheckID.netPathStability.blockingCondition, CheckID.gateStatePermit.blockingCondition,
                     CheckID.gateStatePermit.explanation] { assertCleanMoriCopy(copy) }
    }

    @MainActor
    func testLockedObservationOffersConfirmedEnableOnOverviewAndBothEnvironmentActions() async throws {
        let (model, _) = try makeFixtureModel()
        model.enableProtection()
        try await waitUntil { model.canLaunchManaged }
        model.realStopTest()
        model.pauseProtection()
        let window = try await hostInWindow(MoriView(model: model, initialPage: .overview), width: 1080, height: 800)
        defer { window.close() }
        let overview = try capture(window).0
        assertContains(overview, "先启用保护再解锁")
        assertExcludes(overview, "检查并解锁")
        func requestEnable(confirm: Bool) async throws {
            try clickLabel("启用保护", in: window)
            let dialog = try await waitUntilDialogContains("启用保护？", in: window)
            assertContains(dialog, "取消")
            XCTAssertFalse(model.state.enabled)
            try clickDialogButton(confirm ? "启用保护" : "取消", in: window)
            try await waitUntilDialogDismissed("启用保护？", in: window)
        }
        try await requestEnable(confirm: false)
        try clickLabel("环境检测", in: window, sidebar: true)
        try await waitUntil { model.activePage == .environmentGate && !model.auditRunning }
        let top = try capture(window).0
        try assertWindowPhrase("保护已锁定，先启用保护再解锁", firstCapture: top, in: window)
        assertExcludes(top, "检查并解锁")
        try await requestEnable(confirm: false)

        model.navigateToGate(checkID: .gateStatePermit)
        let scroll = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))
        try await waitUntil { scroll.documentVisibleRect.minY > 600 }
        try await Task.sleep(for: .milliseconds(250))
        assertContains(try capture(window).0, "当前为观察模式，先启用保护再解锁")
        try await requestEnable(confirm: true)
        XCTAssertTrue(model.state.enabled)
        XCTAssertNotNil(model.state.lockedReason)
        assertContains(try capture(window).0, "锁定后不会自动解除，修复异常后手动解锁")
    }

    @MainActor
    func testOverviewLedgerAndEnvironmentSummaryBackgroundsAlignAtBothWindowSizes() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        for scheme in [ColorScheme.light, .dark] {
            for (width, height): (CGFloat, CGFloat) in [(1080, 800), (980, 720)] {
                let overviewWindow = try await hostInWindow(
                    MoriView(model: model, initialPage: .overview), width: width, height: height, scheme: scheme
                )
                defer { overviewWindow.close() }
                let overview = try windowImage(overviewWindow)
                let scale = CGFloat(overview.width) / width
                let overviewHost = try XCTUnwrap(overviewWindow.contentView)
                let overviewScroll = try XCTUnwrap(scrollView(in: overviewHost))
                let overviewViewport = overviewHost.convert(overviewScroll.contentView.bounds, from: overviewScroll.contentView)
                let divider = overviewViewport.maxX - 24 - 340
                let header = try textPoint("受保护应用", in: overviewWindow)
                let overviewLeft = try backgroundRun(in: overview, atX: divider - 5, throughY: header.y, scale: scale)
                let overviewRight = try backgroundRun(in: overview, atX: divider + 5, throughY: header.y, scale: scale)
                XCTAssertGreaterThan(CGFloat(overviewLeft.count) / scale, 130, "Ledger at \(width)pt in \(scheme)")
                XCTAssertEqual(CGFloat(overviewLeft.lowerBound) / scale, CGFloat(overviewRight.lowerBound) / scale, accuracy: 1)
                XCTAssertEqual(CGFloat(overviewLeft.upperBound) / scale, CGFloat(overviewRight.upperBound) / scale, accuracy: 1)

                let window = try await hostInWindow(
                    MoriView(model: model, initialPage: .environmentGate), width: width, height: height, scheme: scheme
                )
                defer { window.close() }
                let host = try XCTUnwrap(window.contentView)
                let scroll = try XCTUnwrap(scrollView(in: host))
                let viewport = host.convert(scroll.contentView.bounds, from: scroll.contentView)
                let gate = try windowImage(window)
                let summaryLabel = try textPoint("Cloudflare 出口", in: window)
                let summaryLeft = try backgroundRun(in: gate, atX: viewport.minX + 36, throughY: summaryLabel.y, scale: scale)
                let summaryRight = try backgroundRun(in: gate, atX: viewport.maxX - 36, throughY: summaryLabel.y, scale: scale)
                XCTAssertGreaterThan(CGFloat(summaryLeft.count) / scale, 40, "Summary at \(width)pt in \(scheme)")
                XCTAssertEqual(CGFloat(summaryLeft.lowerBound) / scale, CGFloat(summaryRight.lowerBound) / scale, accuracy: 1)
                XCTAssertEqual(CGFloat(summaryLeft.upperBound) / scale, CGFloat(summaryRight.upperBound) / scale, accuracy: 1)
            }
        }
    }

    // MARK: - AC-06: Environment Gate Fixed 6-Domain Order, Floating Card, 5-Col NIC Table, Forced UDP, Hide IP & Diagnostics Sheet

    @MainActor
    func testAC06_EnvironmentGateFixedOrderMultiNICForcedUDPAndDiagnosticsSheet() async throws {
        let trustQueries = PresentationCounter()
        let (model, _) = try makeFixtureModel(nicDNSFailing: true, trustScore: 0, onTrustScoreQuery: {
            trustQueries.increment()
        })
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.checks.count, 22)
        XCTAssertEqual(trustQueries.value, 1)

        // 1. Render full window header + top of Environment Gate page in NSWindow (single-line 4 buttons)
        let (winGateText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .environmentGate),
            width: 1080, height: 800, scheme: .light
        )
        for headerItem in ["环境检测", "隐藏 IP", "打开 Net.Coffee", "导出诊断报告", "重新检测"] {
            assertContains(winGateText, headerItem)
        }
        assertExcludes(winGateText, "异常项置顶")

        // 2. Render full scrolling EnvironmentGateView with leak.nic_dns expanded
        let (fullText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .leakNICDNS).padding(20),
            width: 900, scheme: .light
        )
        for expected in [
            "国内出口", "Cloudflare 出口", "Claude 出口", "IP 信任分", "Net.Coffee", "IP 属性", "住宅 IP",
            "VPN", "代理", "Tor", "爬虫", "滥用",
            "环境检测总览", "全部（22）", "需关注", "阻断策略（12）", "告警策略（10）", "自动检查", "60 秒", "较耗时", "需联网",
            "网卡", "连接状态", "静态 DNS", "当前生效 DNS", "结果", "已停用",
            "Wi-Fi", "USB LAN", "8.8.4.4", "最近出口记录",
        ] {
            assertContains(fullText, expected)
        }
        for id in CheckID.allCases { assertContains(fullText, id.title) }
        for removed in ["异常项置顶", "按 6 大域固定顺序排列", "硬门禁", "跳过", "规则 ID", "采样周期",
                        "scutil scoped", "systemHTTPS", "绑定缓存", "resolverCount", "L1", "L2"] {
            assertExcludes(fullText, removed)
        }

        // Verify all 6 domains appear strictly in canonical fixed order!
        let normalizedFull = norm(fullText)
        let domainMarkers = ["代理与网络连接", "出口地区与连通性", "IP 质量与风险", "防泄露检测", "时区、语言与设备", "应用与保护状态"]
        var previousIndex = normalizedFull.startIndex
        for marker in domainMarkers {
            let needle = norm(marker)
            guard let range = normalizedFull.range(of: needle, range: previousIndex..<normalizedFull.endIndex) else {
                XCTFail("Domain '\(marker)' missing or out of canonical order in rendered EnvironmentGateView.\n--- OCR ---\n\(fullText)")
                break
            }
            previousIndex = range.upperBound
        }

        // Verify "连接状态" is rendered intact on one line (not wrapped mid-word)
        let lines = fullText.components(separatedBy: .newlines)
        XCTAssertTrue(lines.contains(where: { $0.contains("连接状态") }),
                      "Expected non-wrapping '连接状态' column header on a single OCR line:\n\(fullText)")

        // 3. Expanded .leakWebRTCUDP under .systemHTTPS renders inline "强制实测 UDP"
        let (udpText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .leakWebRTCUDP).padding(20),
            width: 900, scheme: .dark
        )
        assertContains(udpText, "手动测试 UDP")
        assertContains(udpText, "仅在点击")
        assertContains(udpText, "重新检测不会覆盖结果")
        assertExcludes(udpText, ".systemHTTPS")

        // 4. Toggle hideIP = true -> public IPs masked as ••••••••
        model.hideIP = true
        let (maskedText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .leakNICDNS).padding(20),
            width: 900, scheme: .light
        )
        assertExcludes(maskedText, "8.8.4.4")
        assertExcludes(maskedText, "114.114.114.114")

        // 5. Diagnostics Preview Sheet redacts public IPs and configured API keys
        var customSettings = model.state.settings
        customSettings.auditPolicy.providerKind = .customHTTPS
        customSettings.auditPolicy.customReputationURL = "https://reputation.example/check"
        XCTAssertTrue(model.saveCustomAPIKey("sk-super-secret-999", for: customSettings.auditPolicy.customReputationURL))
        let exportedJSON = try model.exportDiagnosticsJSON(appVersion: "0.6.5")
        XCTAssertTrue(exportedJSON.contains("\"formatVersion\""))
        XCTAssertFalse(exportedJSON.contains("8.8.4.4"))
        XCTAssertFalse(exportedJSON.contains("114.114.114.114"))
        XCTAssertFalse(exportedJSON.contains("sk-super-secret-999"))
        let (sheetText, _) = try await renderInWindow(
            MoriDiagnosticsPreviewSheet(model: model, appVersion: "0.6.5"),
            width: 660, height: 500, scheme: .light
        )
        assertContains(sheetText, "诊断报告预览")
        assertContains(sheetText, "已隐藏公网 IP 和密钥，可直接分享")
        assertContains(sheetText, "复制报告")
        assertContains(sheetText, "完成")
        assertExcludes(sheetText, "关闭")
        assertContains(sheetText, "导出文件")
        assertExcludes(sheetText, "8.8.4.4")
        assertExcludes(sheetText, "sk-super-secret-999")
        assertExcludes(sheetText, "DiagnosticsExporter")
        assertExcludes(sheetText, "configFingerprint")

        // An optional check moved to the blocking strategy still performs its probe.
        model.updateCheckAction(.block, for: .ipTrustScore)
        XCTAssertEqual(model.auditReport.check(.ipTrustScore)?.enforcement, .configurable(.block))
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(trustQueries.value, 2)
        let (blockingText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .ipTrustScore).padding(20),
            width: 900, scheme: .light
        )
        assertContains(blockingText, "阻断策略（13）")
        assertContains(blockingText, "告警策略（9）")
        assertContains(blockingText, "信任分：0")
        assertExcludes(blockingText, "timedOut")
        assertExcludes(blockingText, "跳过")


        // 7. Inline switch failing leak.nic_dns to block -> blocks recovery with explicit blocker reason
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        model.updateCheckAction(.warn, for: .ipTrustScore)
        model.updateCheckAction(.block, for: .leakNICDNS)
        model.realStopTest()
        XCTAssertNotNil(model.state.lockedReason)
        model.recover()
        try await waitUntil { model.notice.contains("暂无法解锁") }
        XCTAssertTrue(model.noticeIsError)
        XCTAssertTrue(model.notice.contains(CheckID.leakNICDNS.title), "Notice should cite the blocking check: \(model.notice)")
        XCTAssertNotNil(model.state.lockedReason)
    }

    // MARK: - AC-07: Settings 2 Preset Modes, Custom-Tuned Pill, Expanded Options, No Demo Controls

    @MainActor
    func testAC07_SettingsFiveGroupsAndValidation() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }

        // Configure customHTTPS + custom-tuned action so all expanded settings & "已逐项微调" badge are exercised!
        var settings = model.state.settings
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = "https://reputation.example/check"
        settings.auditPolicy.setAction(.block, for: .leakNICDNS)
        model.saveSettings(settings)
        XCTAssertEqual(model.noticeDialog?.title, "设置已保存")
        model.clearNotice()
        try await waitUntil { !model.checking }

        let settingsWindow = try await hostInWindow(
            MoriView(model: model, initialPage: .settings),
            width: 1080, height: 1550, scheme: .light
        )
        defer { settingsWindow.close() }
        let settingsText = try capture(settingsWindow).0
        for expected in [
            "检测规则",
            "目标地区与受限地区",
            "菜单栏显示",
            "IP 信誉服务", "Net.Coffee", "自定义服务", "本地信誉库", "关闭",
            "HTTPS 服务地址", "服务密钥", "风险阈值", "评分保留", "自动补查网络类型",
            "指定出口 IP", "保护对象与安装位置", "Claude Desktop 路径", "Claude Code 路径",
            "目标地区", "锁定为指定出口 IP", "填入当前 IP", "保存并重新检测", "保存后自动重新检测"
        ] {
            try assertWindowPhrase(expected, firstCapture: settingsText, in: settingsWindow)
        }
        assertExcludes(settingsText, "出口与规则")
        assertExcludes(settingsText, "轻量快速")
        assertExcludes(settingsText, "仅硬门禁")
        assertExcludes(settingsText, "试输 CN")
        for removed in ["均衡模式", "严格模式", "严格检查网卡 DNS", "要求多站点出口 IP 完全一致", "代理已禁止 UDP", "leak.nic_dns", "requireExactMultiTargetIP", "IPIntelligenceProvider",
                        "configFingerprint", "0o600", "APNIC", "PX1–PX12", "128 跳"] {
            assertExcludes(settingsText, removed)
        }

        // Verify restricted country validation fails immediately
        for code in ["CN", "HK"] {
            var restricted = model.state.settings
            restricted.country = code
            XCTAssertNotNil(restricted.validationError, "\(code) must be rejected by validationError")
        }
    }

    @MainActor
    func testGRPCObservationSwitchValidationSaveAndCompare() async throws {
        let (model, directory) = try makeFixtureModel(useRuntimeConsistency: true)
        let window = try await hostInWindow(MoriView(model: model, initialPage: .settings), width: 1080, height: 1670)
        defer { window.close(); model.cancelAudit() }
        let initial = try capture(window).0
        assertContains(initial, "独立出口检测")
        assertExcludes(initial, "对照出口")
        let title = try textPoint("节点观察出口", in: window)
        try click(window, x: 1018, fromTop: title.y + 9)
        try await Task.sleep(for: .milliseconds(250))
        let expanded = try capture(window).0
        try assertWindowPhrase("65535", firstCapture: expanded, in: window)
        try assertWindowPhrase("127.0.0.1", firstCapture: expanded, in: window)
        try clickLabel("代理端口", in: window)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("17890", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await Task.sleep(for: .milliseconds(100))
        try assertWindowPhrase("保存并重新检测", firstCapture: capture(window).0, in: window)
        try clickLabel("重新检测", in: window)
        try await waitUntil { model.state.settings.grpcProbePort == "17890" }
        XCTAssertEqual(try StateStore(directory: directory).load().settings.grpcProbePort, "17890")
        model.clearNotice()
        await model.refreshLocal()
        try await Task.sleep(for: .milliseconds(200))
        try clickLabel("对照出口", in: window)
        try await waitUntil { model.grpcComparison?.status == .consistent("JP") }
        try await Task.sleep(for: .milliseconds(100))
        try assertWindowPhrase("两条路径的出口一致", firstCapture: capture(window).0, in: window)
        model.activePage = .overview
        try await Task.sleep(for: .milliseconds(200))
        try assertWindowPhrase("独立观察", firstCapture: capture(window).0, in: window)
    }

    @MainActor
    private func openRegionMenu(in window: NSWindow) async throws -> NSWindow {
        window.makeKey()
        try clickLabel("其他地区", in: window)
        try await waitUntil("region popover opens") {
            window.childWindows?.contains(where: \.isVisible) == true
        }
        return try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
    }

    @MainActor
    private func searchRegions(_ term: String, in popover: NSWindow) async throws {
        if !(popover.firstResponder is NSTextView) {
            try clickLabel("搜索地区名称或代码", in: popover)
        }
        let editor = try XCTUnwrap(popover.firstResponder as? NSTextView)
        editor.insertText(term, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await Task.sleep(nanoseconds: 80_000_000)
    }

    private func blockStateWrites(in directory: URL) throws -> () throws -> Void {
        let stateFile = StateStore(directory: directory).url
        let backup = directory.appendingPathComponent("test-state-backup.json")
        try FileManager.default.moveItem(at: stateFile, to: backup)
        try FileManager.default.createDirectory(at: stateFile, withIntermediateDirectories: false)
        return {
            try FileManager.default.removeItem(at: stateFile)
            try FileManager.default.moveItem(at: backup, to: stateFile)
        }
    }

    @MainActor
    func testSettingsRegionSearchAndSelection() async throws {
        let (model, _) = try makeFixtureModel()
        let window = try await hostInWindow(
            MoriView(model: model, initialPage: .settings), width: 980, height: 720
        )
        defer { window.close() }

        let regionLabel = try textPoint("目标地区", in: window)
        let shortcuts = try ["SG", "US", "JP", "其他地区"].map { try textPoint($0, in: window) }
        XCTAssertEqual(regionLabel.y, shortcuts[0].y, accuracy: 6)
        XCTAssertGreaterThan(shortcuts[0].x, regionLabel.x)
        XCTAssertLessThan(shortcuts[0].x - regionLabel.x, 90)
        let shortcutXs = shortcuts.map(\.x)
        XCTAssertEqual(shortcutXs, shortcutXs.sorted())
        XCTAssertEqual(Set(shortcutXs).count, 4)
        assertExcludes(try capture(window).0, "荷兰")

        let popover = try await openRegionMenu(in: window)
        try await searchRegions("荷兰", in: popover)
        assertContains(try capture(popover).0, "荷兰（NL）")
        try await searchRegions("CN", in: popover)
        assertContains(try capture(popover).0, "没有匹配")
        try await searchRegions("nz", in: popover)
        assertContains(try capture(popover).0, "新西兰（NZ）")
        try await searchRegions("in", in: popover)
        assertContains(try capture(popover).0, "印度（IN）")
        try await searchRegions("nl", in: popover)
        try clickLabel("荷兰", in: popover)
        try await waitUntil("selecting a region closes the popover") { !popover.isVisible }

        let (text, _) = try capture(window)
        assertContains(text, "荷兰（NL）")
        assertContains(text, "有未保存项")
        XCTAssertEqual(model.state.settings.country, "JP")
    }

    @MainActor
    func testSettingsDraftSurvivesNavigationAndSaveRetry() async throws {
        let exitProbes = PresentationCounter()
        let (model, dir) = try makeFixtureModel(onExitProbe: { exitProbes.increment() })
        let window = try await hostInWindow(
            MoriView(model: model, initialPage: .settings), width: 980, height: 720
        )
        defer { window.close(); model.cancelAudit() }

        assertExcludes(try capture(window).0, "有未保存项")
        try clickLabel("SG", in: window)
        assertContains(try capture(window).0, "有未保存项")
        try clickLabel("JP", in: window)
        assertExcludes(try capture(window).0, "有未保存项")
        try clickLabel("SG", in: window)

        try clickLabel(MoriPage.tests.title, in: window, sidebar: true)
        try await waitUntil { model.activePage == .tests }
        let check = CheckID.leakNICDNS
        let action: ConfigurableAction = model.state.settings.auditPolicy.configurableAction(for: check) == .warn ? .block : .warn
        model.updateCheckAction(action, for: check)
        try clickLabel(MoriPage.settings.title, in: window, sidebar: true)
        try await waitUntil { model.activePage == .settings }
        assertContains(try capture(window).0, "有未保存项")
        XCTAssertEqual(model.state.settings.country, "JP")

        let save = "保存并重新检测"
        let beforeScroll = try textPoint(save, in: window)
        XCTAssertGreaterThan(beforeScroll.x, 800)
        XCTAssertLessThan(beforeScroll.y, 65)
        let scroll = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))
        let originalY = scroll.documentVisibleRect.minY
        scroll.contentView.scroll(to: CGPoint(x: 0, y: originalY + 220))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.documentVisibleRect.minY, originalY)
        let afterScroll = try textPoint(save, in: window)
        XCTAssertEqual(beforeScroll.y, afterScroll.y, accuracy: 2)

        let restoreStateFile = try blockStateWrites(in: dir)
        try clickLabel(save, in: window)
        try await waitUntil("save reports a write failure") { model.savingError != nil && model.noticeDialog != nil }
        let failDialog = try dialogText(in: window)
        assertContains(failDialog, "无法保存设置")
        assertExcludes(failDialog, "Mori")
        try clickDialogButton("知道了", in: window)
        try await waitUntil { model.noticeDialog == nil }
        assertContains(try capture(window).0, "有未保存项")
        XCTAssertEqual(model.state.settings.country, "JP")

        try restoreStateFile()
        let previousProbeCount = exitProbes.value
        try clickLabel(save, in: window)
        try await waitUntil("retry persists the draft") { model.state.settings.country == "SG" }
        try await waitUntil("successful save triggers another exit check") { exitProbes.value > previousProbeCount }
        try await waitUntil { model.noticeDialog != nil }
        let savedDialog = try dialogText(in: window)
        assertContains(savedDialog, "设置已保存")
        assertContains(savedDialog, "正在重新检测出口")
        assertExcludes(savedDialog, "Mori")
        try clickDialogButton("知道了", in: window)
        try await waitUntil { model.noticeDialog == nil }
        XCTAssertEqual(try StateStore(directory: dir).load().settings.country, "SG")
        XCTAssertEqual(model.state.settings.auditPolicy.configurableAction(for: check), action)
        assertExcludes(try capture(window).0, "有未保存项")
    }

    @MainActor
    func testSettingsLegacyRegionAndInlineValidation() async throws {
        let (model, _) = try makeFixtureModel()
        var settings = model.state.settings
        settings.country = "XK"
        XCTAssertTrue(model.saveSettings(settings))
        model.clearNotice()
        let window = try await hostInWindow(
            MoriView(model: model, initialPage: .settings), width: 1080, height: 1060
        )
        defer { window.close() }

        assertContains(try capture(window).0, "XK")
        try clickLabel("SG", in: window)
        let popover = try await openRegionMenu(in: window)
        try await searchRegions("xk", in: popover)
        let searchText = try textPoint("xk", in: popover)
        let savedCode = try textPoint("XK", in: popover, below: searchText.y + 10)
        try click(popover, x: savedCode.x, fromTop: savedCode.y)
        try await waitUntil("selecting the stored code closes the popover") { !popover.isVisible }
        assertExcludes(try capture(window).0, "有未保存项")

        try clickLabel("保护 Claude Desktop", in: window)
        try clickLabel("保护 Claude Code", in: window)
        let error = try textPoint("至少选择 1 个保护对象", in: window)
        let field = try textPoint("保护 Claude Desktop", in: window)
        XCTAssertGreaterThan(error.y, field.y)
        XCTAssertLessThan(error.y - field.y, 70)
        try clickLabel("保存并重新检测", in: window)
        XCTAssertTrue(model.notice.isEmpty)
        XCTAssertTrue(model.state.settings.protectDesktop)
        XCTAssertTrue(model.state.settings.protectCLI)
        assertContains(try capture(window).0, "有未保存项")

        try clickLabel("保护 Claude Desktop", in: window)
        assertExcludes(try capture(window).0, "至少选择 1 个保护对象")
        try clickLabel("保存并重新检测", in: window)
        try await waitUntil("corrected settings save") { !model.state.settings.protectCLI }
        XCTAssertEqual(model.state.settings.country, "XK")
    }

    @MainActor
    func testSettingsCustomKeyDraftValidationAndSaveRetry() async throws {
        let (model, dir) = try makeFixtureModel()
        var settings = model.state.settings
        let savedURL = "https://reputation.example/check"
        let savedKey = "original-fixture-key"
        let newURL = "https://new-reputation.example/check"
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = savedURL
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertTrue(model.saveCustomAPIKey(savedKey, for: savedURL))
        model.clearNotice()
        let window = try await hostInWindow(
            MoriView(model: model, initialPage: .settings), width: 1080, height: 800
        )
        defer { window.close() }
        window.makeKey()
        try clickLabel(savedURL, in: window)
        let urlEditor = try XCTUnwrap(window.firstResponder as? NSTextView)
        urlEditor.insertText(newURL, replacementRange: NSRange(location: 0, length: urlEditor.string.utf16.count))
        try clickLabel("可选", in: window)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)

        editor.insertText(String(repeating: "a", count: 2049), replacementRange: editor.selectedRange())
        let invalidText = try capture(window).0
        assertContains(invalidText, "服务密钥过长")
        assertContains(invalidText, "有未保存项")
        try clickLabel("保存并重新检测", in: window)
        XCTAssertTrue(model.notice.isEmpty)

        let secretStore = AuditSecretStore(directory: dir)
        XCTAssertNil(secretStore.loadKey(for: newURL))
        let key = "fixture-key"
        editor.insertText(key, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        assertExcludes(try capture(window).0, "服务密钥过长")

        let restoreStateFile = try blockStateWrites(in: dir)
        try clickLabel("保存并重新检测", in: window)
        try await waitUntil("save reports a write failure") { model.savingError != nil && model.noticeDialog != nil }
        try clickDialogButton("知道了", in: window)
        try await waitUntil { model.noticeDialog == nil }
        XCTAssertEqual(model.state.settings.auditPolicy.customReputationURL, savedURL)
        XCTAssertEqual(secretStore.loadKey(for: savedURL), savedKey)
        XCTAssertNil(secretStore.loadKey(for: newURL))
        assertContains(try capture(window).0, "有未保存项")

        try restoreStateFile()
        try clickLabel("保存并重新检测", in: window)
        try await waitUntil("the new URL and key are both persisted") {
            model.state.settings.auditPolicy.customReputationURL == newURL && secretStore.loadKey(for: newURL) == key
        }
        assertExcludes(try capture(window).0, "有未保存项")
    }

    // MARK: - AC-08: Protection Tests (6 Sandbox Drills) & Categorized Event Log

    @MainActor
    func testAC08_ProtectionTestsSixDrillsAndCategorizedEvents() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }

        let window = try await hostInWindow(MoriView(model: model, initialPage: .tests), width: 1080, height: 800)
        defer { window.close() }
        assertContains(try capture(window).0, "选择上方场景查看模拟结果")
        try clickLabel("网络超时", in: window)
        let timeout = try capture(window).0
        try assertWindowPhrase("连续 2 次出口检测失败", firstCapture: timeout, in: window)
        try assertWindowPhrase("立即停止 Claude 并锁定", firstCapture: timeout, in: window)
        try clickLabel("网卡 DNS 异常", in: window)
        let (testsText, _) = try capture(window)
        assertContains(testsText, "场景：网卡 DNS 异常")
        try assertWindowPhrase("运行中：停止 Claude 并锁定", firstCapture: testsText, in: window)
        for drill in ["网络超时", "多站点出口不一致", "出口位于受限地区", "出口 IP 不匹配", "代理中断", "网卡 DNS 异常"] {
            assertContains(testsText, drill)
        }
        assertContains(testsText, "执行急停测试")
        assertContains(testsText, "已解锁")
        for removed in ["L1", "L2", "Decision.", "fail-closed", "ECONNREFUSED"] {
            assertExcludes(testsText, removed)
        }
        model.simulate(.multiTargetMismatch)
        XCTAssertTrue(model.simulationOutput.contains { $0.contains("停止 Claude 并锁定") })

        // Events page: 5 filter pills + real category filtering + IP masking
        model.record("检测到出口 8.8.4.4 切换测试", category: .gate, level: .warn)
        model.record("策略更新条目仅在策略分类可见", category: .policy, level: .info)
        model.record("审计基线条目仅在审计分类可见", category: .audit, level: .pass)
        model.hideIP = true
        let (eventsText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .activity, initialEventFilter: .gate),
            width: 1080, height: 800, scheme: .dark
        )
        for filterLabel in ["全部", "环境检测", "启动与解锁", "规则变更", "应用进程", "共 1 条"] {
            assertContains(eventsText, filterLabel)
        }
        assertContains(eventsText, "切换测试")
        assertExcludes(eventsText, "策略更新条目仅在策略分类可见")
        assertExcludes(eventsText, "审计基线条目仅在审计分类可见")
        assertExcludes(eventsText, "8.8.4.4")
    }

    @MainActor
    func testFourCadencesAndManualChecksInMainWindow() async throws {
        let (model, _) = try makeFixtureModel()
        let window = try await hostInWindow(MoriView(model: model, initialPage: .environmentGate), width: 1080, height: 800)
        defer { window.close() }
        let top = try capture(window).0
        for title in ["国内出口", "本地参考", "Cloudflare 出口", "Claude 出口", "待检测"] { assertContains(top, title) }
        assertExcludes(top, "等待检测")

        let cases: [(CheckID, String)] = [
            (.netTransport, "每 2 秒"), (.egressCountry, "每 10 秒检查"),
            (.leakNICDNS, "每 60 秒，切换网络或唤醒时复检"), (.ipTrustScore, "每 10 分钟，切换网络或换 IP 时复检"),
        ]
        for (id, cadence) in cases {
            model.navigateToGate(checkID: id)
            try await Task.sleep(for: .milliseconds(350))
            let text = try capture(window).0
            assertContains(text, id.title)
            if id == .ipTrustScore {
                assertContains(text, "检查方式：仅手动检测")
                assertContains(text, "当前仅提醒")
                assertContains(text, cadence)
                try assertWindowPhrase("设为阻断后（\(cadence)）", firstCapture: text, in: window)
                assertExcludes(text, "自动检查")
                model.updateCheckAction(.block, for: id)
                let switched = try capture(window).0
                assertContains(switched, "自动检查：\(cadence)")
                assertExcludes(switched, "仅手动检测")
            } else {
                assertContains(text, "自动检查：\(cadence)")
                try assertWindowPhrase("触发阻断", firstCapture: text, in: window)
                assertContains(text, "停止 Claude 并锁定")
                assertExcludes(text, "仅手动检测")
            }
        }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        model.navigateToGate(checkID: .leakNICDNS)
        try await Task.sleep(for: .milliseconds(350))
        let nic = try capture(window).0
        for label in ["静态 DNS", "当前生效 DNS", "Wi-Fi", "USB LAN", "已停用"] { assertContains(nic, label) }
        model.clearExitHistory()
        let scroll = try XCTUnwrap(scrollView(in: XCTUnwrap(window.contentView)))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: try XCTUnwrap(scroll.documentView).bounds.height - scroll.documentVisibleRect.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        let bottom = try capture(window).0
        for expected in ["最近出口记录", "清空记录", "还没有出口记录"] { assertContains(bottom, expected) }
    }

    @MainActor
    func testOverviewActionsAndConfirmationSheets() async throws {
        let (model, _) = try makeFixtureModel()
        let window = try await hostInWindow(MoriView(model: model), width: 1080, height: 900)
        defer { window.close() }
        let overview = try capture(window).0
        for label in ["保护未开启", "未获取", "重新检测"] { assertContains(overview, label) }
        try clickLabel("隐藏 IP", in: window)
        assertContains(try capture(window).0, "已隐藏 IP")

        func confirm(_ title: String, action: String, consequence: String, submit: Bool = false) async throws {
            let ocr = try await waitUntilDialogContains(title, in: window)
            assertContains(ocr, title)
            try assertWindowPhrase(consequence, firstCapture: ocr, in: window)
            if title == "启用保护？" {
                try assertWindowPhrase("立即停止 Claude 并锁定", firstCapture: ocr, in: window)
            }
            assertContains(ocr, "取消")
            assertContains(ocr, action)
            assertExcludes(ocr, "Mori")
            try clickDialogButton(submit ? action : "取消", in: window)
            try await waitUntilDialogDismissed(title, in: window)
        }

        try clickLabel("启用保护", in: window)
        try await confirm("启用保护？", action: "启用保护", consequence: "连续 2 次出口检测失败", submit: true)
        XCTAssertTrue(model.state.enabled)
        try clickLabel("暂停保护", in: window)
        try await confirm("暂停保护？", action: "暂停保护", consequence: "已有锁定仍会保留")
        try clickLabel("保护测试", in: window, sidebar: true)
        try clickLabel("执行急停测试", in: window)
        try await confirm("执行真实急停测试？", action: "执行测试", consequence: "请先保存工作")

        let quitContent = MoriApp.quitDialogContent()
        XCTAssertEqual(quitContent.title, "退出应用？")
        XCTAssertFalse(quitContent.title.contains("Mori"))
        XCTAssertTrue(quitContent.isDestructive)
        let quitText = try await renderInWindow(
            MoriDialogCard(content: quitContent, onCancel: {}, onPrimary: {}),
            width: 480, height: 240
        ).0
        assertContains(quitText, "退出应用？")
        assertContains(quitText, "退出后将停止保护")
        assertContains(quitText, "取消")
        assertContains(quitText, "退出")
        assertExcludes(quitText, "Mori")
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor
    func testUnifiedGlobalDialogCopyMaskingJumpAndPanelShortcuts() async throws {
        let (model, _) = try makeFixtureModel()
        model.hideIP = true
        let window = try await hostInWindow(MoriView(model: model, initialPage: .overview), width: 1080, height: 800)
        defer { window.close() }

        // 1. Real model-generated locked notice dialog (via fallback & explicit structured notice):
        //    no "Mori" title, masks public IP in callout & title, jump button opens Environment Gate.
        model.showNotice("出口 198.51.100.24 已更新", isError: false)
        XCTAssertEqual(model.noticeDialog?.title, "出口 198.51.100.24 已更新")
        let maskedTitleOCR = try await waitUntilDialogContains("已更新", in: window)
        assertExcludes(maskedTitleOCR, "198.51.100.24")
        assertExcludes(maskedTitleOCR, "Mori")
        model.clearNotice()

        model.showNotice(
            "保护已锁定：出口 198.51.100.24 位于受限地区（CN），与目标地区 SG 不一致",
            isError: true,
            dialog: MoriDialogContent(
                tone: .fail,
                icon: .lock,
                title: "保护已锁定",
                message: "已停止 Claude。请先切换代理，再点击「检查并解锁」。",
                callout: "出口 198.51.100.24 位于受限地区（CN），与目标地区 SG 不一致",
                calloutTone: .fail,
                footerNote: "10:34 锁定",
                primaryActionTitle: "知道了",
                primaryActionVariant: .danger,
                secondaryActionTitle: "查看详情",
                jumpTarget: .environmentGate
            )
        )
        let lockedOCR = try await waitUntilDialogContains("保护已锁定", in: window)
        assertContains(lockedOCR, "保护已锁定")
        assertContains(lockedOCR, "请先切换代理")
        assertContains(lockedOCR, "10:34 锁定")
        assertContains(lockedOCR, "查看详情")
        assertContains(lockedOCR, "知道了")
        assertExcludes(lockedOCR, "Mori")
        assertExcludes(lockedOCR, "198.51.100.24")

        try clickDialogButton("查看详情", in: window)
        try await waitUntil("jump button clears notice and opens environment gate") {
            model.noticeDialog == nil && model.activePage == .environmentGate
        }

        // 2. Real MoriModel launchDesktop when installation is missing does not falsely claim blocking check failure.
        model.launchDesktop()
        try await waitUntil("launchDesktop reports notice") { model.noticeDialog != nil }
        XCTAssertEqual(model.noticeDialog?.title, "无法启动 Claude Desktop")
        XCTAssertFalse(model.noticeDialog?.title.contains("Mori") ?? true)
        model.clearNotice()

        // 3. Dark mode dialog card renders cleanly with zero "Mori" title.
        let darkCard = MoriDialogCard(content: .quitApplication(), onCancel: {}, onPrimary: {})
            .environment(\.colorScheme, .dark)
        let darkWindow = try await hostInWindow(darkCard, width: 480, height: 240)
        darkWindow.appearance = NSAppearance(named: .darkAqua)
        defer { darkWindow.close() }
        try await Task.sleep(for: .milliseconds(120))
        let darkOCR = try capture(darkWindow).0
        assertContains(darkOCR, "退出应用？")
        assertContains(darkOCR, "退出")
        assertExcludes(darkOCR, "Mori")

        // 4. Standalone MoriDialogPanel level, real NSEvent keyboard safety, and re-entrancy guard.
        func makeKeyEvent(keyCode: UInt16, characters: String) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: keyCode
            ))
        }

        var destructiveOutcome: MoriDialogResult?
        let destructivePanel = MoriDialogPanelPresenter.makePanel(content: .quitApplication()) { outcome in
            destructiveOutcome = outcome
        }
        defer { destructivePanel.close() }
        XCTAssertEqual(destructivePanel.level, .modalPanel, "Standalone dialog must remain at .modalPanel level")
        XCTAssertNil(destructivePanel.onReturn, "Destructive panel must not confirm on Return")
        destructivePanel.keyDown(with: try makeKeyEvent(keyCode: 36, characters: "\r"))
        destructivePanel.keyDown(with: try makeKeyEvent(keyCode: 76, characters: "\r"))
        XCTAssertNil(destructiveOutcome, "Return / Keypad Enter must not trigger destructive quit")
        destructivePanel.keyDown(with: try makeKeyEvent(keyCode: 53, characters: "\u{1b}"))
        XCTAssertEqual(destructiveOutcome, .cancel)

        var enableOutcome: MoriDialogResult?
        let enablePanel = MoriDialogPanelPresenter.makePanel(content: .enableProtection()) { outcome in
            enableOutcome = outcome
        }
        defer { enablePanel.close() }
        XCTAssertEqual(enablePanel.level, .modalPanel)
        enablePanel.keyDown(with: try makeKeyEvent(keyCode: 36, characters: "\r"))
        XCTAssertEqual(enableOutcome, .primary)

        var noticeOutcome: MoriDialogResult?
        let noticePanel = MoriDialogPanelPresenter.makePanel(
            content: MoriDialogContent(tone: .pass, icon: .checkmark, title: "设置已保存", message: "正在重新检测出口。")
        ) { outcome in
            noticeOutcome = outcome
        }
        defer { noticePanel.close() }
        noticePanel.keyDown(with: try makeKeyEvent(keyCode: 53, characters: "\u{1b}"))
        XCTAssertEqual(noticeOutcome, .primary)

        // 5. Re-entrancy guard blocks nested runModal immediately while an active panel exists.
        MoriDialogPanelPresenter.withSimulatedActivePanel(destructivePanel) {
            XCTAssertTrue(MoriDialogPanelPresenter.isPresenting)
            let nested = MoriDialogPanelPresenter.runModal(content: .pauseProtection())
            XCTAssertEqual(nested, .cancel)
        }
        XCTAssertFalse(MoriDialogPanelPresenter.isPresenting)
    }

    @MainActor
    func testDiagnosticsPreviewCopyAndExportFailure() async throws {
        let (model, directory) = try makeFixtureModel()
        let json = try model.exportDiagnosticsJSON(appVersion: "1")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let sheet = MoriDiagnosticsPreviewSheet(exportResult: .success(json), pasteboard: board,
                                                chooseExportURL: { directory })
        let window = try await hostInWindow(sheet, width: 660, height: 500)
        defer { window.close() }
        try clickLabel("复制报告", in: window)
        assertContains(try capture(window).0, "已复制")
        XCTAssertEqual(board.string(forType: .string), json)
        try clickLabel("导出文件", in: window)
        assertContains(try capture(window).0, "保存失败，请检查文件夹权限后重试")

        let broken = MoriDiagnosticsPreviewSheet(exportResult: .failure(POSIXError(.EIO)))
        let text = try await renderInWindow(broken, width: 660, height: 320).0
        assertContains(text, "生成诊断报告失败，请重新检测后再试")
        assertExcludes(text, "Input/output error")
        assertExcludes(text, "已隐藏公网 IP 和密钥")
    }

    @MainActor
    func testInvalidRegionAndPinnedIPMessagesInSettings() async throws {
        let (model, _) = try makeFixtureModel()
        var settings = model.state.settings
        settings.pinEnabled = true
        settings.pinnedIP = "8.8.4.4"
        XCTAssertTrue(model.saveSettings(settings))
        model.clearNotice()
        let window = try await hostInWindow(MoriView(model: model, initialPage: .settings), width: 1080, height: 1220)
        defer { window.close() }
        window.makeKey()
        try clickLabel("8.8.4.4", in: window)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("127.0.0.1", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        assertContains(try capture(window).0, "请填写公网 IP，不能使用本机、局域网或代理虚拟地址")
        XCTAssertEqual(model.state.settings.pinnedIP, "8.8.4.4")

        // The picker already excludes restricted regions. Exercise validation at the save boundary as well.
        settings.country = "HK"
        XCTAssertFalse(model.saveSettings(settings))
        let validationOCR = try await waitUntilDialogContains("无法保存设置", in: window)
        XCTAssertFalse(window.firstResponder is NSTextView, "Opening modal dialog must resign background TextField focus")
        assertContains(validationOCR, "无法保存设置")
        assertContains(validationOCR, "香港（HK）为受限地区，请选择其他地区")
        assertExcludes(validationOCR, "Mori")
        try clickDialogButton("知道了", in: window)
        try await waitUntil { model.noticeDialog == nil }
    }

    @MainActor
    func testSavedEventsAndEmptyCategoriesInWindow() async throws {
        let (model, directory) = try makeFixtureModel()
        let oldMessage = "尚不能解除锁定：启动许可与当前保护规则的指纹不一致"
        let oldEvent = MoriEvent(text: oldMessage, category: .gate, level: .fail)
        let stored = try JSONEncoder().encode([oldEvent])
        let historyDirectory = directory.appendingPathComponent("legacy")
        try FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: false)
        let historyURL = historyDirectory.appendingPathComponent("events.json")
        try stored.write(to: historyURL)
        let savedModel = MoriModel(store: StateStore(directory: historyDirectory), startMonitoring: false)
        let (history, _) = try await renderInWindow(MoriView(model: savedModel, initialPage: .activity, initialEventFilter: .gate))
        assertContains(history, "暂无法解锁：保护规则已变更")
        XCTAssertEqual(savedModel.events.first { $0.id == oldEvent.id }?.text, oldMessage)
        let persisted = try JSONDecoder().decode([MoriEvent].self, from: Data(contentsOf: historyURL))
        XCTAssertEqual(persisted.first { $0.id == oldEvent.id }?.text, oldMessage)

        let window = try await hostInWindow(MoriView(model: model, initialPage: .activity, initialEventFilter: .process),
                                            width: 980, height: 720)
        defer { window.close() }
        assertContains(try capture(window).0, "当前分类下还没有记录")
        model.events = []
        try clickLabel("全部", in: window)
        assertContains(try capture(window).0, "还没有事件记录")
    }

    @MainActor
    func testOverviewL2BlockRecoveryActionAndNonBlockingFailReminder() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), nicDNSFailing: true)
        defer { model.cancelAudit() }
        model.updateCheckAction(.warn, for: .leakNICDNS)
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }

        // Non-blocking .fail in standard mode (warnCount == 0, nonBlockingIssueCount == 1) must surface reminder pill
        // and must NOT claim "1 项阻断" or "全部通过".
        let (standardText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        assertContains(standardText, "1 项提醒")
        assertExcludes(standardText, "1 项阻断")
        assertExcludes(standardText, "硬门禁全部通过")

        // Switch failing leak.nic_dns to .block before full L2 completes:
        // Overview must cite "物理网卡 DNS" (not "多目标出口一致性") and offer a direct "重新全检" button.
        model.updateCheckAction(.block, for: .leakNICDNS)
        try await waitUntil { model.state.lockedReason != nil }
        let (blockedText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        assertContains(blockedText, "阻断项 \(model.auditReport.blockingPassCount)/\(model.auditReport.blockingTotalCount) 通过")
        assertContains(blockedText, "已锁定")
        assertContains(blockedText, "网卡 DNS")
        assertContains(blockedText, "检查并解锁")
        assertExcludes(blockedText, "多站点出口一致性")
    }

    @MainActor
    func testIPAttributeBadgeShowsPrefixedDatacenterLabelAcrossGateAndOverview() async throws {
        let (model, _) = try makeFixtureModel(
            trustScore: 80,
            isResidential: false,
            isDatacenter: true
        )
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        let (gateText, _) = try renderView(
            EnvironmentGateView(model: model).padding(20),
            width: 900, scheme: .light
        )
        assertContains(gateText, "IP 属性")
        assertContains(gateText, "机房 IP")
        assertExcludes(gateText, "数据中心")
        assertExcludes(gateText, "住宅宽带")

        let (overviewText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .dark
        )
        assertContains(overviewText, "80 / 100")
        assertContains(overviewText, "机房 IP")
        assertExcludes(overviewText, "数据中心")
    }

    @MainActor
    func testCheckRowSummaryColumnAlignsAcrossHardAndConfigurableRows() async throws {
        let (model, _) = try makeFixtureModel()
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        let hardItem = try XCTUnwrap(model.auditReport.check(.egressCountry))
        let configurableItem = try XCTUnwrap(model.auditReport.check(.egressConsistency))
        XCTAssertEqual(hardItem.enforcement, .hard)
        guard case .configurable = configurableItem.enforcement else {
            return XCTFail("Expected egressConsistency to be configurable")
        }

        // 1. Policy controls for both .hard and .configurable must fit inside the unified trailing column width.
        let hardControlWidth = NSHostingView(rootView: MoriCheckPolicyControl(item: hardItem) { _ in }).fittingSize.width
        let configurableControlWidth = NSHostingView(rootView: MoriCheckPolicyControl(item: configurableItem) { _ in }).fittingSize.width
        XCTAssertLessThanOrEqual(hardControlWidth, EnvironmentGateView.policyColumnMinWidth)
        XCTAssertLessThanOrEqual(configurableControlWidth, EnvironmentGateView.policyColumnMinWidth)

        // 2. Every check's title plus its possible inline pills must fit within titleColumnWidth without truncation.
        for checkID in CheckID.allCases {
            let titleHost = NSHostingView(
                rootView: HStack(spacing: 7) {
                    Text(checkID.title)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                    if case .heavy = checkID.blockingToggleNotice {
                        MoriPill(text: checkID.domain == .fingerprint ? "较耗时" : "需联网", tone: .neutral, compact: true)
                    }
                    MoriPill(text: "正在阻断", tone: .fail, compact: true)
                }
            )
            XCTAssertLessThanOrEqual(
                titleHost.fittingSize.width,
                EnvironmentGateView.titleColumnWidth,
                "Title + pills for \(checkID.rawValue) (\(checkID.title)) exceeds titleColumnWidth"
            )
        }

        // 3. Render full EnvironmentGateView and verify collapsed summary column leading alignment across hard & configurable rows.
        _ = NSApplication.shared
        let palette = MoriPalette.resolved(for: .light)
        let scale = 2

        func renderGate(width: CGFloat) throws -> (CGImage, NSBitmapImageRep, [Range<Int>]) {
            let renderer = ImageRenderer(
                content: EnvironmentGateView(model: model)
                    .padding(20)
                    .frame(width: width)
                    .background(palette.windowBg)
                    .environment(\.colorScheme, .light)
            )
            renderer.scale = CGFloat(scale)
            let image = try XCTUnwrap(renderer.cgImage, "Failed to render EnvironmentGateView")
            let bitmap = NSBitmapImageRep(cgImage: image)
            let iconCenterX = 38 * scale
            let iconRuns = pixelRuns(in: image, atX: iconCenterX) { pixel in
                pixel.redComponent < 0.95 || pixel.greenComponent < 0.95 || pixel.blueComponent < 0.95
            }.filter { $0.count >= 34 && $0.count <= 46 }
            XCTAssertGreaterThanOrEqual(iconRuns.count, 22, "Expected at least 22 status icon bands, found \(iconRuns.count)")
            return (image, bitmap, Array(iconRuns.suffix(22)))
        }

        func isNonWhite(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent < 0.96 || color.greenComponent < 0.96 || color.blueComponent < 0.96
        }

        func firstInkX(_ bitmap: NSBitmapImageRep, in rowBand: Range<Int>, range: Range<Int>) -> CGFloat? {
            for x in (range.lowerBound * scale)..<(range.upperBound * scale) {
                for y in rowBand {
                    if isNonWhite(bitmap, x, y) {
                        return CGFloat(x) / CGFloat(scale)
                    }
                }
            }
            return nil
        }

        func lastInkX(_ bitmap: NSBitmapImageRep, in rowBand: Range<Int>, range: Range<Int>) -> CGFloat? {
            for x in stride(from: range.upperBound * scale - 1, through: range.lowerBound * scale, by: -1) {
                for y in rowBand {
                    if isNonWhite(bitmap, x, y) {
                        return CGFloat(x) / CGFloat(scale)
                    }
                }
            }
            return nil
        }

        // At 840pt width, check leading X alignment across both hard and configurable rows in multiple domains.
        let (_, wideBitmap, wideRows) = try renderGate(width: 840)
        // Canonical indices: 0=.netTransport (hard), 2=.egressCountry (hard), 5=.egressConsistency (configurable),
        // 19=.gateProcessIntegrity (hard), 21=.gateCLIEnv (configurable).
        let expectedSummaryStart: CGFloat = 20 + 8 + 20 + 12 + EnvironmentGateView.titleColumnWidth + 12 // 322pt
        for idx in [0, 2, 5, 19, 21] {
            let x = try XCTUnwrap(firstInkX(wideBitmap, in: wideRows[idx], range: 295..<520), "No summary ink in row \(idx)")
            XCTAssertEqual(x, expectedSummaryStart, accuracy: 2.0,
                           "Row \(idx) summary leading X (\(x)pt) drifted from expected \(expectedSummaryStart)pt")
        }
        let hardEgressX = try XCTUnwrap(firstInkX(wideBitmap, in: wideRows[2], range: 295..<520))
        let configEgressX = try XCTUnwrap(firstInkX(wideBitmap, in: wideRows[5], range: 295..<520))
        XCTAssertEqual(hardEgressX, configEgressX, accuracy: 1.0,
                       "Summary leading X misaligned between hard (\(hardEgressX)pt) and configurable (\(configEgressX)pt) rows")

        // 4. At narrow 580pt width where both summaries truncate, the hard row summary must stop before the unified policy column
        // instead of bleeding into the extra width left by the narrower lock badge.
        let narrowWidth: CGFloat = 580
        let (_, narrowBitmap, narrowRows) = try renderGate(width: narrowWidth)
        let policySlotStart = Int(narrowWidth - 20 - 8 - EnvironmentGateView.policyColumnMinWidth) // 460pt
        let summaryMaxAllowed = narrowWidth - 20 - 8 - EnvironmentGateView.policyColumnMinWidth - 12 // 448pt
        let hardLastSummaryX = try XCTUnwrap(lastInkX(narrowBitmap, in: narrowRows[2], range: 320..<policySlotStart))
        let configLastSummaryX = try XCTUnwrap(lastInkX(narrowBitmap, in: narrowRows[5], range: 320..<policySlotStart))
        XCTAssertLessThanOrEqual(hardLastSummaryX, summaryMaxAllowed + 1.0,
                                 "Hard row summary bled past unified policy slot: \(hardLastSummaryX)pt > \(summaryMaxAllowed)pt")
        XCTAssertLessThanOrEqual(configLastSummaryX, summaryMaxAllowed + 1.0,
                                 "Configurable row summary bled past unified policy slot: \(configLastSummaryX)pt > \(summaryMaxAllowed)pt")
    }
}
