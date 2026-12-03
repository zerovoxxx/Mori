import AppKit
import SwiftUI
import Vision
import XCTest
@testable import MoriCore
@testable import MoriApp

private final class PresentationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var valueStorage = 0
    var value: Int { lock.withLock { valueStorage } }
    func increment() { lock.withLock { valueStorage += 1 } }
}

final class EnvironmentGatePresentationTests: XCTestCase {
    @MainActor
    private func makeFixtureModel(transport: NetworkTransport = .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7890)!),
                                  nicDNSFailing: Bool = false,
                                  trustScore: Double = 92,
                                  onTrustScoreQuery: (@Sendable () -> Void)? = nil) throws -> (MoriModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let now = Date()
        var probes = ProtectionProbes()
        probes.connection = { NetworkInspection(health: .healthy(interface: transport.summary), transport: transport) }
        probes.exit = { _ in .known(ExitObservation(ip: "8.8.4.4", country: "JP", timestamp: now)) }
        probes.processes = { _, _ in
            let url = URL(fileURLWithPath: "/bin/echo")
            let installs = ClaudeInstallations(cliCommands: [url], nativeExecutables: [InstallationDiscovery.canonical(url.path)])
            return (installs, ProcessInspection(targets: []), LaunchTarget.select(installs))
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
                    trustScore: trustScore, isResidential: true, isDatacenter: false,
                    isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
                ))
            },
            dnsLeak: { _ in
                .success(DNSLeakObservation(resolvers: [
                    DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
                ]))
            },
            stun: { transport, force in
                if case .systemHTTPS = transport, !force {
                    return STUNObservation(mode: .skippedSystemHTTPS)
                }
                return STUNObservation(mode: force ? .forcedSystemHTTPS : .autoTunnel,
                                       mappedIPs: ["8.8.4.4"], respondedServers: ["stun.cloudflare.com:3478"])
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
        let model = MoriModel(store: StateStore(directory: dir), startMonitoring: false, probes: probes)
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
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: width, height: height),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        defer { window.close() }

        window.contentView = NSHostingView(
            rootView: view
                .frame(width: width, height: height)
                .environment(\.colorScheme, scheme)
        )
        window.orderFrontRegardless()
        window.display()
        try await Task.sleep(nanoseconds: 80_000_000)

        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        window.display()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let cgImage = try XCTUnwrap(bitmap.cgImage)
        return (try ocrImage(cgImage), cgImage)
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
                "保护概览", "环境门禁检测", "出口与规则", "保护测试", "事件记录", "统一环境门禁",
                "立即全检", "隐藏 IP", "打开原站", "导出脱敏诊断", "强制实测 UDP",
                "Cloudflare 出口", "Claude AI 出口",
                "已跳过", "硬门禁", "均衡守护", "严格门禁", "已逐项微调", "连接状态",
                "Wi-Fi", "USB LAN", "en0", "en7", "Net.Coffee", "IP2PROXY", "22 项统一门禁全景矩阵"
            ]
            try VNImageRequestHandler(cgImage: band).perform([request])
            lines += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return lines.joined(separator: "\n")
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
            .replacingOccurrences(of: "出与规则", with: "出口与规则")
            .filter { $0.isLetter || $0.isNumber }
    }

    private func assertContains(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(norm(text).contains(norm(needle)), "Missing rendered text: \(needle)\n--- OCR ---\n\(text)", file: file, line: line)
    }

    private func assertExcludes(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(norm(text).contains(norm(needle)), "Unexpected rendered text: \(needle)\n--- OCR ---\n\(text)", file: file, line: line)
    }

    // MARK: - AC-04 & AC-05: Dual-Pane Shell, Light/Dark Adaptive Appearance, Overview Hero + 22-Cell Matrix + 2-Col Ledger

    @MainActor
    func testAC04AndAC05_DualPaneShellLightDarkAndOverviewLayout() async throws {
        XCTAssertEqual(MoriPage.allCases.count, 5)
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        // Render Overview in real NSWindow at 1080x800 (Light)
        let (lightText, lightImg) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        for tab in ["保护概览", "环境门禁检测", "出口与规则", "保护测试", "事件记录"] {
            assertContains(lightText, tab)
        }
        assertContains(lightText, "Mori")
        assertContains(lightText, "统一环境门禁")
        assertContains(lightText, model.configFingerprintShort)
        assertContains(lightText, "保护运行中")
        assertContains(lightText, "启动 Claude Desktop")
        assertContains(lightText, "启动 Claude Code")
        assertContains(lightText, "22 项统一门禁全景矩阵")
        assertContains(lightText, "展开全部 22 项")
        for stateLabel in ["通过", "告警", "失败", "未知", "跳过"] {
            assertContains(lightText, stateLabel)
        }
        assertContains(lightText, "网络路径与当前出口")
        assertContains(lightText, "受保护进程与安装入口")
        assertContains(lightText, "物理网卡 DNS")
        assertExcludes(lightText, "ACCOUNT")
        assertExcludes(lightText, "Coffee检测")
        assertExcludes(lightText, "VPN检测")

        // Render Overview in real NSWindow at 980x720 (Dark)
        let (darkText, darkImg) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 980, height: 720, scheme: .dark
        )
        assertContains(darkText, "保护概览")
        assertContains(darkText, "22 项统一门禁全景矩阵")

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
        assertContains(lockedText, "重新检查并解锁")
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
        for headerItem in ["环境门禁检测", "隐藏 IP", "打开原站", "导出脱敏诊断", "立即全检"] {
            assertContains(winGateText, headerItem)
        }
        assertExcludes(winGateText, "异常项置顶")

        // 2. Render full scrolling EnvironmentGateView with leak.nic_dns expanded
        let (fullText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .leakNICDNS).padding(20),
            width: 900, scheme: .light
        )
        for expected in [
            "国内参照", "Cloudflare 出口", "Claude AI 出口", "信任评分", "Net.Coffee",
            "VPN", "Proxy", "Tor", "爬虫", "滥用",
            "22 项统一门禁全景矩阵", "全部 22 项", "需关注", "硬门禁", "可配置",
            "按 6 大域固定顺序排列",
            "物理网卡", "连接状态", "静态 DNS", "scutil scoped", "单卡判定",
            "Wi-Fi", "USB LAN", "en0", "en7", "8.8.4.4", "Claude 出口历史"
        ] {
            assertContains(fullText, expected)
        }
        assertExcludes(fullText, "异常项置顶")

        // Verify all 6 domains appear strictly in canonical fixed order!
        let normalizedFull = norm(fullText)
        let domainMarkers = [
            "网络路径与接管安全",
            "出口合规一致性与生态可用性",
            "IP信誉与网络画像",
            "协议与旁路防泄露",
            "系统与浏览器环境指纹审计",
            "进程门禁与CLI运行卫生"
        ]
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
        assertContains(udpText, "强制实测 UDP")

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
        assertContains(sheetText, "脱敏诊断报告预览")
        assertContains(sheetText, "appVersion")
        assertContains(sheetText, "复制 JSON")
        assertContains(sheetText, "导出文件")
        assertExcludes(sheetText, "8.8.4.4")
        assertExcludes(sheetText, "sk-super-secret-999")

        // 6. Inline switch Configurable IP checks to .skip -> renders 已跳过 and executes zero intelligence queries on recheck
        model.updateCheckAction(.skip, for: .ipTrustScore)
        model.updateCheckAction(.skip, for: .ipRiskFlags)
        model.updateCheckAction(.skip, for: .ipNetworkType)
        XCTAssertEqual(model.auditReport.check(.ipTrustScore)?.status, .skip)
        let (skippedText, _) = try renderView(
            EnvironmentGateView(model: model, initialExpandedCheckID: .ipTrustScore).padding(20),
            width: 900, scheme: .light
        )
        assertContains(skippedText, "已跳过")

        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(trustQueries.value, 1, "Skipped IP checks must invoke zero intelligence probes on recheck")

        // 7. Inline switch failing leak.nic_dns to block -> blocks recovery with explicit blocker reason
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        model.updateCheckAction(.block, for: .leakNICDNS)
        model.realStopTest()
        XCTAssertNotNil(model.state.lockedReason)
        model.recover()
        try await waitUntil { model.notice.contains("尚不能解除锁定") }
        XCTAssertTrue(model.notice.contains("物理网卡 DNS"), "Notice should cite the blocking check: \(model.notice)")
        XCTAssertNotNil(model.state.lockedReason)
    }

    // MARK: - AC-07: Settings 2 Preset Modes, Custom-Tuned Pill, Expanded Options, No Demo Controls

    @MainActor
    func testAC07_SettingsTwoPresetModesExpandedOptionsAndValidation() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }

        // Configure customHTTPS + custom-tuned action so all expanded settings & "已逐项微调" badge are exercised!
        var settings = model.state.settings
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = "https://reputation.example/check"
        settings.auditPolicy.setAction(.block, for: .leakNICDNS)
        model.saveSettings(settings)
        try await waitUntil { !model.checking }

        let (settingsText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .settings),
            width: 1080, height: 1550, scheme: .light
        )
        for expected in [
            "目标地区与 10 国受限防护",
            "均衡守护", "严格门禁", "已逐项微调",
            "严格物理网卡 DNS", "多目标出口严格同 IP", "节点已禁用 UDP 策略",
            "IP 信誉数据源", "Net.Coffee", "自定义 HTTPS 信誉源", "本地 IP2PROXY.BIN", "关闭信誉源",
            "HTTPS 接口地址", "X-API-Key", "风险阻断阈值", "缓存天数",
            "4 源 ASN", "PeeringDB",
            "指定出口 IP", "保护对象与安装位置", "Claude Desktop 路径", "Claude Code 路径",
            "保存并重新检查"
        ] {
            assertContains(settingsText, expected)
        }
        assertExcludes(settingsText, "轻量快速")
        assertExcludes(settingsText, "仅硬门禁")
        assertExcludes(settingsText, "试输 CN")

        // Verify restricted country validation fails immediately
        for code in ["CN", "HK"] {
            var restricted = model.state.settings
            restricted.country = code
            XCTAssertNotNil(restricted.validationError, "\(code) must be rejected by validationError")
        }
    }

    // MARK: - AC-08: Protection Tests (6 Sandbox Drills) & Categorized Event Log

    @MainActor
    func testAC08_ProtectionTestsSixDrillsAndCategorizedEvents() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }

        model.simulate("L2 可配项阻断")
        let (testsText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .tests),
            width: 1080, height: 800, scheme: .light
        )
        for drill in ["网络超时", "地区漂移", "10国受限(CN)", "IP 不匹配", "代理退出", "L2 可配项阻断"] {
            assertContains(testsText, drill)
        }
        assertContains(testsText, "测试真实急停")
        assertContains(testsText, "保留运行中的 Claude 进程")

        // Events page: 5 filter pills + real category filtering + IP masking
        model.record("检测到出口 8.8.4.4 切换测试", category: .gate, level: .warn)
        model.record("策略更新条目仅在策略分类可见", category: .policy, level: .info)
        model.record("审计基线条目仅在审计分类可见", category: .audit, level: .pass)
        model.hideIP = true
        let (eventsText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .activity, initialEventFilter: .gate),
            width: 1080, height: 800, scheme: .dark
        )
        for filterLabel in ["全部记录", "门禁审计", "启动许可", "策略配置", "进程监测"] {
            assertContains(eventsText, filterLabel)
        }
        assertContains(eventsText, "切换测试")
        assertExcludes(eventsText, "策略更新条目仅在策略分类可见")
        assertExcludes(eventsText, "审计基线条目仅在审计分类可见")
        assertExcludes(eventsText, "8.8.4.4")
    }

    @MainActor
    func testOverviewL2BlockRecoveryActionAndNonBlockingFailReminder() async throws {
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), nicDNSFailing: true)
        defer { model.cancelAudit() }
        model.enableProtection()
        try await waitUntil { model.state.enabled && !model.checking }
        await model.runColdStartLocalAudit()

        // Non-blocking .fail in standard mode (warnCount == 0, nonBlockingIssueCount == 1) must surface reminder pill
        // and must NOT claim "1 项阻断" or "全部通过".
        let (standardText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        assertContains(standardText, "1 项非阻断提醒")
        assertExcludes(standardText, "1 项阻断")
        assertExcludes(standardText, "硬门禁全部通过")

        // Switch failing leak.nic_dns to .block before full L2 completes:
        // Overview must cite "物理网卡 DNS" (not "多目标出口一致性") and offer a direct "重新全检" button.
        model.updateCheckAction(.block, for: .leakNICDNS)
        let (blockedText, _) = try await renderInWindow(
            MoriView(model: model, initialPage: .overview),
            width: 1080, height: 800, scheme: .light
        )
        assertContains(blockedText, "L2 门禁已阻断新启动")
        assertContains(blockedText, "物理网卡 DNS")
        assertContains(blockedText, "重新全检")
        assertExcludes(blockedText, "多目标出口一致性")
    }
}
