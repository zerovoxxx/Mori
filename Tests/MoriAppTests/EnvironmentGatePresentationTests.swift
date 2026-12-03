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
                    asn: 15169, organization: "Example ISP", timezone: "Asia/Tokyo",
                    trustScore: 92, isResidential: true, isDatacenter: false,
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
                                      state: .disconnected, staticDNS: ["8.8.8.8"]),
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
    private func renderView<V: View>(_ view: V, width: CGFloat = 1080) throws -> (String, CGImage) {
        _ = NSApplication.shared
        let wrapped = view
            .frame(width: width)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "Failed to render SwiftUI view")
        var lines: [String] = []
        for y in stride(from: 0, to: image.height, by: 1100) {
            let height = min(1300, image.height - y)
            let band = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height)))
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.customWords = [
                "保护概览", "环境门禁检测", "出口与规则", "保护测试", "事件记录",
                "立即全检", "隐藏 IP", "打开原站", "导出脱敏诊断", "强制实测 UDP",
                "已跳过", "硬门禁", "Wi-Fi", "USB LAN", "en0", "en7", "Net.Coffee", "IP2PROXY"
            ]
            try VNImageRequestHandler(cgImage: band).perform([request])
            lines += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return (lines.joined(separator: "\n"), image)
    }

    @MainActor
    private func windowOCR(_ window: NSWindow) throws -> String {
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        window.display()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.recognitionLevel = .accurate
        request.customWords = ["保护概览", "环境门禁检测", "出口与规则", "保护测试", "事件记录", "门禁清单健康汇总"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func norm(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "eno", with: "en0")
            .replacingOccurrences(of: "出与规则", with: "出口与规则")
            .filter { $0.isLetter || $0.isNumber }
    }

    private func assertContains(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(norm(text).contains(norm(needle)), "Missing rendered text: \(needle)\n--- OCR ---\n\(text)", file: file, line: line)
    }

    private func assertExcludes(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(norm(text).contains(norm(needle)), "Unexpected rendered text: \(needle)", file: file, line: line)
    }

    // MARK: - AC-10 & AC-12: Sidebar 5 Tabs, Overview Summary, Settings Validation

    @MainActor
    func testAC10AndAC12_SidebarFiveTabsNoLegacyAndOverviewAndSettingsRender() async throws {
        XCTAssertEqual(MoriPage.allCases.count, 5)
        let (model, _) = try makeFixtureModel()
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 1080, height: 800),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        window.contentView = NSHostingView(rootView: MoriView(model: model, initialPage: .overview)
            .frame(width: 1080, height: 800).environment(\.colorScheme, .light))
        window.orderFrontRegardless()
        window.display()
        try await Task.sleep(nanoseconds: 60_000_000)

        let overviewText = try windowOCR(window)
        for tab in ["保护概览", "环境门禁检测", "出口与规则", "保护测试", "事件记录"] {
            assertContains(overviewText, tab)
        }
        assertExcludes(overviewText, "Coffee检测")
        assertExcludes(overviewText, "VPN检测")
        assertContains(overviewText, "门禁清单健康汇总")
        assertContains(overviewText, "查看环境门禁检测")

        // Settings page rendered in a real NSWindow + NSHostingView (presets, strict NIC DNS, IP reputation, HK restriction)
        let settingsWindow = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 1080, height: 1400),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.appearance = NSAppearance(named: .aqua)
        defer { settingsWindow.close() }
        settingsWindow.contentView = NSHostingView(rootView: MoriView(model: model, initialPage: .settings)
            .frame(width: 1080, height: 1400).environment(\.colorScheme, .light))
        settingsWindow.orderFrontRegardless()
        settingsWindow.display()
        try await Task.sleep(nanoseconds: 60_000_000)

        let settingsText = try windowOCR(settingsWindow)
        assertContains(settingsText, "门禁策略预设")
        assertContains(settingsText, "严格物理网卡")
        assertContains(settingsText, "IP 信誉数据源")
        assertContains(settingsText, "Net.Coffee")
        assertContains(settingsText, "保存并重新检查")
        var restricted = model.state.settings
        restricted.country = "HK"
        XCTAssertNotNil(restricted.validationError)
    }

    // MARK: - AC-11: EnvironmentGateView 22 Checks, Multi-NIC Details, Forced UDP, Inline Skip/Block, Hide IP

    @MainActor
    func testAC11_EnvironmentGateFullChecklistMultiNICSkipBlockAndHideIP() async throws {
        let trustQueries = PresentationCounter()
        let (model, _) = try makeFixtureModel(nicDNSFailing: true, onTrustScoreQuery: {
            trustQueries.increment()
        })
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.checks.count, 22)
        XCTAssertEqual(trustQueries.value, 1)

        // 1. Render full EnvironmentGateView with hideIP = false
        let (fullText, _) = try renderView(EnvironmentGateView(model: model, appVersion: "1.0").padding(20), width: 960)
        for expected in [
            "统一环境门禁检测", "立即全检", "隐藏 IP", "打开原站", "导出脱敏诊断",
            "网络路径与接管安全", "出口合规", "IP 信誉与网络画像", "协议与旁路防泄露",
            "系统与浏览器环境指纹审计", "进程",
            "物理网卡 DNS 安全", "Wi-Fi", "USB LAN", "en0", "en7", "强制实测 UDP",
            "8.8.4.4"
        ] {
            assertContains(fullText, expected)
        }

        // 2. Toggle hideIP = true -> public IPs masked as ••••••••
        model.hideIP = true
        let (maskedText, _) = try renderView(EnvironmentGateView(model: model, appVersion: "1.0").padding(20), width: 960)
        assertExcludes(maskedText, "8.8.4.4")
        assertExcludes(maskedText, "114.114.114.114")

        // 3. Inline switch Configurable check (ip.trust_score + ip.risk_flags + ip.network_type) to skip -> renders 已跳过 and zero probe calls on recheck
        model.updateCheckAction(.skip, for: .ipTrustScore)
        model.updateCheckAction(.skip, for: .ipRiskFlags)
        model.updateCheckAction(.skip, for: .ipNetworkType)
        XCTAssertEqual(model.auditReport.check(.ipTrustScore)?.status, .skip)
        let (skippedText, _) = try renderView(EnvironmentGateView(model: model, appVersion: "1.0").padding(20), width: 960)
        assertContains(skippedText, "已跳过")

        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(trustQueries.value, 1, "Skipped IP checks must invoke zero intelligence probes on recheck")

        // 4. Inline switch failing leak.nic_dns to block -> blocks launchDesktop & recover with explicit reason!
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
}
