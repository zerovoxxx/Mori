import AppKit
import SwiftUI
import Vision
import XCTest
@testable import MoriCore
@testable import MoriApp

private final class PopoverTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

private final class PopoverTestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set(_ newValue: Bool) { lock.withLock { flag = newValue } }
}

private struct CompactMenuBarProposal: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

final class MenuBarPopoverPresentationTests: XCTestCase {
    @MainActor
    private func makeFixtureModel(
        transport: NetworkTransport = .tunnel(["utun4"]),
        exitIP: String = "8.8.4.4",
        exitCountry: String = "JP",
        targetCountry: String = "JP",
        nicDNSFailing: Bool = false,
        cleanBackupNIC: Bool = false,
        extraWarnings: Bool = false,
        trustScore: Double = 94,
        lockedReason: String? = nil,
        onConsistency: (@Sendable () async -> Void)? = nil,
        onEcosystem: (@Sendable () -> Void)? = nil,
        onIntelligence: (@Sendable () -> Void)? = nil,
        onDNSLeak: (@Sendable () -> Void)? = nil,
        onForcedSTUN: (@Sendable () -> Void)? = nil,
        onBrowserRender: (@Sendable () -> Void)? = nil
    ) throws -> (MoriModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        var initialState = ProtectionState()
        initialState.lockedReason = lockedReason
        initialState.settings.country = targetCountry
        try StateStore(directory: dir).save(initialState)

        let now = Date()
        var probes = ProtectionProbes()
        probes.connection = { NetworkInspection(health: .healthy(interface: transport.summary), transport: transport) }
        probes.exit = { _ in .known(ExitObservation(ip: exitIP, country: exitCountry, timestamp: now)) }
        probes.processes = { _, _ in
            let url = URL(fileURLWithPath: "/bin/echo")
            let installs = ClaudeInstallations(cliCommands: [url], nativeExecutables: [InstallationDiscovery.canonical(url.path)])
            return (installs, ProcessInspection(targets: []), LaunchTarget.select(installs))
        }
        probes.auditProbes = GateAuditRunner.Probes(
            consistency: { _ in
                await onConsistency?()
                return EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: exitIP, country: exitCountry, timestamp: now)),
                    claude: .success(ExitObservation(ip: exitIP, country: exitCountry, timestamp: now)),
                    domesticIP: "114.114.114.114"
                )
            },
            ecosystem: { _ in
                onEcosystem?()
                return EcosystemObservation(
                    endpoints: [
                        EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 85, reachable: true),
                        EcosystemEndpointProbe(host: "api.anthropic.com", httpStatus: 401, milliseconds: 92, reachable: true),
                        EcosystemEndpointProbe(host: "www.anthropic.com", httpStatus: 200, milliseconds: 88, reachable: true),
                    ],
                    serviceIndicator: extraWarnings ? "minor" : "none"
                )
            },
            intelligence: { ip, _, _, _ in
                onIntelligence?()
                let location = ["US": ("United States", "San Jose"), "SG": ("Singapore", "Singapore")][exitCountry] ?? ("Japan", "Tokyo")
                return .success(IPIntelligenceData(
                    providerName: "Net.Coffee",
                    providerKind: .netCoffee,
                    ip: ip,
                    country: location.0,
                    countryCode: exitCountry,
                    city: location.1,
                    cidr: "8.8.4.0/24",
                    asn: 15169,
                    organization: extraWarnings ? "Datacenter Cloud" : "Example Residential ISP",
                    timezone: exitCountry == "US" ? "America/Los_Angeles" : "Asia/Tokyo",
                    trustScore: trustScore,
                    isResidential: !extraWarnings,
                    isDatacenter: extraWarnings,
                    isVPN: false,
                    isProxy: false,
                    isTor: false,
                    isCrawler: false,
                    isAbuser: false
                ))
            },
            dnsLeak: { _ in
                onDNSLeak?()
                return .success(DNSLeakObservation(resolvers: extraWarnings ? [] : [
                    DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
                ]))
            },
            stun: { activeTransport, force in
                if force { onForcedSTUN?() }
                if case .systemHTTPS = activeTransport, !force {
                    return STUNObservation(mode: .skippedSystemHTTPS)
                }
                return STUNObservation(
                    mode: force ? .forcedSystemHTTPS : .autoTunnel,
                    mappedIPs: [exitIP],
                    respondedServers: ["stun.cloudflare.com:3478"]
                )
            },
            ipv6: {
                HostIPv6Observation(activeServices: [
                    HostIPv6Service(name: "Wi-Fi", device: "en0", ipv6Enabled: extraWarnings, active: true)
                ])
            },
            nicDNS: {
                HostNICDNSObservation(services: [
                    RawPhysicalNICDNS(
                        serviceName: "Wi-Fi",
                        hardwarePort: "Wi-Fi",
                        device: "en0",
                        priority: 1,
                        state: .active,
                        staticDNS: nicDNSFailing ? ["223.5.5.5"] : ["1.1.1.1"],
                        scopedLiveDNS: nicDNSFailing ? ["202.96.128.86"] : ["1.1.1.1"]
                    ),
                    RawPhysicalNICDNS(
                        serviceName: "USB LAN",
                        hardwarePort: "USB LAN",
                        device: "en7",
                        priority: 2,
                        state: .disconnected,
                        staticDNS: cleanBackupNIC ? ["1.1.1.1"] : []
                    ),
                    RawPhysicalNICDNS(
                        serviceName: "Disabled Ethernet",
                        hardwarePort: "Ethernet",
                        device: "en6",
                        priority: 3,
                        state: .disabled,
                        staticDNS: ["223.5.5.5"]
                    ),
                ])
            },
            hostTimezone: {
                if extraWarnings {
                    return HostTimezoneObservation(identifier: "Asia/Shanghai", offsetMinutes: 480)
                }
                return HostTimezoneObservation(
                    identifier: exitCountry == "US" ? "America/Los_Angeles" : "Asia/Tokyo",
                    offsetMinutes: exitCountry == "US" ? -480 : 540
                )
            },
            hostLocale: {
                if extraWarnings {
                    return HostLocaleObservation(appleLocale: "zh_CN", systemLanguages: ["zh-Hans-CN"], desktopLanguages: ["zh-CN"])
                }
                return HostLocaleObservation(
                    appleLocale: exitCountry == "US" ? "en_US" : "ja_JP",
                    systemLanguages: [exitCountry == "US" ? "en-US" : "ja-JP"],
                    desktopLanguages: [exitCountry == "US" ? "en-US" : "ja-JP"]
                )
            },
            hostDevice: {
                HostDeviceObservation(
                    matchedChineseFonts: extraWarnings ? ["PingFang SC", "STHeiti"] : [],
                    vmPresent: false,
                    gpuModel: "Apple M3",
                    resolution: "2560x1600",
                    virtualGPUDetected: false
                )
            },
            browserRender: {
                onBrowserRender?()
                return .success(BrowserRenderSnapshot(
                    timeZone: exitCountry == "US" ? "America/Los_Angeles" : "Asia/Tokyo",
                    offsetMinutes: exitCountry == "US" ? -480 : 540,
                    languages: [exitCountry == "US" ? "en-US" : "ja-JP"],
                    platform: "MacIntel",
                    userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
                    webglState: "passed",
                    webglVendor: "Apple",
                    webglRenderer: "Apple GPU",
                    webglHash: "11223344",
                    canvasState: "passed",
                    canvasHash: "AABBCCDD"
                ))
            },
            cliEnv: { _, _, _ in
                HostCLIEnvObservation(
                    cliInstallationPaths: ["/opt/homebrew/bin/claude"],
                    detectedAuthEnvKeys: extraWarnings ? ["ANTHROPIC_API_KEY"] : []
                )
            }
        )
        let model = MoriModel(store: StateStore(directory: dir), startMonitoring: false, probes: probes)
        return (model, dir)
    }

    @MainActor
    private func renderPopover<V: View>(
        _ view: V,
        scheme: ColorScheme
    ) async throws -> (text: String, image: CGImage, sizePt: CGSize) {
        let window = try await hostPopover(view, scheme: scheme)
        defer { window.close() }
        let image = try popoverImage(in: window)
        return (try ocrImage(image), image, try XCTUnwrap(window.contentView).bounds.size)
    }

    @MainActor
    private func hostPopover<V: View>(_ view: V, scheme: ColorScheme, staleHeight: CGFloat? = nil) async throws -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let host = NSHostingView(
            rootView: view
                .environment(\.colorScheme, scheme)
        )
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        host.layoutSubtreeIfNeeded()
        let naturalSize = host.fittingSize
        let width = max(364, ceil(naturalSize.width))
        let height = staleHeight ?? max(100, ceil(naturalSize.height))

        let window = NSWindow(
            contentRect: CGRect(x: 40, y: 40, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        if staleHeight != nil {
            host.sizingOptions = []
            window.contentMinSize = NSSize(width: width, height: height)
            window.contentMaxSize = window.contentMinSize
        }
        window.contentView = host

        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        window.display()
        try await Task.sleep(nanoseconds: 60_000_000)
        host.layoutSubtreeIfNeeded()
        window.display()

        return window
    }

    @MainActor
    private func popoverImage(in window: NSWindow) throws -> CGImage {
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        window.display()
        let width = host.bounds.width
        let height = host.bounds.height
        let scale: CGFloat = 2
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * scale),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: width, height: height)
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.cgImage, "Failed to snapshot MoriMenuBarPopoverView")
    }

    @MainActor
    func testLockedObservationBannerRequestsEnableAndSingaporeIsShownOnce() async throws {
        let (model, _) = try makeFixtureModel(exitCountry: "SG", targetCountry: "SG", lockedReason: "已执行真实急停测试")
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        var requested = false
        let window = try await hostPopover(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false,
                                                                 onRequestToggleProtection: { requested = true }), scheme: .light)
        defer { window.close() }
        let image = try popoverImage(in: window)
        let text = try ocrImage(image)
        assertContains(text, "保护已锁定，先启用保护再解锁")
        assertExcludes(text, "检查并解锁")
        assertContains(text, "Singapore · 目标 SG")
        assertExcludes(text, "Singapore · Singapore")
        XCTAssertEqual(window.contentLayoutRect.width, 364, accuracy: 1)
        XCTAssertLessThanOrEqual(window.contentLayoutRect.height, 590)
        // Hit the banner action, above the separate toggle in the footer.
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        let button = try XCTUnwrap(request.results?.first {
            $0.boundingBox.midY > 0.5 && $0.boundingBox.midX > 0.65 &&
                $0.topCandidates(1).first.map { norm($0.string) == "启用保护" } == true
        }, text)
        let size = window.contentLayoutRect.size
        let point = NSPoint(x: button.boundingBox.midX * size.width, y: button.boundingBox.midY * size.height)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        XCTAssertTrue(requested)
        XCTAssertFalse(model.state.enabled)
    }

    @MainActor
    func testHostWindowShrinksAtFixedTopAndRefreshIconStaysInsideItsButton() async throws {
        for scheme in [ColorScheme.light, .dark] {
            let hold = PopoverTestFlag()
            let (signal, resume) = AsyncStream<Void>.makeStream()
            let (model, _) = try makeFixtureModel(cleanBackupNIC: true, onConsistency: {
                if hold.value { for await _ in signal { break } }
            })
            defer { resume.finish(); model.cancelAudit() }
            model.startFullAudit()
            try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
            let view = MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false)
            let compact = try await renderPopover(view, scheme: scheme)
            model.showNotice("请确认当前网络连接，然后重新检测。")
            let tall = try await renderPopover(view, scheme: scheme)
            XCTAssertGreaterThan(tall.sizePt.height, compact.sizePt.height + 15)

            let window = try await hostPopover(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false,
                                                                     syncHostWindowHeight: true), scheme: scheme, staleHeight: 580)
            defer { window.close() }
            let top = window.frame.maxY
            func assertSize(_ naturalHeight: CGFloat) async throws {
                try await waitUntil("window height \(naturalHeight), actual \(window.contentLayoutRect.height)") {
                    abs(window.contentLayoutRect.height - naturalHeight) <= 2
                }
                XCTAssertEqual(window.contentLayoutRect.width, 364, accuracy: 0.5)
                XCTAssertLessThanOrEqual(window.contentLayoutRect.height, 590)
                XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
            }
            try await assertSize(tall.sizePt.height)
            try assertPopoverHeader(try popoverImage(in: window), reference: compact.image)
            hold.set(true)
            model.startFullAudit()
            model.clearNotice()
            try await assertSize(compact.sizePt.height)
            for _ in 0..<3 {
                try await Task.sleep(for: .milliseconds(90))
                XCTAssertTrue(model.auditRunning)
                try assertPopoverHeader(try popoverImage(in: window), reference: compact.image)
            }
            resume.finish()
            try await waitUntil { !model.auditRunning }
            try await assertSize(compact.sizePt.height)
            try assertPopoverHeader(try popoverImage(in: window), reference: compact.image)
            model.showNotice("请确认当前网络连接，然后重新检测。")
            try await assertSize(tall.sizePt.height)
        }
    }

    @MainActor
    func testHostWindowSyncConvergesWithoutResizeOscillationUnderDefaultSizingOptions() async throws {
        let (model, _) = try makeFixtureModel(cleanBackupNIC: true)
        defer { model.cancelAudit() }
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }

        let compact = try await renderPopover(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false), scheme: .light)
        model.showNotice("请确认当前网络连接，然后重新检测。")
        let tall = try await renderPopover(MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false), scheme: .light)
        XCTAssertGreaterThan(tall.sizePt.height, compact.sizePt.height + 15)

        // Default NSHostingView.sizingOptions stays intact (mirrors real MenuBarExtra window hosting).
        let window = try await hostPopover(
            MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false, syncHostWindowHeight: true),
            scheme: .light
        )
        defer { window.close() }
        let top = window.frame.maxY
        try await waitUntil("initial tall sync") { abs(window.contentLayoutRect.height - tall.sizePt.height) <= 2 }

        let resizeCount = PopoverTestCounter()
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: nil
        ) { _ in resizeCount.increment() }
        defer { NotificationCenter.default.removeObserver(token) }

        model.clearNotice()
        try await waitUntil("default sizing shrink") { abs(window.contentLayoutRect.height - compact.sizePt.height) <= 2 }
        XCTAssertEqual(window.frame.maxY, top, accuracy: 1)

        // After convergence under default NSHostingView.sizingOptions, no further resize notifications may fire.
        let settledCompact = resizeCount.value
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(resizeCount.value, settledCompact, "Window height sync must not oscillate after shrinking")

        // Growing back under default sizingOptions must also converge cleanly without oscillating.
        model.showNotice("请确认当前网络连接，然后重新检测。")
        try await waitUntil("default sizing grow") { abs(window.contentLayoutRect.height - tall.sizePt.height) <= 2 }
        let settledTall = resizeCount.value
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(resizeCount.value, settledTall, "Window height sync must not oscillate after growing")

        // With NSHostingView sizing disabled (stale MenuBarExtra panel), hidden windows are skipped until re-shown.
        let staleWindow = try await hostPopover(
            MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false, syncHostWindowHeight: true),
            scheme: .light,
            staleHeight: 580
        )
        defer { staleWindow.close() }
        let staleTop = staleWindow.frame.maxY
        try await waitUntil("stale window initial sync") { abs(staleWindow.contentLayoutRect.height - tall.sizePt.height) <= 2 }

        let staleResizes = PopoverTestCounter()
        let staleToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: staleWindow, queue: nil
        ) { _ in staleResizes.increment() }
        defer { NotificationCenter.default.removeObserver(staleToken) }

        staleWindow.orderOut(nil)
        let hiddenCount = staleResizes.value
        model.clearNotice()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(staleResizes.value, hiddenCount, "Hidden window should not resize while ordered out")

        staleWindow.orderFrontRegardless()
        try await waitUntil("reopen sync") { abs(staleWindow.contentLayoutRect.height - compact.sizePt.height) <= 2 }
        XCTAssertEqual(staleWindow.frame.maxY, staleTop, accuracy: 1)
    }

    private func assertPopoverHeader(_ image: CGImage, reference: CGImage,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let scale = CGFloat(image.width) / 364
        func pixels(_ source: CGImage, _ points: CGRect) throws -> [UInt8] {
            let rect = points.applying(CGAffineTransform(scaleX: scale, y: scale))
            return rgbaPixels(of: try XCTUnwrap(source.cropping(to: rect)))
        }
        // The first ten points contain only the hero gradient, including directly above the refresh icon.
        let edge = CGRect(x: 1, y: 0, width: 362, height: 10)
        let actual = try pixels(image, edge)
        let expected = try pixels(reference, edge)
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        let edgeError = zip(actual, expected).map { abs(Int($0) - Int($1)) }.max()
        XCTAssertLessThanOrEqual(try XCTUnwrap(edgeError), 12, "Empty band or stray icon above header", file: file, line: line)

        // Sample inside the 28pt button, excluding its border. Compare the glyph with the button's own fill.
        let fill = try pixels(image, CGRect(x: 325, y: 29, width: 1, height: 1))
        let glyph = try pixels(image, CGRect(x: 328, y: 22, width: 16, height: 16))
        let ink = stride(from: 0, to: glyph.count, by: 4).filter { index in
            (0..<3).contains { abs(Int(glyph[index + $0]) - Int(fill[$0])) > 50 }
        }
        XCTAssertGreaterThan(ink.count, Int(8 * scale * scale), "Empty refresh button", file: file, line: line)
        if !ink.isEmpty {
            let side = Int(16 * scale)
            let centerX = ink.reduce(0.0) { $0 + Double(($1 / 4) % side) + 0.5 } / Double(ink.count)
            let centerY = ink.reduce(0.0) { $0 + Double(($1 / 4) / side) + 0.5 } / Double(ink.count)
            XCTAssertEqual(centerX / scale, 8, accuracy: 3, file: file, line: line)
            XCTAssertEqual(centerY / scale, 8, accuracy: 3, file: file, line: line)
        }
    }

    @MainActor
    func testCompactMenuBarProposalShowsAttentionItemsInObservationMode() async throws {
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7897))
        let (model, _) = try makeFixtureModel(transport: .systemHTTPS(endpoint), trustScore: 74)
        defer { model.cancelAudit() }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertFalse(model.state.enabled)
        XCTAssertEqual(model.auditReport.attentionCount, 2)
        XCTAssertEqual(model.auditReport.check(.leakWebRTCUDP)?.status, .skip)
        XCTAssertFalse(model.gatePresentation.attention.contains { $0.id == .leakWebRTCUDP })

        let rendered = try await renderPopover(
            CompactMenuBarProposal(height: 358) {
                MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false)
            },
            scheme: .dark
        )
        for label in ["观察模式", "需关注（2）", "IP 信任分", "网卡 DNS", "退出 Mori"] {
            assertContains(rendered.text, label)
        }
        XCTAssertFalse(rendered.text.contains("UDP 防泄露"))
        XCTAssertLessThanOrEqual(rendered.sizePt.height, 590)

        model.showNotice("暂时无法确认当前网络连接。请检查网络设置，再返回这里重新检测环境。", isError: true)
        let grouped = try await renderPopover(
            CompactMenuBarProposal(height: 358) {
                MoriMenuBarPopoverView(
                    model: model, initialGateTab: .domains, initialExpandedDomain: .network, autoTriggerAuditOnAppear: false
                )
            },
            scheme: .dark
        )
        for label in ["分组总览", "代理与网络连接", "代理与隧道连接", "退出 Mori"] {
            assertContains(grouped.text, label)
        }
        XCTAssertLessThanOrEqual(grouped.sizePt.height, 590)
    }

    @MainActor
    private func renderInWindow<V: View>(
        _ view: V,
        width: CGFloat,
        height: CGFloat,
        scheme: ColorScheme
    ) async throws -> (text: String, image: CGImage) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let window = NSWindow(
            contentRect: CGRect(x: 20, y: 20, width: width, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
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
        let image = try XCTUnwrap(bitmap.cgImage)
        return (try ocrImage(image), image)
    }

    @MainActor
    private func renderStatusBarLabel(
        _ label: MoriStatusBarLabel,
        scheme: ColorScheme
    ) throws -> (text: String, image: CGImage, sizePt: CGSize) {
        _ = NSApplication.shared
        let bg = scheme == .dark
            ? Color(.sRGB, red: 23.0 / 255.0, green: 30.0 / 255.0, blue: 28.0 / 255.0, opacity: 1.0)
            : Color(.sRGB, red: 243.0 / 255.0, green: 247.0 / 255.0, blue: 245.0 / 255.0, opacity: 1.0)
        let wrapped = label
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bg)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage, "Failed to render MoriStatusBarLabel")
        let sizePt = CGSize(width: CGFloat(image.width) / 3.0, height: CGFloat(image.height) / 3.0)
        return (try ocrImage(image), image, sizePt)
    }

    private func ocrImage(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.customWords = [
            "保护运行中", "保护已锁定", "启动已拦截", "观察模式",
            "保护中", "提醒", "启动已拦截", "已锁定", "观察中",
            "Claude Desktop", "Claude Code", "隧道连接", "HTTPS 代理",
            "环境检测", "需关注", "分组总览", "急停",
            "网卡 DNS", "UDP 防泄露", "手动测试 UDP",
            "保护概览", "环境检测", "暂停保护", "启用保护", "退出 Mori",
            "检查并解锁", "查看详情", "一切正常",
            "Wi-Fi", "USB LAN", "Disabled Ethernet", "en0", "en7", "en6",
            "代理与网络连接", "出口地区与连通性", "IP 质量与风险",
            "防泄露检测", "时区、语言与设备", "应用与保护状态"
        ]
        try VNImageRequestHandler(cgImage: image).perform([request])
        let text = (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
        assertCleanMoriCopy(text)
        return text
    }

    private func rgbaPixels(of image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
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
            sum += 0.2126 * Double(pixels[i]) / 255.0
                + 0.7152 * Double(pixels[i + 1]) / 255.0
                + 0.0722 * Double(pixels[i + 2]) / 255.0
        }
        return sum / Double(width * height)
    }

    private func norm(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "eno", with: "en0")
            .replacingOccurrences(of: "12 门禁", with: "l2 门禁")
            .replacingOccurrences(of: "l2门禁", with: "l2 门禁")
            .filter { $0.isLetter || $0.isNumber }
    }

    private func assertContains(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            norm(text).contains(norm(needle)),
            "Missing rendered text: \(needle)\n--- OCR ---\n\(text)",
            file: file,
            line: line
        )
    }

    private func assertExcludes(_ text: String, _ needle: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(
            norm(text).contains(norm(needle)),
            "Unexpected rendered text: \(needle)\n--- OCR ---\n\(text)",
            file: file,
            line: line
        )
    }

    private func ocrTrustRingInterior(of popoverImage: CGImage, pointRect: CGRect, scale: CGFloat = 2) throws -> String {
        let pixelRect = CGRect(
            x: floor(pointRect.minX * scale),
            y: floor(pointRect.minY * scale),
            width: ceil(pointRect.width * scale),
            height: ceil(pointRect.height * scale)
        )
        let cropped = try XCTUnwrap(popoverImage.cropping(to: pixelRect))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: cropped).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    // MARK: - AC-01: 5-State Status Bar Posture & UserDefaults Fingerprint Isolation

    @MainActor
    func testAC01_FiveStatusBarPosturesAndUserDefaultsFingerprintIsolation() async throws {
        let previousPref = UserDefaults.standard.object(forKey: MoriStatusBarDisplayMode.storageKey)
        addTeardownBlock {
            if let previousPref {
                UserDefaults.standard.set(previousPref, forKey: MoriStatusBarDisplayMode.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: MoriStatusBarDisplayMode.storageKey)
            }
        }

        // 1. Observing mode (cold start paused & unlocked)
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { model.cancelAudit() }
        XCTAssertEqual(model.statusBarPosture, .observing)

        // 2. Protected mode (enabled, healthy, < 3 non-blocking issues)
        model.enableProtection()
        try await waitUntil("enabled healthy") { model.state.enabled && model.decision.mayLaunch && !model.checking }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil("healthy full audit") { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.statusBarPosture, .protected)

        // Verify switching UserDefaults status bar display mode NEVER mutates MoriSettings or configFingerprint
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let settingsBytesBefore = try encoder.encode(model.state.settings)
        let reportFingerprintBefore = model.auditReport.configFingerprint
        let liveFingerprintBefore = model.currentConfigFingerprint

        UserDefaults.standard.set(MoriStatusBarDisplayMode.withStatusText.rawValue, forKey: MoriStatusBarDisplayMode.storageKey)
        XCTAssertEqual(try encoder.encode(model.state.settings), settingsBytesBefore)
        XCTAssertEqual(model.auditReport.configFingerprint, reportFingerprintBefore)
        XCTAssertEqual(model.currentConfigFingerprint, liveFingerprintBefore)
        XCTAssertFalse(model.auditStale)

        UserDefaults.standard.set(MoriStatusBarDisplayMode.compact.rawValue, forKey: MoriStatusBarDisplayMode.storageKey)
        XCTAssertEqual(try encoder.encode(model.state.settings), settingsBytesBefore)
        XCTAssertEqual(model.auditReport.configFingerprint, reportFingerprintBefore)
        XCTAssertEqual(model.currentConfigFingerprint, liveFingerprintBefore)
        XCTAssertFalse(model.auditStale)

        // 3. Warning mode (>= 3 non-blocking issues, 0 blocking)
        let (warnModel, _) = try makeFixtureModel(
            transport: .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7897)!),
            exitCountry: "US",
            targetCountry: "US",
            nicDNSFailing: true,
            extraWarnings: true,
            trustScore: 74
        )
        defer { warnModel.cancelAudit() }
        for id in CheckID.configurableChecks where id.frequencyTier == .f3 { warnModel.updateCheckAction(.warn, for: id) }
        warnModel.enableProtection()
        try await waitUntil("warn model enabled") { warnModel.state.enabled && warnModel.decision.mayLaunch && !warnModel.checking }
        warnModel.startFullAudit(forceRefresh: true)
        try await waitUntil("warn full audit") { !warnModel.auditRunning && warnModel.auditReport.isCompleteL2 }
        let expectedWarnings = warnModel.auditReport.nonBlockingIssueCount
        XCTAssertGreaterThanOrEqual(expectedWarnings, 3)
        XCTAssertEqual(warnModel.statusBarPosture, .warning(expectedWarnings))

        // 4. L2 blocked mode (failing configurable check switched to .block)
        warnModel.updateCheckAction(.block, for: .leakNICDNS)
        XCTAssertTrue(warnModel.hasConfirmedL2Block)
        XCTAssertEqual(warnModel.statusBarPosture, .l2Blocked)

        // 5. L1 locked mode (takes highest precedence, even if paused afterwards)
        warnModel.realStopTest()
        XCTAssertNotNil(warnModel.state.lockedReason)
        XCTAssertEqual(warnModel.statusBarPosture, .l1Locked)
        warnModel.pauseProtection()
        XCTAssertEqual(warnModel.statusBarPosture, .l1Locked)
    }

    // MARK: - AC-02: Cold-Start Zero External Heavy Probes & On-Demand Popover Trigger With Cache Reuse

    @MainActor
    func testAC02_ColdStartZeroExternalProbesAndOnDemandMenuBarPopoverTrigger() async throws {
        let consistencyCalls = PopoverTestCounter()
        let ecosystemCalls = PopoverTestCounter()
        let intelligenceCalls = PopoverTestCounter()
        let dnsLeakCalls = PopoverTestCounter()
        let browserCalls = PopoverTestCounter()

        let (model, _) = try makeFixtureModel(
            transport: .tunnel(["utun4"]),
            onConsistency: { consistencyCalls.increment() },
            onEcosystem: { ecosystemCalls.increment() },
            onIntelligence: { intelligenceCalls.increment() },
            onDNSLeak: { dnsLeakCalls.increment() },
            onBrowserRender: { browserCalls.increment() }
        )
        defer { model.cancelAudit() }

        // Cold start: local zero-latency audit ONLY -> zero external heavy probes
        await model.runColdStartLocalAudit()
        XCTAssertFalse(model.auditReport.isCompleteL2)
        XCTAssertEqual(consistencyCalls.value, 0)
        XCTAssertEqual(ecosystemCalls.value, 0)
        XCTAssertEqual(intelligenceCalls.value, 0)
        XCTAssertEqual(dnsLeakCalls.value, 0)
        XCTAssertEqual(browserCalls.value, 0)

        // First menu bar popover open triggers full 22-item L2 audit on demand
        model.openMenuBarPopover()
        try await waitUntil("popover full L2 completes") { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.checks.count, 22)
        XCTAssertEqual(consistencyCalls.value, 1)
        XCTAssertEqual(ecosystemCalls.value, 1)
        XCTAssertEqual(intelligenceCalls.value, 1)
        XCTAssertEqual(dnsLeakCalls.value, 1)
        XCTAssertEqual(browserCalls.value, 1)

        // Re-opening popover or running non-forced full audit reuses bound cache (zero extra intelligence/browser probes)
        model.openMenuBarPopover()
        XCTAssertTrue(model.auditRunning)
        try await waitUntil("cached L2 completes") { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(intelligenceCalls.value, 1, "Bound IP intelligence cache must be reused")
        XCTAssertEqual(browserCalls.value, 1, "Bound browser render cache must be reused")
    }

    // MARK: - AC-03: 5-State Status Bar Label Light/Dark Rendering & Mandatory Compact Lock Label

    @MainActor
    func testAC03_FiveStateStatusBarLabelLightDarkRenderingAndMandatoryLockText() async throws {
        let (okModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), exitCountry: "JP", targetCountry: "JP")
        defer { okModel.cancelAudit() }
        okModel.enableProtection()
        try await waitUntil("okModel ready") { okModel.state.enabled && okModel.decision.mayLaunch && !okModel.checking }
        okModel.startFullAudit(forceRefresh: true)
        try await waitUntil("okModel L2") { !okModel.auditRunning && okModel.auditReport.isCompleteL2 }

        let (warnModel, _) = try makeFixtureModel(
            transport: .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7897)!),
            exitCountry: "US",
            targetCountry: "US",
            nicDNSFailing: true,
            extraWarnings: true,
            trustScore: 74
        )
        defer { warnModel.cancelAudit() }
        for id in CheckID.configurableChecks where id.frequencyTier == .f3 { warnModel.updateCheckAction(.warn, for: id) }
        warnModel.enableProtection()
        try await waitUntil("warnModel ready") { warnModel.state.enabled && warnModel.decision.mayLaunch && !warnModel.checking }
        warnModel.startFullAudit(forceRefresh: true)
        try await waitUntil("warnModel L2") { !warnModel.auditRunning && warnModel.auditReport.isCompleteL2 }
        let warnCount = warnModel.auditReport.nonBlockingIssueCount
        XCTAssertGreaterThanOrEqual(warnCount, 3)

        let (blockedModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), nicDNSFailing: true)
        defer { blockedModel.cancelAudit() }
        blockedModel.updateCheckAction(.warn, for: .leakNICDNS)
        blockedModel.enableProtection()
        try await waitUntil("blockedModel ready") { blockedModel.state.enabled && blockedModel.decision.mayLaunch && !blockedModel.checking }
        blockedModel.startFullAudit(forceRefresh: true)
        try await waitUntil("blockedModel L2") { !blockedModel.auditRunning && blockedModel.auditReport.isCompleteL2 }
        blockedModel.updateCheckAction(.block, for: .leakNICDNS)
        try await waitUntil("blockedModel locked") { blockedModel.state.lockedReason != nil }

        let (lockedModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { lockedModel.cancelAudit() }
        lockedModel.enableProtection()
        try await waitUntil("lockedModel ready") { lockedModel.state.enabled && !lockedModel.checking }
        lockedModel.realStopTest()

        let (observeModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { observeModel.cancelAudit() }

        for scheme in [ColorScheme.light, .dark] {
            // Compact mode: non-locked states show icon only (no long text); L1 locked MUST still show "已锁定"
            let compactProtected = MoriStatusBarLabel(model: okModel, displayMode: .compact)
            XCTAssertNil(compactProtected.displayText)
            let (cpText, cpImg, cpSize) = try renderStatusBarLabel(compactProtected, scheme: scheme)
            XCTAssertLessThanOrEqual(cpSize.width, 40)
            assertExcludes(cpText, "保护中")
            XCTAssertTrue(hasColorPixel(in: cpImg, predicate: { r, g, b in g > r + 40 && g > 110 }),
                          "Protected status bar icon should display pine-green pip (\(scheme))")

            let compactWarn = MoriStatusBarLabel(model: warnModel, displayMode: .compact)
            XCTAssertNil(compactWarn.displayText)
            let (cwText, cwImg, _) = try renderStatusBarLabel(compactWarn, scheme: scheme)
            assertExcludes(cwText, "提醒")
            XCTAssertTrue(hasColorPixel(in: cwImg, predicate: { r, g, b in r > 180 && g > 110 && r > b + 90 }),
                          "Warning status bar icon should display amber pip (\(scheme))")

            let compactBlocked = MoriStatusBarLabel(model: blockedModel, displayMode: .compact)
            XCTAssertEqual(compactBlocked.displayText, "已锁定")
            let (cbText, cbImg, _) = try renderStatusBarLabel(compactBlocked, scheme: scheme)
            assertExcludes(cbText, "启动已拦截")
            XCTAssertTrue(hasColorPixel(in: cbImg, predicate: { r, g, b in r > 170 && r > g + 70 && r > b + 70 }),
                          "L2 blocked status bar icon should display crimson pip (\(scheme))")

            let compactObserve = MoriStatusBarLabel(model: observeModel, displayMode: .compact)
            XCTAssertNil(compactObserve.displayText)
            let (coText, _, coSize) = try renderStatusBarLabel(compactObserve, scheme: scheme)
            XCTAssertLessThanOrEqual(coSize.width, 40)
            assertExcludes(coText, "观察中")

            // Mandatory L1 lock warning EVEN in compact mode
            let compactLocked = MoriStatusBarLabel(model: lockedModel, displayMode: .compact)
            XCTAssertEqual(compactLocked.displayText, "已锁定")
            let (clText, clImg, clSize) = try renderStatusBarLabel(compactLocked, scheme: scheme)
            XCTAssertGreaterThan(clSize.width, 55, "L1 locked compact badge must include mandatory '已锁定' label")
            assertContains(clText, "已锁定")
            XCTAssertTrue(hasColorPixel(in: clImg, predicate: { r, g, b in r > 165 && r > g + 70 && r > b + 60 }),
                          "L1 locked badge must display a high-contrast crimson eye and label (\(scheme))")

            // With-status-text mode: verify all 5 accompanying labels
            let (lpText, _, _) = try renderStatusBarLabel(MoriStatusBarLabel(model: okModel, displayMode: .withStatusText), scheme: scheme)
            assertContains(lpText, "JP")
            assertContains(lpText, "保护中")

            let (lwText, _, _) = try renderStatusBarLabel(MoriStatusBarLabel(model: warnModel, displayMode: .withStatusText), scheme: scheme)
            assertContains(lwText, "US")
            assertContains(lwText, "\(warnCount)")
            assertContains(lwText, "提醒")

            let (lbText, _, _) = try renderStatusBarLabel(MoriStatusBarLabel(model: blockedModel, displayMode: .withStatusText), scheme: scheme)
            assertContains(lbText, "已锁定")

            let (llText, _, _) = try renderStatusBarLabel(MoriStatusBarLabel(model: lockedModel, displayMode: .withStatusText), scheme: scheme)
            assertContains(llText, "已锁定")

            let (loText, _, _) = try renderStatusBarLabel(MoriStatusBarLabel(model: observeModel, displayMode: .withStatusText), scheme: scheme)
            assertContains(loText, "观察中")
        }
    }

    // MARK: - AC-04 & AC-05: 364pt Five-Layer Popover Across 5 Scenarios (Light/Dark, <= 590pt, Hide IP, Gate Coupling)

    @MainActor
    func testAC04AndAC05_FiveScenariosLightDarkHeightBudgetHideIPAndLaunchGateCoupling() async throws {
        // Scenario 1: TUN healthy pass (0 anomalies -> green all-clear strip)
        let (tunModel, _) = try makeFixtureModel(
            transport: .tunnel(["utun4"]),
            exitIP: "8.8.4.4",
            exitCountry: "JP",
            targetCountry: "JP",
            cleanBackupNIC: true,
            trustScore: 94
        )
        defer { tunModel.cancelAudit() }
        tunModel.enableProtection()
        try await waitUntil("tun healthy") { tunModel.state.enabled && tunModel.decision.mayLaunch && !tunModel.checking }
        tunModel.startFullAudit(forceRefresh: true)
        try await waitUntil("tun L2") { !tunModel.auditRunning && tunModel.auditReport.isCompleteL2 }
        XCTAssertTrue(tunModel.canLaunchManaged)

        for scheme in [ColorScheme.light, .dark] {
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: tunModel, autoTriggerAuditOnAppear: false),
                scheme: scheme
            )
            XCTAssertEqual(rendered.sizePt.width, 364, accuracy: 1)
            XCTAssertLessThanOrEqual(rendered.sizePt.height, 590, "Popover exceeded 590pt cap in TUN healthy (\(scheme))")
            if scheme == .light {
                XCTAssertGreaterThan(meanLuminance(rendered.image), 0.72)
            } else {
                XCTAssertLessThan(meanLuminance(rendered.image), 0.30)
            }
            for needle in [
                "保护运行中", "Claude Desktop", "Claude Code",
                "8.8.4.4", "隧道连接", "94",
                "环境检测", "阻断 12/12", "需关注", "分组总览",
                "22 项检测全部通过",
                "保护概览", "环境检测", "暂停保护", "正在后台监测", "退出 Mori"
            ] {
                assertContains(rendered.text, needle)
            }
            assertContains(rendered.text, "阻断项 12/12 通过")
            assertContains(rendered.text, "一切正常")
            assertExcludes(rendered.text, "检查并解锁")
            for removed in ["L1", "L2", "硬门禁", "2s/10s", "受管启动", "防盲发", "跳过",
                            String(tunModel.currentConfigFingerprint.prefix(8))] {
                assertExcludes(rendered.text, removed)
            }
        }

        // Scenario 2: HTTPS proxy warnings (8+ anomalies + expanded Quick Peek -> MUST stay <= 590pt with intact footer!)
        let (httpsModel, _) = try makeFixtureModel(
            transport: .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7897)!),
            exitIP: "8.8.8.8",
            exitCountry: "US",
            targetCountry: "US",
            nicDNSFailing: true,
            extraWarnings: true,
            trustScore: 74
        )
        defer { httpsModel.cancelAudit() }
        for id in CheckID.configurableChecks where id.frequencyTier == .f3 { httpsModel.updateCheckAction(.warn, for: id) }
        httpsModel.enableProtection()
        try await waitUntil("https ready") { httpsModel.state.enabled && httpsModel.decision.mayLaunch && !httpsModel.checking }
        httpsModel.startFullAudit(forceRefresh: true)
        try await waitUntil("https L2") { !httpsModel.auditRunning && httpsModel.auditReport.isCompleteL2 }

        for scheme in [ColorScheme.light, .dark] {
            await httpsModel.refreshLocal()
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: httpsModel, initialPeekCheckID: .leakWebRTCUDP, autoTriggerAuditOnAppear: false),
                scheme: scheme
            )
            XCTAssertEqual(rendered.sizePt.width, 364, accuracy: 1)
            XCTAssertLessThanOrEqual(rendered.sizePt.height, 590, "Multi-warning popover must cap height <= 590pt so footer is never clipped (\(scheme))")
            for needle in [
                "保护运行中", "Claude Desktop", "Claude Code",
                "8.8.8.8", "HTTPS 代理",
                "环境检测", "UDP 防泄露", "手动测试 UDP", "查看详情",
                "保护概览", "环境检测", "暂停保护", "退出 Mori"
            ] {
                assertContains(rendered.text, needle)
            }
            // Verify the 34pt amber Trust Ring renders "74" cleanly in the egress strip
            let egressStripText = rendered.text + "\n" + (try ocrTrustRingInterior(
                of: rendered.image,
                pointRect: CGRect(x: 0, y: 115, width: 364, height: 85)
            ))
            assertContains(egressStripText, "74")
        }

        // Scenario 3: Inline strategy switch (.warn -> .block on failing leak.nic_dns) immediately disables launch & shows L2 banner
        let (l2Model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), exitIP: "8.8.4.4", nicDNSFailing: true, trustScore: 91)
        defer { l2Model.cancelAudit() }
        l2Model.updateCheckAction(.warn, for: .leakNICDNS)
        l2Model.enableProtection()
        try await waitUntil("l2Model ready") { l2Model.state.enabled && l2Model.decision.mayLaunch && !l2Model.checking }
        l2Model.startFullAudit(forceRefresh: true)
        try await waitUntil("l2Model L2") { !l2Model.auditRunning && l2Model.auditReport.isCompleteL2 }
        XCTAssertTrue(l2Model.canLaunchManaged, "Failing configurable check in .warn mode must allow launch")

        l2Model.updateCheckAction(.block, for: .leakNICDNS)
        XCTAssertFalse(l2Model.canLaunchManaged, "Switching failing check to .block must immediately lock launch")
        XCTAssertTrue(l2Model.hasConfirmedL2Block)
        XCTAssertEqual(l2Model.state.settings.auditPolicy.configurableAction(for: .leakNICDNS), .block)

        try await waitUntil { l2Model.state.lockedReason != nil }
        for scheme in [ColorScheme.light, .dark] {
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: l2Model, initialPeekCheckID: .leakNICDNS, autoTriggerAuditOnAppear: false),
                scheme: scheme
            )
            XCTAssertLessThanOrEqual(rendered.sizePt.height, 590)
            for needle in [
                "保护已锁定", "阻断", "网卡 DNS", "检查并解锁",
                "Wi-Fi", "USB LAN", "Disabled Ethernet", "查看详情", "阻断", "告警",
                "保护概览", "环境检测", "暂停保护", "退出 Mori"
            ] {
                assertContains(rendered.text, needle)
            }
            assertExcludes(rendered.text, "跳过")
        }

        // Hide IP synchronization: public exit IP & public NIC DNS must be masked cleanly
        l2Model.hideIP = true
        let maskedPopover = try await renderPopover(
            MoriMenuBarPopoverView(model: l2Model, initialPeekCheckID: .leakNICDNS, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        assertExcludes(maskedPopover.text, "8.8.4.4")
        assertExcludes(maskedPopover.text, "202.96.128.86")
        assertExcludes(maskedPopover.text, "223.5.5.5")
        XCTAssertTrue(l2Model.hideIP)

        // Scenario 4: L1 Emergency Lock + 0-score Trust Ring (no stray 12-o'clock dot)
        let (lockedModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), trustScore: 0)
        defer { lockedModel.cancelAudit() }
        lockedModel.enableProtection()
        try await waitUntil("lockedModel enabled") { lockedModel.state.enabled && !lockedModel.checking }
        lockedModel.startFullAudit(forceRefresh: true)
        try await waitUntil("lockedModel L2") { !lockedModel.auditRunning && lockedModel.auditReport.isCompleteL2 }
        lockedModel.realStopTest()
        XCTAssertFalse(lockedModel.canLaunchManaged)

        for scheme in [ColorScheme.light, .dark] {
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: lockedModel, initialPeekCheckID: .egressRestricted, autoTriggerAuditOnAppear: false),
                scheme: scheme
            )
            XCTAssertLessThanOrEqual(rendered.sizePt.height, 590)
            for needle in [
                "保护已锁定", "解锁前不能启动", "检查并解锁",
                "急停", "查看详情",
                "保护概览", "环境检测", "暂停保护", "退出 Mori"
            ] {
                assertContains(rendered.text, needle)
            }
        }

        // Verify standalone 34pt MoriTrustRing at 0 score renders zero crimson arc pixels at 12 o'clock
        let zeroRingRenderer = ImageRenderer(
            content: MoriTrustRing(progress: 0, displayText: "0", tone: .fail, size: 34, lineWidth: 3.2)
                .background(MoriPalette.light.sheetBg)
                .environment(\.colorScheme, .light)
        )
        zeroRingRenderer.scale = 2
        let zeroRingImg = try XCTUnwrap(zeroRingRenderer.cgImage)
        XCTAssertFalse(
            hasColorPixelInRegion(
                image: zeroRingImg,
                rect: CGRect(x: zeroRingImg.width / 2 - 4, y: 0, width: 8, height: 10),
                predicate: { r, g, b in r > 150 && r > g + 60 && r > b + 60 }
            ),
            "0-score 34pt Trust Ring must not render a stray colored dot at 12 o'clock"
        )

        // Scenario 5: Observing mode
        let (obsModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]))
        defer { obsModel.cancelAudit() }
        for scheme in [ColorScheme.light, .dark] {
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: obsModel, autoTriggerAuditOnAppear: false),
                scheme: scheme
            )
            XCTAssertLessThanOrEqual(rendered.sizePt.height, 590)
            for needle in [
                "观察模式", "启用保护后才能启动 Claude", "启用保护",
                "保护概览", "环境检测", "启用保护", "退出 Mori"
            ] {
                assertContains(rendered.text, needle)
            }
        }
    }

    // MARK: - AC-06: Single-Anomaly Deduplication, Multi-NIC Peek, Forced UDP, Canonical 6 Domains & Cross-Window Routing

    @MainActor
    func testAC06_SingleAnomalyDedupForcedUDPCanonicalDomainsAndCrossWindowNavigation() async throws {
        // 1. Single anomaly (leak.nic_dns only) expanded in Quick Peek must NOT render a duplicate bottom row
        let (singleModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), nicDNSFailing: true, trustScore: 92)
        defer { singleModel.cancelAudit() }
        singleModel.updateCheckAction(.warn, for: .leakNICDNS)
        singleModel.enableProtection()
        try await waitUntil("singleModel enabled") { singleModel.state.enabled && singleModel.decision.mayLaunch && !singleModel.checking }
        singleModel.startFullAudit(forceRefresh: true)
        try await waitUntil("singleModel L2") { !singleModel.auditRunning && singleModel.auditReport.isCompleteL2 }
        XCTAssertEqual(singleModel.auditReport.attentionCount, 1)

        let dedupRendered = try await renderPopover(
            MoriMenuBarPopoverView(model: singleModel, initialPeekCheckID: .leakNICDNS, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        let titleOccurrences = dedupRendered.text.components(separatedBy: "网卡 DNS").count - 1
        XCTAssertEqual(titleOccurrences, 1, "Single anomaly expanded in Quick Peek must not duplicate below:\n\(dedupRendered.text)")
        assertContains(dedupRendered.text, "Wi-Fi")
        assertContains(dedupRendered.text, "USB LAN")
        assertContains(dedupRendered.text, "Disabled Ethernet")

        // 2. .systemHTTPS forced UDP STUN probe flow
        let forcedSTUNTriggered = PopoverTestFlag()
        let dnsCalls = PopoverTestCounter()
        let (httpsModel, _) = try makeFixtureModel(
            transport: .systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7897)!),
            onDNSLeak: { dnsCalls.increment() },
            onForcedSTUN: { forcedSTUNTriggered.set(true) }
        )
        defer { httpsModel.cancelAudit() }
        for id in CheckID.configurableChecks where id.frequencyTier == .f3 { httpsModel.updateCheckAction(.warn, for: id) }
        httpsModel.enableProtection()
        try await waitUntil("httpsModel enabled") { httpsModel.state.enabled && httpsModel.decision.mayLaunch && !httpsModel.checking }
        httpsModel.startFullAudit(forceRefresh: true)
        try await waitUntil("httpsModel L2") { !httpsModel.auditRunning && httpsModel.auditReport.isCompleteL2 }
        XCTAssertFalse(forcedSTUNTriggered.value)

        let udpPeek = try await renderPopover(
            MoriMenuBarPopoverView(model: httpsModel, initialPeekCheckID: .leakWebRTCUDP, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        assertContains(udpPeek.text, "手动测试 UDP")

        let before = dnsCalls.value
        let fullAt = httpsModel.lastFullAuditAt
        httpsModel.runForcedSTUNProbe()
        try await waitUntil("forced STUN completes") { !httpsModel.auditRunning && forcedSTUNTriggered.value }
        XCTAssertTrue(forcedSTUNTriggered.value)
        XCTAssertEqual(dnsCalls.value, before)
        XCTAssertEqual(httpsModel.lastFullAuditAt, fullAt)
        let manual = try XCTUnwrap(httpsModel.auditReport.check(.leakWebRTCUDP))
        XCTAssertEqual(manual.status, .pass)
        httpsModel.startFullAudit()
        try await waitUntil("refresh finishes") { !httpsModel.auditRunning }
        XCTAssertEqual(httpsModel.auditReport.check(.leakWebRTCUDP)?.status, .pass)
        XCTAssertEqual(httpsModel.auditReport.check(.leakWebRTCUDP)?.checkedAt, manual.checkedAt)

        // 3. Canonical 6-domain order & expandable domain children in "分组总览"
        let domainsRendered = try await renderPopover(
            MoriMenuBarPopoverView(model: singleModel, initialGateTab: .domains, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        let normalizedDomains = norm(domainsRendered.text)
        let canonicalDomains = [
            "代理与网络连接",
            "出口地区与连通性",
            "IP质量与风险",
            "防泄露检测",
            "时区、语言与设备",
            "应用与保护状态"
        ]
        var cursor = normalizedDomains.startIndex
        for marker in canonicalDomains {
            let needle = norm(marker)
            guard let range = normalizedDomains.range(of: needle, range: cursor..<normalizedDomains.endIndex) else {
                XCTFail("Domain '\(marker)' missing or out of canonical order in popover 6-domain view:\n\(domainsRendered.text)")
                break
            }
            cursor = range.upperBound
        }

        // Expanded domain shows its child checks
        let expandedDomainRendered = try await renderPopover(
            MoriMenuBarPopoverView(
                model: singleModel,
                initialGateTab: .domains,
                initialExpandedDomain: .leakProtection,
                autoTriggerAuditOnAppear: false
            ),
            scheme: .dark
        )
        XCTAssertLessThanOrEqual(expandedDomainRendered.sizePt.height, 590)
        assertContains(expandedDomainRendered.text, "IPv6 防泄露")
        assertContains(expandedDomainRendered.text, "网卡 DNS")
        assertContains(expandedDomainRendered.text, "DNS 出口防泄露")

        // 4. Cross-window routing contract from popover to main window
        XCTAssertEqual(singleModel.activePage, .overview)
        var openedGateTarget: CheckID?
        var openedOverview = false
        let popover = MoriMenuBarPopoverView(
            model: singleModel,
            initialPeekCheckID: .leakNICDNS,
            autoTriggerAuditOnAppear: false,
            onOpenOverview: {
                openedOverview = true
                singleModel.navigateToOverview()
            },
            onOpenGate: { target in
                openedGateTarget = target
                singleModel.navigateToGate(checkID: target)
            }
        )
        popover.onOpenGate(.leakNICDNS)
        XCTAssertEqual(openedGateTarget, .leakNICDNS)
        XCTAssertEqual(singleModel.activePage, .environmentGate)
        XCTAssertEqual(singleModel.focusedCheckID, .leakNICDNS)
        XCTAssertGreaterThan(singleModel.focusRequestToken, 0)

        popover.onOpenOverview()
        XCTAssertTrue(openedOverview)
        XCTAssertEqual(singleModel.activePage, .overview)

        // 5. Settings page exposes the lightweight macOS status bar display preference switch
        let (settingsOCR, _) = try await renderInWindow(
            MoriView(model: singleModel, initialPage: .settings),
            width: 1080,
            height: 1550,
            scheme: .light
        )
        assertContains(settingsOCR, "在菜单栏显示地区和状态")
    }

    // MARK: - Review Regression Tests (Wait Posture, Wallpaper Appearance & Cache, Closed-Window Notice, Unknown Domain Dot)

    @MainActor
    func testReviewRegressions_WaitPostureVibrantAppearanceCacheInlineNoticeAndUnknownDomain() async throws {
        // 1. Finding #1: decision == .wait after wake/timeout must NEVER report .protected or pretend target country passed;
        //    and an existing confirmed L2 .fail blocker must remain .l2Blocked even during a transient .wait.
        let (model, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), exitCountry: "JP", targetCountry: "JP", nicDNSFailing: true)
        defer { model.cancelAudit() }
        model.updateCheckAction(.warn, for: .leakNICDNS)
        model.enableProtection()
        try await waitUntil("enabled") { model.state.enabled && model.decision.mayLaunch && !model.checking }
        model.startFullAudit(forceRefresh: true)
        try await waitUntil("full audit") { !model.auditRunning && model.auditReport.isCompleteL2 }

        model.didWake()
        if case .wait = model.decision {} else {
            XCTFail("Expected decision.wait immediately after didWake()")
        }
        XCTAssertNotEqual(model.statusBarPosture, .protected, "Pending wait state must never report green .protected")
        if case .warning = model.statusBarPosture {} else {
            XCTFail("Expected .warning posture while waiting for network confirmation, got \(model.statusBarPosture)")
        }
        let waitLabel = MoriStatusBarLabel(model: model, displayMode: .withStatusText)
        XCTAssertEqual(waitLabel.displayText, "等待确认")

        // Existing confirmed L2 .fail blocker stays .l2Blocked even while decision is .wait
        model.updateCheckAction(.block, for: .leakNICDNS)
        try await waitUntil { model.state.lockedReason != nil }
        XCTAssertEqual(model.statusBarPosture, .l1Locked)

        // 2. Finding #2 & #8: Icon image instances are cached across ticks, and drawing adapts to vibrant dark wallpaper
        let imgA = MoriStatusBarIconRenderer.iconImage(posture: .warning(3), fallbackIsDark: false)
        let imgB = MoriStatusBarIconRenderer.iconImage(posture: .warning(8), fallbackIsDark: false)
        XCTAssertTrue(imgA === imgB, "Status bar icon images must be cached across ticks and warning counts")

        // Simulate Light Mode (fallbackIsDark: false) on a dark wallpaper menu bar (.vibrantDark)
        let darkWallpaperIcon = MoriStatusBarIconRenderer.iconImage(posture: .protected, fallbackIsDark: false)
        var drawnDarkWallpaper: CGImage?
        if let vibrantDark = NSAppearance(named: .vibrantDark) {
            vibrantDark.performAsCurrentDrawingAppearance {
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                )!
                rep.size = NSSize(width: 18, height: 18)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                darkWallpaperIcon.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
                NSGraphicsContext.restoreGraphicsState()
                drawnDarkWallpaper = rep.cgImage
            }
        }
        let vibrantCG = try XCTUnwrap(drawnDarkWallpaper)
        XCTAssertTrue(
            hasColorPixelInRegion(
                image: vibrantCG,
                rect: CGRect(x: 0, y: 0, width: 22, height: 22),
                predicate: { r, g, b in r > 200 && g > 200 && b > 200 }
            ),
            "The eye must automatically draw bright arcs under .vibrantDark even when SwiftUI colorScheme is .light"
        )
        XCTAssertTrue(
            hasColorPixelInRegion(
                image: vibrantCG,
                rect: CGRect(x: 15, y: 15, width: 6, height: 6),
                predicate: { r, g, b in g > r + 40 && g > b + 30 }
            ),
            "The protected status dot must sit in the center of the eye"
        )

        // 3. Finding #3: Closed-window inline notice strip renders & respects hideIP masking
        model.hideIP = true
        model.showNotice("暂无法解锁：出口 8.8.4.4 校验未通过。", isError: true)
        let noticeRendered = try await renderPopover(
            MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        XCTAssertLessThanOrEqual(noticeRendered.sizePt.height, 590)
        assertContains(noticeRendered.text, "暂无法解锁")
        assertExcludes(noticeRendered.text, "8.8.4.4")

        // A domain with pending checks must render as unknown rather than passed.
        let (pendingModel, _) = try makeFixtureModel(transport: .tunnel(["utun4"]), cleanBackupNIC: true)
        let pendingRendered = try await renderPopover(
            MoriMenuBarPopoverView(model: pendingModel, initialGateTab: .domains, autoTriggerAuditOnAppear: false),
            scheme: .light
        )
        assertContains(pendingRendered.text, "IP 质量与风险")
        assertContains(pendingRendered.text, "0/3")
        XCTAssertTrue(pendingModel.auditReport.checks(in: .ipIntelligence).allSatisfy { $0.status == .unknown })
        XCTAssertFalse(
            hasColorPixelInRegion(
                image: pendingRendered.image,
                rect: CGRect(x: 34, y: 620, width: 32, height: 60),
                predicate: { r, g, b in g > r + 40 && g > 120 }
            ),
            "A pending domain must not render a green pass dot"
        )
    }

    @MainActor
    func testNoticeBannerColorFollowsSeverityIndependentlyOfText() async throws {
        let (model, _) = try makeFixtureModel()
        let message = "设置已保存"
        for isError in [true, false] {
            model.showNotice(message, isError: isError)
            let rendered = try await renderPopover(
                MoriMenuBarPopoverView(model: model, autoTriggerAuditOnAppear: false), scheme: .light
            )
            assertContains(rendered.text, message)
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: rendered.image).perform([request])
            let bounds = try XCTUnwrap(request.results?.first {
                $0.topCandidates(1).first.map { norm($0.string).contains(norm(message)) } == true
            }).boundingBox
            let rect = CGRect(x: bounds.minX, y: 1 - bounds.maxY, width: bounds.width, height: bounds.height)
                .applying(CGAffineTransform(scaleX: CGFloat(rendered.image.width), y: CGFloat(rendered.image.height)))
            let notice = try XCTUnwrap(rendered.image.cropping(to: rect))
            XCTAssertEqual(hasColorPixel(in: notice) { r, g, b in r > g + 60 && r > b + 60 }, isError)
        }
    }

    // MARK: - Pixel Inspection Helpers

    private func hasColorPixel(in image: CGImage, predicate: (Int, Int, Int) -> Bool) -> Bool {
        hasColorPixelInRegion(
            image: image,
            rect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            predicate: predicate
        )
    }

    private func hasColorPixelInRegion(
        image: CGImage,
        rect: CGRect,
        predicate: (Int, Int, Int) -> Bool
    ) -> Bool {
        let pixels = rgbaPixels(of: image)
        guard !pixels.isEmpty else { return false }
        let minX = max(0, Int(rect.minX))
        let maxX = min(image.width, Int(rect.maxX))
        let minY = max(0, Int(rect.minY))
        let maxY = min(image.height, Int(rect.maxY))
        for y in minY..<maxY {
            for x in minX..<maxX {
                let offset = (y * image.width + x) * 4
                let a = pixels[offset + 3]
                if a < 128 { continue }
                if predicate(Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2])) {
                    return true
                }
            }
        }
        return false
    }
}
