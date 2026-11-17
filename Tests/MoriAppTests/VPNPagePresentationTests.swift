import AppKit
import SwiftUI
import Vision
import XCTest
@testable import MoriCore
@testable import MoriApp

final class VPNPagePresentationTests: XCTestCase {
    typealias F = VPNPageAppFixtures
    @MainActor func ready(_ driver: VPNPageTestDriver) async throws -> VPNPageModel {
        let model = driver.model(interval: 20_000_000); model.setVisible(true)
        try await vpnEventually { model.report != nil && !model.checking && !model.stale }
        return model
    }
    @MainActor func render(_ model: VPNPageModel, _ name: String, width: CGFloat = 920) throws -> (String, CGImage) {
        _ = NSApplication.shared
        let view = VStack(alignment: .leading, spacing: 20) {
            VPNPageHeading(model: model)
            VPNPageContent(model: model)
        }.padding(20).frame(width: width)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view); renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "SwiftUI rendering " + name)
        var texts: [String] = []
        for y in stride(from: 0, to: image.height, by: 1100) {
            let band = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: min(1300, image.height - y))))
            let request = VNRecognizeTextRequest()
            request.customWords = ["NoLock", "AKClash", "GUI", "Cloudflare", "DNS", "TUN"]
            request.recognitionLevel = .accurate; request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: band).perform([request])
            texts += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        let text = texts.joined(separator: "\n")
        return (text, image)
    }
    func normalized(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "gul", with: "gui").filter { $0.isLetter || $0.isNumber } }
    func contains(_ text: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(normalized(text).contains(normalized(value)), "Missing rendered text: " + value, file: file, line: line)
    }
    func excludes(_ text: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(normalized(text).contains(normalized(value)), "Unexpected rendered text: " + value, file: file, line: line)
    }
    @MainActor func testB01B02ActualHeadingsSubpagesAndClientSpecificRows() async throws {
        for client in [VPNPageClient.noLock, .akClash] {
            let driver = VPNPageTestDriver(F.active(client)); let model = try await ready(driver)
            defer { model.cancel() }
            let (text, _) = try render(model, client.rawValue)
            for value in ["VPN检测", client.name + " 只读诊断", client.name + " 核心", client.name + " GUI", "本机 7892 监听归属", "系统代理实际状态", "TUN 实际路径", "HTTPS 请求成功", "本次检查符合 " + client.name + " 约定", "Safari", "Claude"] { contains(text, value) }
            if client == .noLock {
                XCTAssertEqual(model.subtitle, "检查 NoLock 的代理、TUN 与 DNS，保持网络配置不变。")
                for value in ["检查 NoLock", "NoLock 保存设置", "物理网卡 DNS 设置", "Cloudflare DoH", "redir-host", "校内网模式", "保存设置采集", "保存设置不等于当前生效配置"] { contains(text, value) }
                XCTAssertEqual(driver.reads, 1)
            } else {
                XCTAssertEqual(model.subtitle, "检查 AKClash 的运行状态、系统接管与连通性。")
                contains(text, "检查 AKClash 的运行状态"); contains(text, "AKClash 双开约定")
                contains(text, "实际 DNS/DoH 未验证")
                for value in ["NoLock 保存设置", "Cloudflare", "redir-host", "校内网", "物理网卡 DNS 设置"] { excludes(text, value) }
                XCTAssertEqual(driver.reads, 0)
            }
        }
    }
    @MainActor func testB03AKClashMissingEitherRequiredPathRendersNonPassingResult() async throws {
        for missingProxy in [true, false] {
            var sample = F.active(.akClash)
            if missingProxy { sample.local.proxy = ProxyConfiguration.none }
            else { sample.local.routes = ["en0", "en0"] }
            let driver = VPNPageTestDriver(sample); let model = try await ready(driver)
            defer { model.cancel() }
            XCTAssertNotEqual(model.report?.overallLevel, .pass)
            let (text, _) = try render(model, missingProxy ? "ak-no-proxy" : "ak-no-tun", width: 640)
            contains(text, missingProxy ? "未启用系统 HTTPS 代理" : "采样目标未经过隧道")
            contains(text, "必须同时开启"); excludes(text, "本次检查符合 AKClash 约定")
        }
    }
    @MainActor func testB04B05ActualRenderedHandoffsRestoreOnlyCurrentClientContent() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock)); let model = try await ready(driver)
        defer { model.cancel() }
        for client in [VPNPageClient.akClash, .noLock] {
            driver.current = F.active(client)
            try await vpnEventually { model.client == client && model.report?.overallLevel == .pass }
            let (text, _) = try render(model, "handoff-" + client.rawValue)
            contains(text, client.name + " 只读诊断"); contains(text, "检查 " + client.name)
            if client == .akClash { excludes(text, "NoLock 保存设置"); excludes(text, "Cloudflare") }
            else { contains(text, "NoLock 保存设置"); contains(text, "Cloudflare DoH") }
        }
        XCTAssertEqual(driver.requests, 3)
    }
    @MainActor func testB06B07ConflictAndRecoveryActuallyRender() async throws {
        let driver = VPNPageTestDriver(F.conflict); let model = try await ready(driver)
        defer { model.cancel() }
        let (text, _) = try render(model, "conflict")
        for value in ["VPN检测", "NoLock 与 AKClash 同时运行", "请从客户端菜单完全退出其中一个", "关闭窗口不等于完全退出", "NoLock 核心", "AKClash 核心"] { contains(text, value) }
        for value in ["NoLock 只读诊断", "AKClash 只读诊断", "保存设置", "自动修复", "自动关闭"] { excludes(text, value) }
        XCTAssertEqual(driver.requests, 0)
        driver.current = F.active(.akClash)
        try await vpnEventually { model.client == .akClash && model.report?.overallLevel == .pass }
        let (recovered, _) = try render(model, "conflict-recovered")
        contains(recovered, "AKClash 只读诊断"); excludes(recovered, "同时运行")
        XCTAssertEqual(driver.requests, 1)
    }
    @MainActor func testB08B09PublicStatesAndUnstableCandidateRemoveOldGreenAndCounts() async throws {
        for (name, sample, text) in [("inactive", F.clean, "未检测到运行中的代理客户端"),
                                     ("unknown", F.unknown, "部分状态未确认")] {
            let driver = VPNPageTestDriver(sample); let model = try await ready(driver)
            let (rendered, _) = try render(model, name)
            contains(rendered, text); excludes(rendered, "NoLock 保存设置")
            XCTAssertEqual(driver.requests, 0); model.cancel()
        }
        let driver = VPNPageTestDriver(F.active(.noLock)); let model = try await ready(driver)
        defer { model.cancel() }
        var pending: CheckedContinuation<Void, Never>?
        // First sample discovers the change; hold the *next*, independent confirmation.
        var hookCalls = 0
        driver.sampleHook = {
            hookCalls += 1
            if hookCalls == 2 { await withCheckedContinuation { pending = $0 } }
        }
        driver.current = F.active(.akClash)
        try await vpnEventually { pending != nil && model.stale }
        let (stale, image) = try render(model, "reidentifying")
        contains(stale, "正在重新识别代理客户端")
        for old in ["NoLock 保存设置", "本次检查符合", "HTTPS 请求成功", "运行与链路"] { excludes(stale, old) }
        XCTAssertNil(model.report)
        XCTAssertEqual(greenPixels(image), 0)
        pending?.resume()
        try await vpnEventually { model.client == .akClash && !model.checking }
    }
    @MainActor func testB10B16ServiceCoreTwoGUIsAndUnownedTunnelActuallyRender() async throws {
        var service = F.active(.akClash); service.identity.instances += [F.gui, F.akGUI]
        let driver = VPNPageTestDriver(service); let model = try await ready(driver)
        defer { model.cancel() }
        let (bothGUI, _) = try render(model, "two-guis")
        contains(bothGUI, "AKClash 只读诊断"); excludes(bothGUI, "同时运行")
        var unowned = F.active(.akClash); unowned.identity.tunnelListeners = [:]
        unowned.local.proxy = ProxyConfiguration.none; driver.current = unowned
        try await vpnEventually { model.report?.revision == unowned.revision && !model.checking }
        let (text, _) = try render(model, "unowned-tun")
        contains(text, "归属未确认"); contains(text, "未发送请求")
        excludes(text, "本次检查符合 AKClash 约定")
        XCTAssertEqual(driver.requests, 1)
    }
    @MainActor func testResidueStartingCoreOnlyAndNoLockSavedFailureRemainVisible() async throws {
        var residue = F.clean; residue.local.proxy = .https(F.endpoint)
        var starting = F.clean; starting.identity.instances = [F.akGUI]
        var coreOnly = F.active(.noLock); coreOnly.identity.instances = [F.core]
        for (name, sample, expected) in [("residue", residue, "发现不可用的本机代理设置"),
                                         ("starting", starting, "核心尚未就绪"),
                                         ("core-only", coreOnly, "发现 NoLock 核心GUI未检出")] {
            let driver = VPNPageTestDriver(sample); let model = try await ready(driver)
            let (text, _) = try render(model, name, width: 640)
            contains(text, expected)
            XCTAssertNotEqual(model.report?.overallLevel, .pass)
            if name == "starting" { contains(text, "AKClash GUI"); XCTAssertEqual(driver.requests, 0) }
            if name == "residue" { contains(text, "TCP 拒绝连接"); XCTAssertEqual(driver.requests, 0) }
            model.cancel()
        }
        let driver = VPNPageTestDriver(F.active(.noLock))
        let model = VPNPageModel(sample: { driver.current }, settings: {
            var local = F.local; local.configuration?["networkProps"] = ["systemProxy": false]
            return VPNPageSavedSettings(snapshot: local)
        }, inspection: { initial, sample, settings in
            await VPNPageInspector.inspect(sample: sample, configuration: { await settings().snapshot },
                network: { _ in F.success }, initial: initial)
        })
        defer { model.cancel() }
        model.setVisible(true)
        try await vpnEventually { model.report?.overallLevel == .failure && !model.checking }
        let (text, _) = try render(model, "nolock-saved-failure", width: 640)
        XCTAssertEqual(model.title, "发现不符合 NoLock 约定的项目")
        contains(text, "发现不符合 NoLock 约定"); contains(text, "已关闭本页要求与 TUN 同时开启")
    }
    func greenPixels(_ image: CGImage) -> Int {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: bytes.count, by: 4).filter {
            Int(bytes[$0 + 1]) > Int(bytes[$0]) + 25 && Int(bytes[$0 + 1]) > Int(bytes[$0 + 2]) + 15
        }.count
    }
    @MainActor func testB14ActualWindowVisibilityCloseAndUnmountCancelAllWork() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let driver = VPNPageTestDriver(F.active(.akClash)); let model = driver.model()
        defer { model.cancel() }
        let window = NSWindow(contentRect: CGRect(x: 10, y: 10, width: 920, height: 600),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ScrollView { VPNPageView(model: model) })
        window.orderFrontRegardless(); window.display()
        try await vpnEventually { model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, 1)
        for action in 0..<3 {
            // Cancel an actual in-flight request when the window hides/minimizes/unmounts.
            var cancelled = false
            driver.network = { _ in
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
                return F.success
            }
            let prior = driver.requests; model.start()
            try await vpnEventually { driver.requests > prior }
            if action == 0 { window.orderOut(nil) }
            if action == 1 { window.miniaturize(nil) }
            if action == 2 { window.contentView = NSView() }
            try await vpnEventually { cancelled && !model.checking }
            try await Task.sleep(nanoseconds: 20_000_000)
            let hidden = driver.samples
            try await Task.sleep(nanoseconds: 40_000_000)
            XCTAssertEqual(driver.samples, hidden)
            driver.network = nil
            if action == 1 { window.deminiaturize(nil) }
            if action == 2 { window.contentView = NSHostingView(rootView: ScrollView { VPNPageView(model: model) }) }
            window.orderFrontRegardless(); window.display()
            try await vpnEventually { driver.samples > hidden && model.report?.overallLevel == .pass }
        }
        // A completed version is reused after an actual window reopening.
        let requests = driver.requests
        window.orderOut(nil)
        try await Task.sleep(nanoseconds: 20_000_000)
        window.orderFrontRegardless(); window.display()
        try await vpnEventually { model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, requests)
        weak var observer: VPNPageVisibility.Observer?
        observer = findObserver(window.contentView!)
        XCTAssertNotNil(observer)
        window.contentView = NSView()
        try await vpnEventually { observer == nil }
        window.contentView = NSHostingView(rootView: ScrollView { VPNPageView(model: model) })
        window.display()
        try await vpnEventually { model.report?.overallLevel == .pass }
        let beforeRapidRemount = driver.requests
        let samplesBeforeRapidRemount = driver.samples
        for _ in 0..<5 {
            window.contentView = NSView()
            window.contentView = NSHostingView(rootView: ScrollView { VPNPageView(model: model) })
            window.display()
        }
        try await vpnEventually { driver.samples >= samplesBeforeRapidRemount + 3 && model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, beforeRapidRemount)
        window.close()
        try await Task.sleep(nanoseconds: 20_000_000)
        let closed = driver.samples
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(driver.samples, closed)
    }
    @MainActor func testB12ActualCancelAndRecheckButtonsDriveTheModel() async throws {
        _ = NSApplication.shared
        let driver = VPNPageTestDriver(F.active(.akClash)); let model = driver.model()
        defer { model.cancel() }
        var cancelled = false
        driver.network = { _ in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
            return F.success
        }
        let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 600, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: HStack { VPNPageActions(model: model) }.padding()
            .frame(width: 600, height: 100).background(Color.white).environment(\.colorScheme, .light))
        window.orderFrontRegardless(); window.display()
        model.setVisible(true)
        try await vpnEventually { driver.requests == 1 }
        try await pressButton("取消本次检测", in: window)
        try await vpnEventually { cancelled && !model.checking }
        let count = driver.samples
        try await vpnEventually { driver.samples > count + 2 }
        XCTAssertEqual(driver.requests, 1)
        driver.network = nil
        try await pressButton("重新检测", in: window)
        try await vpnEventually { driver.requests == 2 && model.report?.overallLevel == .pass }
    }
    @MainActor func testSameTurnWindowHideAndReopenRevalidatesBeforeFiveSecondPoll() async throws {
        _ = NSApplication.shared
        let driver = VPNPageTestDriver(F.active(.akClash)); let model = driver.model(interval: 5_000_000_000)
        let window = NSWindow(contentRect: CGRect(x: 10, y: 10, width: 920, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); model.cancel() }
        window.contentView = NSHostingView(rootView: ScrollView { VPNPageView(model: model) })
        window.orderFrontRegardless(); window.display()
        try await vpnEventually { model.report?.overallLevel == .pass }
        var pending: CheckedContinuation<Void, Never>?
        driver.sampleHook = { if pending == nil { await withCheckedContinuation { pending = $0 } } }
        window.orderOut(nil); window.orderFrontRegardless(); window.display()
        try await vpnEventually("reopening reviews immediately rather than waiting five seconds") { pending != nil }
        XCTAssertNil(model.report, "Cached success must be withdrawn until the reopened window revalidates")
        pending?.resume()
        try await vpnEventually { model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, 1)
    }
    @MainActor func testVisibilityDeliveryIsDeferredAndSurvivesObserverRelease() async throws {
        var deliveries: [Bool] = []
        var observer: VPNPageVisibility.Observer? = VPNPageVisibility.Observer()
        observer?.changed = { _, visible in deliveries.append(visible) }
        observer?.stop(); observer?.stop()
        XCTAssertTrue(deliveries.isEmpty, "Representable lifecycle must not publish synchronously during view updates")
        observer = nil
        try await vpnEventually { deliveries == [false] }
    }
    @MainActor func testB18ActualNavigationKeepsOtherPagesAndReusesVPNVersion() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let protection = MoriModel(store: StateStore(directory: directory.appendingPathComponent("state"),
            legacyDirectory: directory.appendingPathComponent("absent-legacy")), startMonitoring: false)
        let coffee = CoffeeModel(directory: directory.appendingPathComponent("coffee"))
        let driver = VPNPageTestDriver(F.active(.akClash)); let vpn = driver.model()
        defer { vpn.cancel(); coffee.cancel() }
        let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 1080, height: 800),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        window.contentView = NSHostingView(rootView: MoriView(model: protection, coffee: coffee, nolock: vpn)
            .frame(width: 1080, height: 800).environment(\.colorScheme, .light))
        window.makeKeyAndOrderFront(nil); window.display()
        try await Task.sleep(nanoseconds: 60_000_000)
        contains(try mainAreaText(window), "保护概览")
        XCTAssertEqual(driver.samples, 0); XCTAssertFalse(protection.state.enabled)
        try await pressButton("VPN检测", in: window, sidebar: true)
        try await vpnEventually { vpn.report?.overallLevel == .pass }
        let vpnText = try mainAreaText(window)
        contains(vpnText, "VPN检测"); contains(vpnText, "检查 AKClash 的运行状态")
        try await pressButton("Coffee检测", in: window, sidebar: true)
        try await Task.sleep(nanoseconds: 60_000_000)
        let hidden = driver.samples
        contains(try mainAreaText(window), "Coffee检测")
        contains(try mainAreaText(window), "复用 Net.Coffee 检测结果")
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(driver.samples, hidden)
        XCTAssertFalse(coffee.checking); XCTAssertNil(coffee.report)
        try await pressButton("VPN检测", in: window, sidebar: true)
        try await vpnEventually { vpn.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, 1)
        contains(try mainAreaText(window), "AKClash 只读诊断")
        XCTAssertFalse(protection.state.enabled)
    }
    @MainActor func mainAreaText(_ window: NSWindow) throws -> String {
        try windowText(window).filter { $0.boundingBox.minX > 0.18 }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    @MainActor func windowText(_ window: NSWindow) throws -> [VNRecognizedTextObservation] {
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded(); window.display()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]; request.recognitionLevel = .accurate
        request.customWords = ["取消本次检测", "重新检测", "VPN检测", "Coffee检测", "AKClash"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
        return request.results ?? []
    }
    /// SwiftUI buttons are drawn inside NSHostingView rather than NSButton subviews.
    /// Locate their actual rendered glyphs and send mouse events only to this fixture window.
    @MainActor func pressButton(_ title: String, in window: NSWindow, sidebar: Bool = false) async throws {
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 40_000_000)
        let host = try XCTUnwrap(window.contentView)
        let target = try XCTUnwrap(windowText(window).first {
            (!sidebar || $0.boundingBox.midX * host.bounds.width < 184)
                && normalized($0.topCandidates(1).first?.string ?? "").contains(normalized(title))
        }, "Actual button text: " + title)
        let point = NSPoint(x: target.boundingBox.midX * host.bounds.width,
                            y: target.boundingBox.midY * host.bounds.height)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime + 0.01, windowNumber: window.windowNumber,
            context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down); window.sendEvent(up)
    }
    @MainActor func findObserver(_ view: NSView) -> VPNPageVisibility.Observer? {
        if let observer = view as? VPNPageVisibility.Observer { return observer }
        return view.subviews.lazy.compactMap { self.findObserver($0) }.first
    }
}
