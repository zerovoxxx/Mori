import XCTest
@testable import MoriCore
@testable import MoriApp

// All transitions are fixtures. These tests never manage clients or change host networking.
enum VPNPageAppFixtures {
    static let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 7892)!
    static let gui = VPNPageInstance(pid: 41, started: 100, path: "/Applications/Nolock.app/Contents/MacOS/Nolock", client: .noLock, role: .gui)
    static let core = VPNPageInstance(pid: 42, started: 101, path: "/Applications/Nolock.app/Contents/MacOS/NolockCore", client: .noLock, role: .core)
    static let akGUI = VPNPageInstance(pid: 51, started: 200, path: "/Applications/AKClash.app/Contents/MacOS/clash-verge", client: .akClash, role: .gui)
    static let akCore = VPNPageInstance(pid: 52, started: 201, path: "/Applications/AKClash.app/Contents/MacOS/verge-mihomo", client: .akClash, role: .core)
    static var local: NoLockSnapshot {
        var value = NoLockSnapshot()
        let cf = ["https://1.1.1.1/dns-query#RULES", "https://1.0.0.1/dns-query#RULES"]
        let bootstrap = ["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"]
        value.configuration = ["overrideDns": true, "networkProps": ["systemProxy": true],
            "patchClashConfig": ["mixed-port": 7892, "tun": ["enable": true], "dns": [
                "enable": true, "enhanced-mode": "redir-host", "nameserver": cf, "respect-rules": true,
                "default-nameserver": bootstrap, "proxy-server-nameserver": bootstrap,
                "nameserver-policy": ["geosite:cn": cf[0]], "direct-nameserver": [String](), "fallback": [String]()]]]
        value.services = [NoLockNetworkService(name: "Wi-Fi", device: "en0", disabled: false)]
        value.serviceDNS = ["Wi-Fi": ["1.1.1.1", "1.0.0.1"]]
        value.proxy = .https(endpoint); value.endpointReachability = .reachable
        value.interfaces = ["en0", "utun4"]; value.routes = ["utun4", "utun4"]
        return value
    }
    static func active(_ client: VPNPageClient) -> VPNPageSample {
        let core = client == .noLock ? core : akCore
        let instances = client == .noLock ? [gui, core] : [core] // AKClash service core.
        return VPNPageSample(local: local, identity: VPNPageIdentity(instances: instances, owners: [core],
            ownershipKnown: true, tunnelListeners: [core.pid: ["utun4"]]))
    }
    static var clean: VPNPageSample {
        var local = local
        local.proxy = ProxyConfiguration.none; local.endpointReachability = .refused
        local.routes = ["en0", "en0"]; local.interfaces = ["en0"]
        return VPNPageSample(local: local, identity: VPNPageIdentity(ownershipKnown: true))
    }
    static var unknown: VPNPageSample {
        VPNPageSample(local: NoLockSnapshot(), identity: VPNPageIdentity(enumerationComplete: false))
    }
    static var conflict: VPNPageSample {
        var sample = active(.noLock); sample.identity.instances.append(akCore); return sample
    }
    static let success = [NoLockCheck(id: "network-chatgpt", title: "ChatGPT 连通性", level: .pass, summary: "HTTPS 请求成功")]
}

@MainActor
final class VPNPageTestDriver {
    var current: VPNPageSample
    var reads = 0
    var samples = 0
    var requests = 0
    var inspections: [VPNPageClient?] = []
    var sampleConcurrent = 0
    var maximumSampleConcurrent = 0
    var network: ((NetworkTransport) async -> [NoLockCheck])?
    var settingsHook: (() async -> Void)?
    var settingsConcurrent = 0
    var localMaximumConcurrent = 0
    var sampleHook: (() async -> Void)?
    init(_ sample: VPNPageSample) { current = sample }
    func model(interval: UInt64 = 10_000_000) -> VPNPageModel {
        VPNPageModel(sample: {
            self.samples += 1; self.sampleConcurrent += 1
            self.maximumSampleConcurrent = max(self.maximumSampleConcurrent, self.sampleConcurrent)
            self.localMaximumConcurrent = max(self.localMaximumConcurrent, self.sampleConcurrent + self.settingsConcurrent)
            defer { self.sampleConcurrent -= 1 }
            if let hook = self.sampleHook { await hook() }
            return self.current
        }, settings: {
            self.reads += 1; self.settingsConcurrent += 1
            self.localMaximumConcurrent = max(self.localMaximumConcurrent, self.sampleConcurrent + self.settingsConcurrent)
            defer { self.settingsConcurrent -= 1 }
            if let hook = self.settingsHook { await hook() }
            return VPNPageSavedSettings(snapshot: VPNPageAppFixtures.local)
        }, inspection: { initial, sample, settings in
            self.inspections.append(initial.identity.client)
            return await VPNPageInspector.inspect(sample: sample, configuration: {
                await settings().snapshot
            }, network: { transport in
                self.requests += 1
                if let network = self.network { return await network(transport) }
                return VPNPageAppFixtures.success
            }, initial: initial)
        }, pause: { try await Task.sleep(nanoseconds: interval) })
    }
}

@MainActor
func vpnEventually(_ message: String = "condition", file: StaticString = #filePath, line: UInt = #line,
                   _ predicate: () -> Bool) async throws {
    for _ in 0..<1000 {
        if predicate() { return }
        try await Task.sleep(nanoseconds: 2_000_000)
    }
    XCTFail("Timed out: " + message, file: file, line: line)
}

final class VPNPageModelTests: XCTestCase {
    typealias F = VPNPageAppFixtures
    @MainActor func testHiddenPageDoesNotStartFullInspection() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock)); let model = driver.model()
        defer { model.cancel() }
        let owner = UUID()
        model.registerVisibilityOwner(owner)
        model.windowVisibilityChanged(owner, false)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(driver.samples, 0); XCTAssertEqual(driver.inspections.count, 0)
        model.windowVisibilityChanged(owner, true)
        try await vpnEventually { model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.inspections, [.noLock])
    }
    @MainActor func testVisiblePageWithoutReportStillObserves() async throws {
        let driver = VPNPageTestDriver(F.unknown); let model = driver.model()
        defer { model.cancel() }
        model.setVisible(true)
        try await vpnEventually { driver.samples > 2 }
        XCTAssertEqual(model.report?.state, .unknown); XCTAssertEqual(driver.requests, 0)
        driver.current = F.active(.akClash)
        try await vpnEventually { model.client == .akClash && model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.reads, 0)
    }
    @MainActor func testB04B05BidirectionalSamePortHandoffsAndLateResults() async throws {
        for (first, second) in [(VPNPageClient.noLock, VPNPageClient.akClash), (.akClash, .noLock)] {
            let driver = VPNPageTestDriver(F.active(first))
            var pending: CheckedContinuation<[NoLockCheck], Never>?
            var cancelled = false
            driver.network = { _ in
                if driver.requests == 1 {
                    return await withTaskCancellationHandler(operation: {
                        await withCheckedContinuation { pending = $0 }
                    }, onCancel: { cancelled = true })
                }
                return F.success
            }
            let model = driver.model(); model.setVisible(true)
            try await vpnEventually { pending != nil }
            driver.current = F.active(second)
            try await vpnEventually { model.client == second && model.report?.overallLevel == .pass }
            XCTAssertTrue(cancelled)
            XCTAssertEqual(driver.inspections, [first, second])
            XCTAssertEqual(model.report?.savedChecks.isEmpty, second == .akClash)
            pending?.resume(returning: F.success)
            try await Task.sleep(nanoseconds: 30_000_000)
            XCTAssertEqual(model.client, second); XCTAssertEqual(model.report?.revision, driver.current.revision)
            XCTAssertFalse(model.checking)
            model.cancel()
        }
    }
    @MainActor func testB06B07ConflictCancelsRequestAndAutomaticallyRecoversEitherClient() async throws {
        for survivor in [VPNPageClient.noLock, .akClash] {
            let driver = VPNPageTestDriver(F.active(.noLock))
            var cancelled = false
            driver.network = { _ in
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
                return F.success
            }
            let model = driver.model(); model.setVisible(true)
            try await vpnEventually { driver.requests == 1 }
            driver.current = F.conflict
            try await vpnEventually { model.report?.state == .conflict && cancelled }
            XCTAssertNil(model.client); XCTAssertFalse(model.checking)
            let count = driver.requests
            try await Task.sleep(nanoseconds: 40_000_000)
            XCTAssertEqual(driver.requests, count)
            driver.network = nil; driver.current = F.active(survivor)
            try await vpnEventually { model.client == survivor && model.report?.overallLevel == .pass }
            XCTAssertEqual(driver.requests, count + 1)
            model.cancel()
        }
    }
    @MainActor func testB08B09InactiveUnknownAndPermissionLossContinueDiscovery() async throws {
        for initial in [F.clean, F.unknown] {
            let driver = VPNPageTestDriver(initial); let model = driver.model(); model.setVisible(true)
            try await vpnEventually { driver.samples > 1 }
            XCTAssertEqual(driver.requests, 0)
            driver.current = F.active(.noLock)
            try await vpnEventually { model.report?.overallLevel == .pass }
            driver.current = F.unknown
            try await vpnEventually { model.report?.state == .unknown }
            XCTAssertNil(model.client); XCTAssertFalse(model.checking)
            XCTAssertNotEqual(model.report?.overallLevel, .pass)
            let count = driver.requests
            try await Task.sleep(nanoseconds: 30_000_000)
            XCTAssertEqual(driver.requests, count)
            driver.current = F.active(.akClash)
            try await vpnEventually { model.client == .akClash && model.report?.overallLevel == .pass }
            model.cancel()
        }
    }
    @MainActor func testB11StableVersionReentryDedupManualRecheckAndSerialCollection() async throws {
        let driver = VPNPageTestDriver(F.active(.akClash))
        driver.sampleHook = { try? await Task.sleep(nanoseconds: 3_000_000) }
        let model = driver.model(interval: 1_000_000); model.setVisible(true)
        try await vpnEventually { model.report?.overallLevel == .pass && driver.samples > 5 }
        XCTAssertEqual(driver.requests, 1)
        XCTAssertEqual(driver.maximumSampleConcurrent, 1)
        for _ in 0..<3 {
            model.setVisible(false)
            let hidden = driver.samples
            try await Task.sleep(nanoseconds: 10_000_000)
            XCTAssertEqual(driver.samples, hidden)
            model.setVisible(true)
            try await vpnEventually { model.report?.overallLevel == .pass }
            XCTAssertEqual(model.stage, "检测完成；结果仅反映本次检查时的状态。")
        }
        XCTAssertEqual(driver.requests, 1)
        model.start()
        try await vpnEventually { driver.requests == 2 && !model.checking }
        XCTAssertEqual(driver.maximumSampleConcurrent, 1)
        model.cancel()
        let stopped = driver.samples
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(driver.samples, stopped)
    }
    @MainActor func testB12CancelOnlyFullTaskRemembersVersionButNewVersionRuns() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock))
        var cancelled = false
        driver.network = { _ in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
            return F.success
        }
        let model = driver.model(); model.setVisible(true)
        try await vpnEventually { driver.requests == 1 }
        model.cancelInspection()
        try await vpnEventually { cancelled }
        let count = driver.samples
        try await vpnEventually { driver.samples > count + 2 }
        XCTAssertEqual(driver.requests, 1); XCTAssertFalse(model.checking)
        XCTAssertNotEqual(model.report?.overallLevel, .pass)
        model.setVisible(false); model.setVisible(true)
        try await vpnEventually { driver.samples > count + 4 }
        XCTAssertEqual(driver.requests, 1)
        XCTAssertEqual(model.stage, "本次检测已取消；相同版本不会自动重试，仍继续本地观察。")
        driver.network = nil; driver.current = F.active(.akClash)
        try await vpnEventually { model.client == .akClash && model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, 2)
        model.cancel()
    }
    @MainActor func testB13PIDReuseOwnerAndTUNChangesInvalidateAndRecheckOnce() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock)); let model = driver.model(); model.setVisible(true)
        try await vpnEventually { model.report?.overallLevel == .pass }
        for mutation in 0..<3 {
            var next = driver.current
            if mutation == 0 {
                next.identity.instances[1].started += 1; next.identity.owners = [next.identity.instances[1]]
            } else if mutation == 1 {
                next.identity.instances[1].pid += 1; next.identity.owners = [next.identity.instances[1]]
                next.identity.tunnelListeners = [next.identity.instances[1].pid: ["utun4"]]
            } else {
                next.local.routes = ["utun8", "utun8"]; next.local.interfaces?.insert("utun8")
                next.identity.tunnelListeners = [next.identity.instances[1].pid: ["utun8"]]
            }
            driver.current = next
            try await vpnEventually { model.report?.revision == next.revision && model.report?.overallLevel == .pass }
            XCTAssertEqual(driver.requests, mutation + 2)
        }
        model.cancel()
    }
    @MainActor func testCandidateMustBeIndependentlyConfirmedBeforePageAndProbe() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock))
        var pending: CheckedContinuation<Void, Never>?
        driver.sampleHook = {
            if driver.samples == 2 { await withCheckedContinuation { pending = $0 } }
        }
        let model = driver.model(); model.setVisible(true)
        try await vpnEventually { pending != nil }
        XCTAssertTrue(model.stale); XCTAssertNil(model.report); XCTAssertNil(model.client)
        XCTAssertEqual(driver.requests, 0)
        driver.current = F.active(.akClash); pending?.resume()
        try await vpnEventually { model.client == .akClash && model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.inspections, [.akClash]); XCTAssertEqual(driver.reads, 0)
        model.cancel()
    }
    @MainActor func testB14ReleaseCancelsActiveCollectorAndRequest() async throws {
        for phase in 0..<3 {
            let driver = VPNPageTestDriver(F.active(phase == 1 ? .noLock : .akClash))
            var cancelled = false
            if phase == 0 {
                driver.sampleHook = {
                    do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
                }
            } else if phase == 1 {
                driver.settingsHook = {
                    do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
                }
            } else {
                driver.network = { _ in
                    do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { cancelled = true }
                    return F.success
                }
            }
            var model: VPNPageModel? = driver.model()
            weak var reference: VPNPageModel?
            reference = model
            model?.setVisible(true)
            try await vpnEventually { phase == 0 ? driver.samples > 0 : (phase == 1 ? driver.reads > 0 : driver.requests > 0) }
            model = nil
            try await vpnEventually { reference == nil && cancelled }
            let count = driver.samples
            try await Task.sleep(nanoseconds: 20_000_000)
            XCTAssertEqual(driver.samples, count)
        }
    }
    @MainActor func testCleanExitAndResidueWithdrawOldSuccessAndAutomaticallyRecover() async throws {
        for first in [VPNPageClient.noLock, .akClash] {
            let driver = VPNPageTestDriver(F.active(first)); let model = driver.model(); model.setVisible(true)
            try await vpnEventually { model.report?.overallLevel == .pass }
            driver.current = F.clean
            try await vpnEventually { model.report?.state == .inactive }
            XCTAssertNil(model.client); XCTAssertNotEqual(model.report?.overallLevel, .pass)
            var residue = F.clean; residue.local.proxy = .https(F.endpoint); driver.current = residue
            try await vpnEventually { model.report?.state == .residue }
            XCTAssertEqual(driver.requests, 1)
            let next: VPNPageClient = first == .noLock ? .akClash : .noLock
            driver.current = F.active(next)
            try await vpnEventually { model.client == next && model.report?.overallLevel == .pass }
            XCTAssertEqual(driver.requests, 2)
            model.cancel()
        }
    }
    @MainActor func testLocalSavedSettingsAndObserverUseOneSerialLane() async throws {
        let driver = VPNPageTestDriver(F.active(.noLock))
        driver.settingsHook = { try? await Task.sleep(nanoseconds: 30_000_000) }
        driver.sampleHook = { try? await Task.sleep(nanoseconds: 3_000_000) }
        let model = driver.model(interval: 1_000_000); model.setVisible(true)
        defer { model.cancel() }
        try await vpnEventually { model.report?.overallLevel == .pass && driver.samples > 6 }
        XCTAssertEqual(driver.reads, 1)
        XCTAssertEqual(driver.localMaximumConcurrent, 1)
        XCTAssertEqual(driver.requests, 1)
    }
    @MainActor func testVisibilityOwnerRejectsDetachedCallbacksAndRevalidatesReplacement() async throws {
        let driver = VPNPageTestDriver(F.active(.akClash)); let model = driver.model()
        defer { model.cancel() }
        let old = UUID(), current = UUID()
        model.registerVisibilityOwner(old); model.windowVisibilityChanged(old, true)
        try await vpnEventually { model.report?.overallLevel == .pass }
        let count = driver.samples
        model.registerVisibilityOwner(current); model.windowVisibilityChanged(current, true)
        XCTAssertNil(model.report, "Replacement must revalidate before restoring a cached pass")
        model.windowVisibilityChanged(old, false)
        try await vpnEventually { driver.samples >= count + 3 && model.report?.overallLevel == .pass }
        XCTAssertEqual(driver.requests, 1)
        model.windowVisibilityChanged(current, false)
        model.windowVisibilityChanged(old, true)
        let stopped = driver.samples
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(driver.samples, stopped)
    }
    @MainActor func testAppStopCannotBeRearmedByQueuedVisibleNotification() async throws {
        let driver = VPNPageTestDriver(F.unknown); let model = driver.model()
        model.setVisible(true)
        try await vpnEventually { driver.samples > 1 }
        model.cancel()
        let count = driver.samples
        model.setVisible(true) // A visibility notification that was queued before app shutdown.
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(driver.samples, count)
        model.cancel()
    }
    @MainActor func testHTTPFailureDoesNotAutoRetryStableVersion() async throws {
        let driver = VPNPageTestDriver(F.active(.akClash))
        driver.network = { _ in [NoLockCheck(id: "network-chatgpt", title: "ChatGPT", level: .unknown, summary: "请求超时")] }
        let model = driver.model(); model.setVisible(true)
        try await vpnEventually { driver.requests == 1 && !model.checking }
        let count = driver.samples
        try await vpnEventually { driver.samples > count + 3 }
        XCTAssertEqual(driver.requests, 1); XCTAssertNotEqual(model.report?.overallLevel, .pass)
        model.cancel()
    }
}
