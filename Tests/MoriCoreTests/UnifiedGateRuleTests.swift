import XCTest
@testable import MoriCore

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

final class UnifiedGateRuleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func healthySnapshot(ip: String = "8.8.8.8", country: String = "JP",
                                 transport: NetworkTransport = .tunnel(["utun4"])) -> AuditObservationSnapshot {
        var snap = AuditObservationSnapshot()
        snap.now = now
        snap.isCompleteL2 = true
        snap.local = .healthy(interface: transport.summary)
        snap.transport = transport
        snap.lastConfirmedTransport = transport
        snap.exit = .known(ExitObservation(ip: ip, country: country, timestamp: now))
        snap.processes = .healthy(count: 1)
        snap.consistency = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: ip, country: country, timestamp: now)),
            claude: .success(ExitObservation(ip: ip, country: country, timestamp: now)),
            domesticIP: "223.5.5.5"
        )
        snap.ecosystem = EcosystemObservation(
            endpoints: [
                EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 90, reachable: true),
                EcosystemEndpointProbe(host: "api.anthropic.com", httpStatus: 401, milliseconds: 110, reachable: true),
                EcosystemEndpointProbe(host: "www.anthropic.com", httpStatus: 200, milliseconds: 95, reachable: true),
            ],
            serviceIndicator: "none"
        )
        snap.intelligence = .success(IPIntelligenceData(
            providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
            country: "Japan", countryCode: country, city: "Tokyo", asn: 15169,
            organization: "Example ISP", timezone: "Asia/Tokyo", trustScore: 95,
            isResidential: true, isDatacenter: false,
            isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
        ))
        snap.ipv6 = HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", device: "en0", ipv6Enabled: false, active: true)])
        snap.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])
        ])
        snap.dnsLeak = .success(DNSLeakObservation(resolvers: [
            DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
        ]))
        snap.stun = STUNObservation(mode: .autoTunnel, mappedIPs: [ip], respondedServers: ["stun.cloudflare.com:3478"])
        snap.hostTimezone = HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540)
        snap.hostLocale = HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"], desktopLanguages: ["ja-JP"])
        snap.hostDevice = HostDeviceObservation(matchedChineseFonts: [], vmPresent: false, gpuModel: "Apple M3", resolution: "2560x1600", virtualGPUDetected: false)
        snap.browserRender = .success(BrowserRenderSnapshot(
            timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
            platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
            webglState: "passed", webglVendor: "Apple", webglRenderer: "Apple GPU", webglHash: "12345678",
            canvasState: "passed", canvasHash: "87654321"
        ))
        snap.cliEnv = HostCLIEnvObservation(cliInstallationPaths: ["/opt/homebrew/bin/claude"], detectedAuthEnvKeys: [])
        return snap
    }

    func testExitGeoSummaryDeduplicatesCityStatesAndPreservesDistinctCities() {
        for (country, city, expected) in [("Singapore", "Singapore", "Singapore"),
                                          ("Hong Kong", "HONG KONG", "Hong Kong"),
                                          ("Japan", "Tokyo", "Japan · Tokyo")] {
            var snapshot = healthySnapshot()
            snapshot.intelligence = .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee,
                                                                ip: "8.8.8.8", country: country, city: city))
            XCTAssertEqual(AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot).exitGeoSummary, expected)
        }
    }

    func testSwitchVerificationWaitsAtBothGatesAndStillTripsOnConfirmedHazards() throws {
        var snapshot = healthySnapshot()
        snapshot.lastConfirmedTransport = .systemHTTPS(try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7890)))
        snapshot.verifyingTransportSwitch = true
        let report = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
        let pending = "系统代理已切换，正在确认是否有运行中的 Claude。"
        XCTAssertEqual(report.check(.netPathStability)?.status, .unknown)
        XCTAssertEqual(report.check(.netPathStability)?.summary, pending)
        XCTAssertEqual(report.l1Decision, .wait(pending))
        XCTAssertEqual(report.l2Decision, .wait(pending))
        snapshot.local = .unsafe("代理连接被拒绝")
        let unsafe = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
        XCTAssertEqual(unsafe.l1Decision, .trip("代理连接被拒绝"))
        XCTAssertEqual(unsafe.l2Decision, unsafe.l1Decision)
    }

    func testReportCopyAndMachineValuesRemainIndependent() throws {
        var snapshot = healthySnapshot()
        snapshot.stun = STUNObservation(mode: .autoTunnel, mappedIPs: ["1.1.1.1"], respondedServers: ["stun.cloudflare.com:3478"])
        let report = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
        XCTAssertEqual(report.check(.leakWebRTCUDP)?.detail, "测试服务器：Cloudflare")
        XCTAssertEqual(report.check(.leakWebRTCUDP)?.metadata["respondedServers"], "stun.cloudflare.com:3478")
        XCTAssertEqual(report.check(.ipRiskFlags)?.metadata["proxy"], "否")
        XCTAssertTrue(report.riskFlags.contains { $0.label == "代理" })
        XCTAssertTrue(try XCTUnwrap(report.check(.egressEcosystem)).detail.contains("可连接 · 110 ms"))
        XCTAssertTrue(try XCTUnwrap(report.check(.ipTrustScore)).summary.contains("极佳"))
        XCTAssertEqual(CheckFrequencyTier.allCases.map(\.rawValue), ["F1", "F2", "F3", "F4"])
        for check in report.checks {
            let copy = [check.id.title, check.id.explanation, check.id.cadenceLabel, check.id.blockingCondition,
                        check.id.blockingToggleNotice?.message ?? "", check.summary, check.detail].joined(separator: "\n")
            for retired in ["F1", "F2", "F3", "F4", "ASN", "权威", "采样", "画像", "指纹", "黑名单", "白名单",
                            "离线 IP 表", "STUN", "Fake-IP", "负载均衡节点", "新基准", "HTTP 401", "2000::/3"] {
                XCTAssertFalse(copy.contains(retired), "\(check.id): \(retired) in \(copy)")
            }
        }
        let oldStop = "急停结果：已终止 2，已退出 0，身份变化 0，待核实 0，失败 1。"
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage(oldStop), "已停止 2 个 Claude 进程，1 个进程未能停止，请手动退出")
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage("本机规则阻断：极度纯净"), "网卡 DNS 异常：极佳")
    }

    // MARK: - Required emergency-stop checks and configurable launch policies

    func testAC01_TwentyTwoChecksAndHardChecksCannotBeDowngradedOrSkipped() throws {
        XCTAssertEqual(CheckID.allCases.count, 22)
        XCTAssertEqual(CheckID.hardChecks.count, 7)
        XCTAssertEqual(CheckID.configurableChecks.count, 15)
        XCTAssertEqual(CheckDomain.activeDomains.count, 6)
        XCTAssertTrue(CheckDomain.allCases.contains(.proxyClient))
        XCTAssertEqual(ConfigurableAction.allCases, [.block, .warn])
        XCTAssertEqual(Set(CheckID.allCases.filter { $0.tier == .l1 }), Set(CheckID.hardChecks))
        XCTAssertEqual(Set(CheckID.hardChecks), [.netTransport, .netPathStability, .gateProcessIntegrity, .gateStatePermit,
                                                  .egressCountry, .egressRestricted, .egressIPPin])
        XCTAssertEqual(CheckFrequencyTier.allCases.map { tier in CheckID.allCases.filter { $0.frequencyTier == tier }.count }, [4, 3, 5, 10])
        XCTAssertEqual(CheckID.allCases.filter { $0.blockingToggleNotice != nil }.count, 10)
        XCTAssertEqual(CheckID.allCases.filter { $0.probeTTL != nil }.count, 8)

        let settings = MoriSettings()
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: healthySnapshot())
        XCTAssertEqual(report.checks.count, 22)
        XCTAssertEqual(report.blockingPassCount, 12)
        XCTAssertEqual(report.blockingTotalCount, 12)
        XCTAssertEqual(report.blockingStrategyCount, 12)
        XCTAssertEqual(report.warningStrategyCount, 10)
        XCTAssertEqual(report.l1Decision, .allow)
        XCTAssertEqual(report.l2Decision, .allow)

        // Programmatic attempts to mutate any Hard check must be refused.
        var policy = AuditPolicyConfig()
        for hard in CheckID.hardChecks {
            XCTAssertFalse(policy.setAction(.warn, for: hard), "Hard check \(hard.rawValue) must refuse warn")
            XCTAssertEqual(policy.enforcement(for: hard), .hard)
        }

        // Serialized JSON attempting to set any Hard check to skip or warn MUST be rejected on decode.
        for hard in CheckID.hardChecks {
            for attempted in ["skip", "warn", "block"] {
                let raw = """
                {"actions": {"\(hard.rawValue)": "\(attempted)"}}
                """
                XCTAssertThrowsError(try JSONDecoder().decode(AuditPolicyConfig.self, from: Data(raw.utf8)),
                                     "Serialized override \(hard.rawValue)=\(attempted) must be rejected")
            }
        }
    }

    func testConfirmedMultiTargetMismatchTripsButMissingTargetOnlyBlocksLaunch() {
        let healthy = ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now)
        let failures: [(ExitObservation, Bool)] = [
            (ExitObservation(ip: "223.5.5.5", country: "CN", timestamp: now), false),
            (ExitObservation(ip: "8.8.4.4", country: "US", timestamp: now), false),
            (ExitObservation(ip: "8.8.4.4", country: "JP", timestamp: now), true),
        ]
        for (other, exactIP) in failures {
            var settings = MoriSettings()
            settings.auditPolicy.setAction(exactIP ? .block : .warn, for: .egressConsistency)
            var snapshot = healthySnapshot()
            snapshot.consistency = EgressConsistencyObservation(cloudflare: .success(healthy), claude: .success(other))
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
            XCTAssertEqual(report.check(.egressConsistency)?.status, .fail)
            XCTAssertEqual(report.check(.egressCountry)?.status, other.country == "JP" ? .pass : .fail)
            XCTAssertEqual(report.check(.egressRestricted)?.status, other.country == "CN" ? .fail : .pass)
            guard case .trip = report.l1Decision else { return XCTFail("Confirmed blocking violation must trip") }
        }

        var snapshot = healthySnapshot()
        snapshot.consistency = EgressConsistencyObservation(cloudflare: .success(healthy), claude: .failure("请求超时"))
        let report = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
        XCTAssertEqual(report.check(.egressConsistency)?.status, .unknown)
        XCTAssertEqual(report.l1Decision, .allow)
        guard case .wait = report.l2Decision else { return XCTFail("A missing target must block launch and recovery") }
    }

    // MARK: - AC-02: 10-Country Restricted Hard Block & Offline CN IPv4

    func testAC02_TenRestrictedCountriesBlockedInSettingsAndRuntimeAndOfflineCNIPv4() {
        XCTAssertEqual(RestrictedRegions.countries.count, 10)
        XCTAssertGreaterThan(OfflineCNIPv4.rangeCount, 4000)

        for code in RestrictedRegions.orderedCodes {
            var settings = MoriSettings()
            settings.country = code
            let err = settings.validationError
            XCTAssertNotNil(err, "Restricted country \(code) must fail validationError")
        }

        // Runtime country match against any of the 10 countries must fail egress.restricted and trip L1.
        let settings = MoriSettings() // JP
        for code in RestrictedRegions.orderedCodes {
            let snap = healthySnapshot(ip: "8.8.8.8", country: code)
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
            XCTAssertEqual(report.check(.egressRestricted)?.status, .fail, "Expected fail for \(code)")
            guard case .trip = report.l1Decision else {
                return XCTFail("Expected L1 trip for restricted country \(code)")
            }
        }

        // Offline CN IPv4 CIDR must hard-block and trip L1 EVEN WHEN trace country code claims JP!
        for cnIP in ["223.5.5.5", "114.114.114.114", "202.96.128.86", "119.29.29.29"] {
            XCTAssertTrue(OfflineCNIPv4.contains(cnIP), "\(cnIP) must match OfflineCNIPv4")
            let snap = healthySnapshot(ip: cnIP, country: "JP")
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
            XCTAssertEqual(report.check(.egressRestricted)?.status, .fail)
            guard case .trip = report.l1Decision else {
                return XCTFail("Offline CN IP \(cnIP) must trip L1 even when loc=JP")
            }
        }
        XCTAssertFalse(OfflineCNIPv4.contains("1.1.1.1"))
        XCTAssertFalse(OfflineCNIPv4.contains("8.8.8.8"))
    }

    // MARK: - AC-03: L1 Trip Boundary vs L2 Block Boundary Separation

    func testAC03_ConfigurableFailuresTripAndUnknownOnlyWithholdsLaunch() {
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .ipTrustScore)
        settings.auditPolicy.setAction(.block, for: .leakNICDNS)
        settings.auditPolicy.setAction(.block, for: .leakIPv6)

        // Fail trust score (<25)
        var snap1 = healthySnapshot()
        snap1.intelligence = .success(IPIntelligenceData(
            providerName: "Net.Coffee", providerKind: .netCoffee, ip: "8.8.8.8",
            countryCode: "JP", trustScore: 10, isResidential: true, isDatacenter: false,
            isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
        ))
        let report1 = AuditEvaluator.evaluate(settings: settings, snapshot: snap1)
        XCTAssertEqual(report1.check(.ipTrustScore)?.status, .fail)
        guard case .trip = report1.l1Decision else { return XCTFail("Confirmed violation must trip") }
        XCTAssertEqual(report1.l2Decision, report1.l1Decision)

        // Unknown NIC DNS under block action -> L2 wait, L1 still allow
        var snap2 = healthySnapshot()
        snap2.nicDNS = HostNICDNSObservation(inspectionError: "networksetup error")
        let report2 = AuditEvaluator.evaluate(settings: settings, snapshot: snap2)
        XCTAssertEqual(report2.check(.leakNICDNS)?.status, .unknown)
        XCTAssertEqual(report2.l1Decision, .allow)
        guard case .wait = report2.l2Decision else {
            return XCTFail("Configurable block unknown must block L2 via .wait")
        }

        // Fail IPv6 under block action -> L2 wait, L1 still allow
        var snap3 = healthySnapshot()
        snap3.ipv6 = HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: true, active: true)])
        let report3 = AuditEvaluator.evaluate(settings: settings, snapshot: snap3)
        XCTAssertEqual(report3.check(.leakIPv6)?.status, .fail)
        guard case .trip = report3.l1Decision else { return XCTFail("Confirmed violation must trip") }
        XCTAssertEqual(report3.l2Decision, report3.l1Decision)

        // gate.cli_env under block action with detected override key -> L2 wait, L1 still allow
        var settingsCLI = MoriSettings()
        settingsCLI.auditPolicy.setAction(.block, for: .gateCLIEnv)
        var snap4 = healthySnapshot()
        snap4.cliEnv = HostCLIEnvObservation(cliInstallationPaths: ["/usr/local/bin/claude"], detectedAuthEnvKeys: ["ANTHROPIC_API_KEY"])
        let report4 = AuditEvaluator.evaluate(settings: settingsCLI, snapshot: snap4)
        XCTAssertEqual(report4.check(.gateCLIEnv)?.status, .fail)
        guard case .trip = report4.l1Decision else { return XCTFail("Confirmed violation must trip") }
        XCTAssertEqual(report4.l2Decision, report4.l1Decision)
    }

    // MARK: - Full probing after migration and honest unknown/warn verdicts

    func testEcosystemTransportTimeoutNeverBecomesConfirmedFailure() async {
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .egressEcosystem)
        var snapshot = healthySnapshot()
        snapshot.consecutiveEcosystemFailures = 2
        snapshot.ecosystem = await EgressConsistencyInspector { _, _, _ in throw URLError(.timedOut) }.inspectEcosystem()
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
        XCTAssertEqual(report.check(.egressEcosystem)?.status, .unknown)
        XCTAssertEqual(report.l1Decision, .allow)
        guard case .wait = report.l2Decision else { return XCTFail("Unknown reachability must withhold admission") }
        snapshot.ecosystem = await EgressConsistencyInspector { _, _, _ in throw URLError(.cannotConnectToHost) }.inspectEcosystem()
        snapshot.consecutiveEcosystemFailures = 1
        let first = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
        XCTAssertEqual(first.check(.egressEcosystem)?.status, .fail)
        guard case .warn = first.l1Decision, case .wait = first.l2Decision else { return XCTFail("Debounce only at runtime") }
    }

    func testFingerprintAndNetworkFailuresAreIndependentOfPolicy() {
        var snapshot = healthySnapshot()
        snapshot.hostDevice = HostDeviceObservation(vmPresent: true)
        snapshot.browserRender = .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"], platform: "MacIntel",
                                                                 userAgent: "Macintosh", webglState: "passed", webglRenderer: "SwiftShader", canvasState: "passed"))
        snapshot.hostLocale = HostLocaleObservation(systemLanguages: ["en-US"], desktopLanguages: ["ja-JP"])
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.warn, for: .fpLocaleLang)
        for id in [CheckID.fpHostDevice, .fpBrowserRender, .fpLocaleLang] {
            let warning = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
            XCTAssertEqual(warning.check(id)?.status, .fail)
            XCTAssertTrue(warning.l2Decision.mayLaunch)
            settings.auditPolicy.setAction(.block, for: id)
            let blocking = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
            guard case .trip = blocking.l1Decision else { return XCTFail(id.rawValue) }
            XCTAssertFalse(blocking.l2Decision.mayLaunch)
            settings.auditPolicy.setAction(.warn, for: id)
        }
        snapshot.previousIP = "8.8.8.8"
        snapshot.distinctIPCount48h = 3
        settings.auditPolicy.setAction(.block, for: .egressIPChurn)
        settings.auditPolicy.setAction(.block, for: .leakWebRTCUDP)
        snapshot.stun = STUNObservation(mode: .autoTunnel)
        let stable = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
        XCTAssertEqual(stable.check(.egressIPChurn)?.status, .warn)
        XCTAssertEqual(stable.check(.leakWebRTCUDP)?.status, .warn)
        XCTAssertTrue(stable.l2Decision.mayLaunch)
    }

    func testDatacenterExitWarnsUnderBothPoliciesAndUnknownStillWithholdsAdmission() {
        var settings = MoriSettings()
        var snapshot = healthySnapshot()
        snapshot.intelligence = .success(IPIntelligenceData(providerName: "fixture", providerKind: .netCoffee,
                                                            ip: "8.8.8.8", trustScore: 95, isDatacenter: true))
        for action in ConfigurableAction.allCases {
            settings.auditPolicy.setAction(action, for: .ipNetworkType)
            snapshot.blockingOnly = action == .block
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
            XCTAssertEqual(report.check(.ipNetworkType)?.status, .warn)
            XCTAssertEqual(report.check(.ipNetworkType)?.summary, "机房 IP")
            XCTAssertEqual(report.networkTypeLabel, "机房 IP")
            XCTAssertEqual(report.l1Decision, .allow)
            XCTAssertTrue(report.l2Decision.mayLaunch)
        }

        settings.auditPolicy.setAction(.block, for: .ipNetworkType)
        snapshot.intelligence = .failure("请求超时")
        let unknown = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
        XCTAssertEqual(unknown.check(.ipNetworkType)?.status, .unknown)
        XCTAssertEqual(unknown.networkTypeLabel, "待检测")
        XCTAssertEqual(unknown.l1Decision, .allow)
        guard case .wait = unknown.l2Decision else { return XCTFail("Unknown classification must withhold admission") }
    }

    func testConfirmedNonDatacenterExitPassesWithoutResidentialClassification() {
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .ipNetworkType)
        var base = healthySnapshot()
        base.intelligence = .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: "8.8.8.8", isDatacenter: false))
        let result = AuditEvaluator.evaluate(settings: settings, snapshot: base)
        XCTAssertEqual(result.check(.ipNetworkType)?.status, .pass)
        XCTAssertEqual(result.check(.ipNetworkType)?.summary, "非机房 IP")
        XCTAssertEqual(result.networkTypeLabel, "非机房 IP")
        XCTAssertFalse(result.check(.ipNetworkType)?.summary.contains("住宅") == true)
    }

    func testNetworkTypeLabelsUseUnifiedIPSuffixAndNormalizeLegacyPhrases() {
        let settings = MoriSettings()

        // Residential
        let residentialReport = AuditEvaluator.evaluate(settings: settings, snapshot: healthySnapshot())
        XCTAssertEqual(residentialReport.networkTypeLabel, "住宅 IP")
        XCTAssertTrue(residentialReport.check(.ipNetworkType)?.summary.hasPrefix("住宅 IP") == true)

        // Restricted egress overrides networkTypeLabel
        var restricted = healthySnapshot()
        restricted.exit = .known(ExitObservation(ip: "114.114.114.114", country: "CN", timestamp: now))
        restricted.consistency = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "114.114.114.114", country: "CN", timestamp: now)),
            claude: .success(ExitObservation(ip: "114.114.114.114", country: "CN", timestamp: now))
        )
        let restrictedReport = AuditEvaluator.evaluate(settings: settings, snapshot: restricted)
        XCTAssertEqual(restrictedReport.networkTypeLabel, "受限地区 IP")

        // Synthetic fail fallback
        let failReport = AuditReport(
            configFingerprint: "test",
            transport: nil,
            completedAt: now,
            tier: .l2,
            isCompleteL2: false,
            exitIP: nil,
            exitCountry: nil,
            checks: [AuditCheckResult(id: .ipNetworkType, enforcement: .configurable(.warn), status: .fail, summary: "异常", checkedAt: now)],
            l1Decision: .allow,
            l2Decision: .allow
        )
        XCTAssertEqual(failReport.networkTypeLabel, "异常 IP")

        // Pending / empty report
        let pendingReport = AuditReport(
            configFingerprint: "test",
            transport: nil,
            completedAt: now,
            tier: .l2,
            isCompleteL2: false,
            exitIP: nil,
            exitCountry: nil,
            checks: [],
            l1Decision: .wait("待检测"),
            l2Decision: .wait("待检测")
        )
        XCTAssertEqual(pendingReport.networkTypeLabel, "待检测")

        // Legacy phrase normalization
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage("该出口被识别为数据中心机房"), "该出口被识别为机房 IP")
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage("数据中心"), "机房 IP")
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage("非数据中心网络"), "非机房 IP")
        XCTAssertEqual(MoriTextMasker.currentProtectionMessage("住宅宽带"), "住宅 IP")
    }

    func testLocalTimezonePatrolDoesNotCompareAnEarlierBrowserSample() async {
        let base = healthySnapshot()
        var probes = GateAuditRunner.Probes.live()
        probes.hostTimezone = { HostTimezoneObservation(identifier: "Asia/Singapore", offsetMinutes: 480) }
        probes.browserRender = { XCTFail("F3 must only sample the local host"); return .notChecked }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .fpBrowserRender)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let result = await runner.runTargetedChecks([.fpTimezone], settings: settings, baseSnapshot: base)
        XCTAssertEqual(result.report.check(.fpTimezone)?.status, .pass)
        XCTAssertTrue(result.report.l1Decision.mayLaunch)
    }

    func testReputationUsesTheSameClaudeExitAsTheCollectedRoutes() async {
        let newExit = ExitObservation(ip: "1.1.1.1", country: "JP", timestamp: now)
        let base = healthySnapshot()
        var probes = GateAuditRunner.Probes.live()
        probes.consistency = { _ in EgressConsistencyObservation(cloudflare: .success(newExit), claude: .success(newExit)) }
        probes.intelligence = { ip, _, _, _, _ in
            .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip, trustScore: ip == newExit.ip ? 95 : 10))
        }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .ipTrustScore)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let output = await runner.runTargetedChecks([.egressCountry, .ipTrustScore], settings: settings, baseSnapshot: base)
        XCTAssertEqual(output.snapshot.intelligence?.value?.ip, newExit.ip)
        XCTAssertEqual(output.report.check(.ipTrustScore)?.status, .pass)
        XCTAssertTrue(output.report.l1Decision.mayLaunch)
    }

    func testFullRouteSamplingPrecedesSTUNComparisonOnExitChange() async {
        let base = healthySnapshot()
        let newExit = ExitObservation(ip: "1.1.1.1", country: "JP", timestamp: now)
        let routesFinished = CallCounter()
        var probes = GateAuditRunner.Probes.live()
        probes.consistency = { _ in
            try? await Task.sleep(nanoseconds: 30_000_000)
            routesFinished.increment()
            return EgressConsistencyObservation(cloudflare: .success(newExit), claude: .success(newExit))
        }
        probes.stun = { _, _ in
            let observed = routesFinished.value == 0 ? "8.8.8.8" : newExit.ip
            return STUNObservation(mode: .autoTunnel, mappedIPs: [observed], respondedServers: ["stun.example"])
        }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .leakWebRTCUDP)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let checked = await runner.runTargetedChecks([.egressCountry, .leakWebRTCUDP], settings: settings, baseSnapshot: base, forceRefresh: true)
        XCTAssertEqual(checked.report.check(.leakWebRTCUDP)?.status, .pass)
        XCTAssertTrue(checked.report.l1Decision.mayLaunch)
    }

    func testNewlyReturnedSixSecondExitIsFreshForReputationAndFixedChecks() async {
        let start = now
        let replies = CallCounter()
        let base = healthySnapshot()
        var probes = GateAuditRunner.Probes.live()
        probes.consistency = { _ in
            replies.increment()
            let exit = ExitObservation(ip: "1.1.1.1", country: "JP", timestamp: start.addingTimeInterval(6))
            return EgressConsistencyObservation(cloudflare: .success(exit), claude: .success(exit))
        }
        probes.intelligence = { ip, _, _, _, _ in
            .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip, trustScore: 95))
        }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .ipTrustScore)
        let runner = GateAuditRunner(probes: probes, now: { start.addingTimeInterval(Double(replies.value) * 6) })
        let output = await runner.runTargetedChecks([.egressCountry, .ipTrustScore], settings: settings, baseSnapshot: base)
        XCTAssertEqual(output.report.check(.egressCountry)?.status, .pass)
        XCTAssertEqual(output.report.check(.ipTrustScore)?.status, .pass)
        XCTAssertEqual(output.snapshot.intelligence?.value?.ip, "1.1.1.1")
    }

    func testFreshBlockingBrowserComparesWithContemporaneousHostSamples() async {
        let base = healthySnapshot()
        var probes = GateAuditRunner.Probes.live()
        let hosts = CallCounter()
        probes.hostTimezone = { hosts.increment(); return HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) }
        probes.hostLocale = { hosts.increment(); return HostLocaleObservation(systemLanguages: ["ja-JP"]) }
        probes.browserRender = {
            .success(BrowserRenderSnapshot(timeZone: "Asia/Shanghai", offsetMinutes: 480, languages: ["zh-CN"],
                                           platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)",
                                           webglState: "passed", webglRenderer: "Apple", canvasState: "passed"))
        }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .fpBrowserRender)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let checked = await runner.runTargetedChecks([.fpBrowserRender], settings: settings, baseSnapshot: base)
        XCTAssertEqual(hosts.value, 2)
        XCTAssertEqual(checked.report.check(.fpTimezone)?.status, .fail)
        XCTAssertEqual(checked.report.check(.fpLocaleLang)?.status, .fail)
        guard case .trip = checked.report.l1Decision else { return XCTFail("Fresh host and browser evidence must stop protected Claude") }
    }

    func testBlockingReputationBypassesOldCustomProviderDiskCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let endpoint = "https://rep.example/check"
        let base = healthySnapshot()
        let transport = try XCTUnwrap(base.transport)
        let seed = CustomHTTPSReputationProvider(endpointURL: endpoint, apiKey: nil, cacheDirectory: dir,
                                                 now: { self.now.addingTimeInterval(-3600) }) { _, _, _, _ in
            (Data(#"{"fraud_score": 0}"#.utf8), 200)
        }
        let seeded = await seed.lookup(ip: "8.8.8.8", transport: transport)
        XCTAssertEqual(seeded.value?.riskScore, 0)
        let calls = CallCounter()
        var probes = GateAuditRunner.Probes.live()
        probes.intelligence = { ip, path, _, _, ignoreDiskCache in
            let provider = CustomHTTPSReputationProvider(endpointURL: endpoint, apiKey: nil, cacheDirectory: dir,
                                                         ignoreDiskCache: ignoreDiskCache, now: { self.now }) { _, _, _, _ in
                calls.increment()
                return (Data(#"{"fraud_score": 99}"#.utf8), 200)
            }
            return await provider.lookup(ip: ip, transport: path)
        }
        var settings = MoriSettings()
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = endpoint
        settings.auditPolicy.setAction(.block, for: .ipTrustScore)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let result = await runner.runTargetedChecks([.ipTrustScore], settings: settings, baseSnapshot: base)
        XCTAssertEqual(result.report.check(.ipTrustScore)?.status, .fail)
        XCTAssertEqual(calls.value, 1)
        _ = await runner.runTargetedChecks([.ipTrustScore], settings: settings, baseSnapshot: base)
        XCTAssertEqual(calls.value, 1)
    }

    func testMixedConnectionOnlyUsesTunnelForAutomaticUDP() async throws {
        let https = NetworkTransport.systemHTTPS(try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7897)))
        var base = healthySnapshot(transport: https)
        base.udpTransport = .tunnel(["utun0"])
        let calls = CallCounter()
        var probes = GateAuditRunner.Probes.live()
        probes.stun = { path, force in
            XCTAssertEqual(path, .tunnel(["utun0"]))
            XCTAssertFalse(force)
            calls.increment()
            return STUNObservation(mode: .autoTunnel, mappedIPs: ["8.8.8.8"])
        }
        probes.dnsLeak = { path in
            XCTAssertEqual(path, https)
            return .success(DNSLeakObservation(resolvers: []))
        }
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .leakWebRTCUDP)
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        let checked = await runner.runTargetedChecks([.leakDNS, .leakWebRTCUDP], settings: settings, baseSnapshot: base)
        XCTAssertEqual(checked.report.transport, https)
        XCTAssertEqual(checked.report.check(.leakWebRTCUDP)?.status, .pass)
        var plain = checked.snapshot
        plain.udpTransport = https
        let after = await runner.runTargetedChecks([.leakWebRTCUDP], settings: settings, baseSnapshot: plain)
        XCTAssertEqual(after.report.check(.leakWebRTCUDP)?.status, .skip)
        XCTAssertEqual(calls.value, 1)
        await runner.invalidateUDPCache()
        let reconnected = await runner.runTargetedChecks([.leakWebRTCUDP], settings: settings, baseSnapshot: base)
        XCTAssertEqual(reconnected.report.check(.leakWebRTCUDP)?.status, .pass)
        XCTAssertEqual(calls.value, 2)
    }

    func testHTTPSUDPOnlyRunsManuallyAndKeepsResultUntilRetested() async throws {
        let proxy = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7897))
        let path = NetworkTransport.systemHTTPS(proxy)
        let calls = CallCounter()
        var probes = GateAuditRunner.Probes.live()
        probes.stun = { transport, force in
            XCTAssertEqual(transport, path)
            XCTAssertTrue(force)
            calls.increment()
            return STUNObservation(mode: .forcedSystemHTTPS, mappedIPs: [calls.value == 1 ? "1.1.1.1" : "8.8.8.8"])
        }
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = healthySnapshot(transport: path)
        base.stun = nil
        var settings = MoriSettings()
        let id = CheckID.leakWebRTCUDP
        let pending = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: base)
        XCTAssertEqual(pending.report.check(id)?.status, .skip)
        XCTAssertFalse(pending.report.inspectedChecks.contains(id))
        XCTAssertEqual(calls.value, 0)
        settings.auditPolicy.setAction(.block, for: id)
        let untested = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: base)
        XCTAssertEqual(untested.report.check(id)?.status, .skip)
        XCTAssertFalse(untested.report.blockingFailures.contains { $0.id == id })
        let first = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: base, forceSTUN: true)
        XCTAssertEqual(first.report.check(id)?.status, .fail)
        await runner.invalidateCache()
        let retry = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: first.snapshot,
                                                   forceRefresh: true, ignoreLockForRecovery: true)
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(retry.report.check(id)?.status, .fail)
        XCTAssertFalse(retry.report.l2Decision.mayLaunch)
        var temporary = retry.snapshot
        temporary.consistency = nil
        let pendingExit = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: temporary)
        XCTAssertTrue(pendingExit.report.check(id)?.summary.contains("等待确认 Claude 出口") == true)
        temporary = pendingExit.snapshot
        temporary.consistency = base.consistency
        let recovered = AuditEvaluator.evaluate(settings: settings, snapshot: temporary)
        XCTAssertEqual(recovered.check(id)?.status, .fail)
        XCTAssertEqual(recovered.check(id)?.checkedAt, first.report.check(id)?.checkedAt)
        temporary.timedOutChecks.insert(id)
        let timedOut = AuditEvaluator.evaluate(settings: settings, snapshot: temporary)
        XCTAssertEqual(timedOut.check(id)?.status, .unknown)
        XCTAssertNil(timedOut.check(id)?.metadata["mappedIPs"])
        let retested = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: retry.snapshot, forceSTUN: true)
        XCTAssertEqual(retested.report.check(id)?.status, .pass)
        var changed = retested.snapshot
        let other = ExitObservation(ip: "9.9.9.9", country: "JP", timestamp: now)
        changed.consistency = EgressConsistencyObservation(cloudflare: .success(other), claude: .success(other))
        let stale = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: changed)
        XCTAssertEqual(stale.report.check(id)?.status, .skip)
        XCTAssertTrue(stale.report.check(id)?.detail.contains("UDP 出口与 Claude 出口一致") == true)
        var restored = stale.snapshot
        restored.consistency = base.consistency
        let returned = await runner.runTargetedChecks([id], settings: settings, baseSnapshot: restored)
        XCTAssertEqual(returned.report.check(id)?.status, .skip)
        XCTAssertEqual(returned.snapshot.lastManualUDPTest?.result.checkedAt, retested.report.check(id)?.checkedAt)
        XCTAssertEqual(calls.value, 2)
    }

    func testFullAuditRunsEveryProbeWithWarningActionsAndMissingDataNeverPasses() async throws {
        let calls = Dictionary(uniqueKeysWithValues: [
            "consistency", "ecosystem", "intelligence", "dnsLeak", "stun", "ipv6",
            "nicDNS", "timezone", "locale", "device", "browser", "cli",
        ].map { ($0, CallCounter()) })

        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                calls["consistency"]?.increment()
                return EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in
                calls["ecosystem"]?.increment()
                return EcosystemObservation(endpoints: [
                    EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)
                ], serviceIndicator: "none")
            },
            intelligence: { _, _, _, _ in calls["intelligence"]?.increment(); return .failure("暂不可用") },
            dnsLeak: { _ in calls["dnsLeak"]?.increment(); return .failure("暂不可用") },
            stun: { _, _ in calls["stun"]?.increment(); return STUNObservation(mode: .autoTunnel) },
            ipv6: {
                calls["ipv6"]?.increment()
                return HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)])
            },
            nicDNS: { calls["nicDNS"]?.increment(); return HostNICDNSObservation() },
            hostTimezone: { calls["timezone"]?.increment(); return HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { calls["locale"]?.increment(); return HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: { calls["device"]?.increment(); return HostDeviceObservation(vmPresent: false) },
            browserRender: { calls["browser"]?.increment(); return .failure("暂不可用") },
            cliEnv: { _, _, _ in calls["cli"]?.increment(); return HostCLIEnvObservation() }
        )

        var settings = MoriSettings()
        for id in CheckID.configurableChecks { settings.auditPolicy.setAction(.warn, for: id) }

        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = AuditObservationSnapshot()
        base.configFingerprint = settings.configFingerprint()
        base.local = .healthy(interface: "utun4")
        base.transport = .tunnel(["utun4"])
        base.exit = .known(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now))
        base.processes = .healthy(count: 0)

        let report = await runner.runFullL2(settings: settings, baseSnapshot: base)
        for (probe, counter) in calls {
            XCTAssertEqual(counter.value, 1, probe)
        }
        XCTAssertEqual(report.checks.map(\.id), CheckID.allCases)
        XCTAssertFalse(report.checks.contains { $0.status == .skip })
        XCTAssertTrue(report.configurableChecks.allSatisfy { $0.enforcement == .configurable(.warn) })

        // Missing fields in custom reputation & zero STUN candidates & empty DNS resolvers NEVER pass.
        var partialSettings = MoriSettings()
        partialSettings.auditPolicy.providerKind = .customHTTPS
        partialSettings.auditPolicy.customReputationURL = "https://rep.example/check"
        var snap = healthySnapshot()
        snap.intelligence = .success(CustomHTTPSReputationProvider.normalizePayload(["fraud_score": 5], ip: "8.8.8.8"))
        snap.stun = STUNObservation(mode: .autoTunnel, mappedIPs: [], respondedServers: [])
        snap.dnsLeak = .success(DNSLeakObservation(resolvers: []))
        let honest = AuditEvaluator.evaluate(settings: partialSettings, snapshot: snap)
        XCTAssertEqual(honest.check(.ipRiskFlags)?.status, .unknown)
        XCTAssertNotEqual(honest.check(.ipRiskFlags)?.status, .pass)
        XCTAssertEqual(honest.check(.leakWebRTCUDP)?.status, .warn)
        XCTAssertNotEqual(honest.check(.leakWebRTCUDP)?.status, .pass)
        XCTAssertEqual(honest.check(.leakDNS)?.status, .warn)
        XCTAssertNotEqual(honest.check(.leakDNS)?.status, .pass)
    }

    // MARK: - AC-05: Cold-Start Tiering & Bound Cache Invalidation

    func testAC05_ColdStartRunsOnlyLocalAndBoundCacheInvalidatesOnChanges() async {
        let intelCalls = CallCounter()
        let dnsCalls = CallCounter()
        let stunCalls = CallCounter()
        let browserCalls = CallCounter()
        let nicCalls = CallCounter()

        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in EcosystemObservation(endpoints: [EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)], serviceIndicator: "none") },
            intelligence: { ip, _, _, _ in
                intelCalls.increment()
                return .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                                                   countryCode: "JP", trustScore: 95, isResidential: true, isDatacenter: false,
                                                   isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false))
            },
            dnsLeak: { _ in
                dnsCalls.increment()
                return .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "US")]))
            },
            stun: { _, _ in
                stunCalls.increment()
                return STUNObservation(mode: .autoTunnel, mappedIPs: ["8.8.8.8"], respondedServers: ["stun.cloudflare.com:3478"])
            },
            ipv6: { HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)]) },
            nicDNS: {
                nicCalls.increment()
                return HostNICDNSObservation(services: [
                    RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])
                ])
            },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: { HostDeviceObservation(vmPresent: false) },
            browserRender: {
                browserCalls.increment()
                return .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                                                      platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)",
                                                      webglState: "passed", webglRenderer: "Apple GPU", canvasState: "passed"))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation() }
        )

        var settings = MoriSettings()
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = AuditObservationSnapshot()
        base.configFingerprint = settings.configFingerprint()
        base.local = .healthy(interface: "utun4")
        base.transport = .tunnel(["utun4"])
        base.exit = .known(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now))
        base.processes = .healthy(count: 0)

        // 1. Cold start: local runs, heavy probes MUST stay at 0
        let cold = await runner.runColdStartLocal(settings: settings, baseSnapshot: base)
        XCTAssertFalse(cold.isCompleteL2)
        XCTAssertEqual(nicCalls.value, 1)
        XCTAssertEqual(intelCalls.value, 0)
        XCTAssertEqual(dnsCalls.value, 0)
        XCTAssertEqual(stunCalls.value, 0)
        XCTAssertEqual(browserCalls.value, 0)

        // 2. First full L2 executes heavy probes once
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 1)
        XCTAssertEqual(dnsCalls.value, 1)
        XCTAssertEqual(stunCalls.value, 1)
        XCTAssertEqual(browserCalls.value, 1)

        // 3. Repeat with identical (fingerprint, transport, exitIP) hits cache (count stays 1)
        let cached = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 1)
        XCTAssertEqual(dnsCalls.value, 1)
        XCTAssertEqual(stunCalls.value, 1)
        XCTAssertEqual(browserCalls.value, 1)
        XCTAssertTrue(cached.check(.ipTrustScore)?.fromCache == true)

        // 4. Policy change updates configFingerprint -> invalidates cache
        settings.auditPolicy.setAction(.warn, for: .leakNICDNS)
        base.configFingerprint = settings.configFingerprint()
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 2)

        // 5. Exit IP change -> invalidates cache
        base.exit = .known(ExitObservation(ip: "1.1.1.1", country: "JP", timestamp: now))
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 3)

        // 6. Transport change -> invalidates cache
        base.transport = .tunnel(["utun9"])
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 4)

        // 7. Explicit wake invalidation -> invalidates cache
        await runner.invalidateCache()
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 5)
    }

    // MARK: - AC-06: Multi-Target Egress Consistency

    func testAC06_MultiTargetConsistencyRules() {
        var settings = MoriSettings() // JP

        // 1.1.1.1=JP but claude.ai=CN -> fail & block L2
        var snapCN = healthySnapshot()
        snapCN.consistency = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now)),
            claude: .success(ExitObservation(ip: "223.5.5.5", country: "CN", timestamp: now)),
            domesticIP: "114.114.114.114"
        )
        let reportCN = AuditEvaluator.evaluate(settings: settings, snapshot: snapCN)
        XCTAssertEqual(reportCN.check(.egressConsistency)?.status, .fail)
        XCTAssertEqual(reportCN.domesticIP, "114.114.114.114")
        XCTAssertFalse(reportCN.l2Decision.mayLaunch)

        // 1.1.1.1=JP but claude.ai=US -> fail & block L2
        var snapUS = healthySnapshot()
        snapUS.consistency = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now)),
            claude: .success(ExitObservation(ip: "9.9.9.9", country: "US", timestamp: now))
        )
        let reportUS = AuditEvaluator.evaluate(settings: settings, snapshot: snapUS)
        XCTAssertEqual(reportUS.check(.egressConsistency)?.status, .fail)
        XCTAssertFalse(reportUS.l2Decision.mayLaunch)

        // Both JP, different IPs -> objective failure, warning policy allows launch and blocking policy trips
        var snapDiffIP = healthySnapshot()
        snapDiffIP.consistency = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now)),
            claude: .success(ExitObservation(ip: "1.1.1.1", country: "JP", timestamp: now))
        )
        let warnReport = AuditEvaluator.evaluate(settings: settings, snapshot: snapDiffIP)
        XCTAssertEqual(warnReport.check(.egressConsistency)?.status, .fail)
        XCTAssertTrue(warnReport.l2Decision.mayLaunch)

        settings.auditPolicy.setAction(.block, for: .egressConsistency)
        let strictReport = AuditEvaluator.evaluate(settings: settings, snapshot: snapDiffIP)
        XCTAssertEqual(strictReport.check(.egressConsistency)?.status, .fail)
        XCTAssertFalse(strictReport.l2Decision.mayLaunch)
    }

    // MARK: - Review Fix Regressions (H3, M5.2, M5.3, M6)

    func testRunnerInvalidationDuringInFlightRunPreventsStaleCacheAndFailedProbesNotCached() async {
        let ecoCalls = CallCounter()
        let stunCalls = CallCounter()
        let intelCalls = CallCounter()

        actor ProbeGate {
            private var startedContinuation: CheckedContinuation<Void, Never>?
            private var releaseContinuation: CheckedContinuation<Void, Never>?
            private var isStarted = false
            private var isReleased = false

            func signalStartedAndWaitRelease() async {
                isStarted = true
                startedContinuation?.resume()
                startedContinuation = nil
                if !isReleased {
                    await withCheckedContinuation { releaseContinuation = $0 }
                }
            }

            func waitUntilStarted() async {
                if !isStarted {
                    await withCheckedContinuation { startedContinuation = $0 }
                }
            }

            func release() {
                isReleased = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }
        }

        let gate = ProbeGate()
        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in
                ecoCalls.increment()
                // Unreachable ecosystem must NOT be cached across runs!
                return EcosystemObservation(endpoints: [
                    EcosystemEndpointProbe(host: "claude.ai", httpStatus: nil, milliseconds: 0, reachable: false, error: "timeout")
                ])
            },
            intelligence: { ip, _, _, _ in
                intelCalls.increment()
                if intelCalls.value == 1 {
                    await gate.signalStartedAndWaitRelease()
                }
                return .success(IPIntelligenceData(
                    providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                    countryCode: "JP", trustScore: 95, isResidential: true, isDatacenter: false,
                    isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
                ))
            },
            dnsLeak: { _ in .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "US")])) },
            stun: { _, _ in
                stunCalls.increment()
                // Error-bearing STUN observation must NOT be cached!
                return STUNObservation(mode: .autoTunnel, error: "transient socket error")
            },
            ipv6: { HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)]) },
            nicDNS: {
                HostNICDNSObservation(services: [
                    RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])
                ])
            },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: { HostDeviceObservation(vmPresent: false) },
            browserRender: {
                .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                                              platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)",
                                              webglState: "passed", webglRenderer: "Apple GPU", canvasState: "passed"))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation() }
        )

        let settings = MoriSettings()
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = AuditObservationSnapshot()
        base.configFingerprint = settings.configFingerprint()
        base.local = .healthy(interface: "utun4")
        base.transport = .tunnel(["utun4"])
        base.exit = .known(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now))
        base.processes = .healthy(count: 0)

        // Start in-flight L2 audit, invalidate mid-flight, then allow in-flight probe to finish.
        let inFlight = Task { await runner.runFullL2(settings: settings, baseSnapshot: base) }
        await gate.waitUntilStarted()
        await runner.invalidateCache()
        await gate.release()
        _ = await inFlight.value

        XCTAssertEqual(intelCalls.value, 1)
        XCTAssertEqual(ecoCalls.value, 1)
        XCTAssertEqual(stunCalls.value, 1)

        // Next run must re-fetch intelligence (stale in-flight result was not persisted after invalidateCache).
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 2)
        XCTAssertEqual(ecoCalls.value, 2)
        XCTAssertEqual(stunCalls.value, 2)

        // Third run reuses cached intelligence, but still retries failed ecosystem & error-bearing STUN!
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(intelCalls.value, 2)
        XCTAssertEqual(ecoCalls.value, 3)
        XCTAssertEqual(stunCalls.value, 3)
    }

    func testNICDNSAllDisabledReturnsUnknownStrictEmptyReturnsFailAndLocaleReportsExactZHSource() {
        var settings = MoriSettings()

        // All disabled NICs -> .unknown (never .pass with 0 active NICs)
        var snapDisabled = healthySnapshot()
        snapDisabled.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .disabled, staticDNS: [])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapDisabled).check(.leakNICDNS)?.status, .unknown)

        // Unconfirmed automatic DNS fails under either policy.
        var snapEmptyDNS = healthySnapshot()
        snapEmptyDNS.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: [], scopedLiveDNS: [])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapEmptyDNS).check(.leakNICDNS)?.status, .fail)
        settings.auditPolicy.setAction(.warn, for: .leakNICDNS)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapEmptyDNS).check(.leakNICDNS)?.status, .fail)

        // Desktop en-US + system zh-Hans-CN must report system zh-Hans-CN, NOT falsely name en-US!
        var snapLocale = healthySnapshot()
        snapLocale.hostLocale = HostLocaleObservation(appleLocale: "en_US", systemLanguages: ["zh-Hans-CN"], desktopLanguages: ["en-US"])
        let localeResult = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapLocale).check(.fpLocaleLang)!
        XCTAssertEqual(localeResult.status, .fail)
        XCTAssertTrue(localeResult.summary.contains("zh-Hans-CN"))
        XCTAssertFalse(localeResult.summary.contains("en-US"))
    }

    func testAuditSecretStoreRejectsNonHTTPSURLs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AuditSecretStore(directory: dir)
        XCTAssertThrowsError(try store.saveKey("sk-secret", for: "http://insecure.example/check"))
        XCTAssertThrowsError(try store.saveKey("sk-secret", for: "https://user:pass@example.com/check"))
        XCTAssertNoThrow(try store.saveKey("sk-secret", for: "https://secure.example/check"))
    }

    // MARK: - CR Fix Regressions (M2, M3, M5, L1-L4, allowedNICDNS)

    func testL2DeadlineMarksTimedOutProbesUnknownWithoutReusingStaleBaseSnapshot() async {
        let slowProbeCancelled = CallCounter()
        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                do {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                } catch {
                    slowProbeCancelled.increment()
                }
                return EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in
                EcosystemObservation(endpoints: [
                    EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)
                ], serviceIndicator: "none")
            },
            intelligence: { ip, _, _, _ in
                .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                                            countryCode: "JP", trustScore: 95, isResidential: true, isDatacenter: false,
                                            isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false))
            },
            dnsLeak: { _ in .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "US")])) },
            stun: { _, _ in STUNObservation(mode: .autoTunnel, mappedIPs: ["8.8.8.8"], respondedServers: ["stun.cloudflare.com:3478"]) },
            ipv6: { HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)]) },
            nicDNS: {
                await Command.runCancellable { isCancelled in
                    _ = Command.run("/bin/sleep", ["5"], timeout: 5, isCancelled: isCancelled)
                    return HostNICDNSObservation(services: [
                        RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])
                    ])
                }
            },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: { HostDeviceObservation(vmPresent: false) },
            browserRender: {
                .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                                              platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)",
                                              webglState: "passed", webglRenderer: "Apple GPU", canvasState: "passed"))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation() }
        )

        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .leakNICDNS)
        let runner = GateAuditRunner(probes: probes, totalTimeoutSeconds: 0.15, now: { self.now })

        // Pre-populate stale passing observations in baseSnapshot; timed-out probes must NOT reuse them!
        var base = healthySnapshot()
        base.configFingerprint = settings.configFingerprint()

        let started = ContinuousClock.now
        let report = await runner.runFullL2(settings: settings, baseSnapshot: base)
        let elapsed = started.duration(to: ContinuousClock.now)
        let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18

        XCTAssertLessThan(elapsedSeconds, 1.5, "Cancellable host probe & deadline must terminate promptly instead of waiting 5s")
        XCTAssertEqual(slowProbeCancelled.value, 1)
        XCTAssertEqual(report.check(.egressConsistency)?.status, .unknown)
        XCTAssertEqual(report.check(.egressConsistency)?.metadata["timedOut"], "true")
        XCTAssertEqual(report.check(.leakNICDNS)?.status, .unknown)
        XCTAssertEqual(report.check(.leakNICDNS)?.metadata["timedOut"], "true")
        XCTAssertFalse(report.l2Decision.mayLaunch)
    }

    func testHostDeviceInspectionFailureReportsUnknownAndIsNotCached() async {
        let failed = HostEnvironmentInspector.inspectHostDeviceInternal(
            fontDirectories: [],
            readVMPresent: { false },
            runCommand: { _, _, _ in CommandResult(status: -1, output: "") }
        )
        XCTAssertNotNil(failed.inspectionError)

        var snap = healthySnapshot()
        snap.hostDevice = failed
        let evalFailed = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snap)
        XCTAssertEqual(evalFailed.check(.fpHostDevice)?.status, .unknown)

        var snapNilVM = healthySnapshot()
        snapNilVM.hostDevice = HostDeviceObservation(vmPresent: nil, gpuModel: "Apple M3", resolution: "2560x1600")
        XCTAssertEqual(AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapNilVM).check(.fpHostDevice)?.status, .unknown)

        let devCalls = CallCounter()
        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in EcosystemObservation(endpoints: [EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)], serviceIndicator: "none") },
            intelligence: { ip, _, _, _ in
                .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                                            countryCode: "JP", trustScore: 95, isResidential: true, isDatacenter: false,
                                            isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false))
            },
            dnsLeak: { _ in .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "US")])) },
            stun: { _, _ in STUNObservation(mode: .autoTunnel, mappedIPs: ["8.8.8.8"], respondedServers: ["stun.cloudflare.com:3478"]) },
            ipv6: { HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)]) },
            nicDNS: { HostNICDNSObservation(services: [RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])]) },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: {
                devCalls.increment()
                if devCalls.value == 1 {
                    return HostDeviceObservation(vmPresent: false, inspectionError: "system_profiler 超时")
                }
                return HostDeviceObservation(vmPresent: false, gpuModel: "Apple M3", resolution: "2560x1600")
            },
            browserRender: {
                .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                                              platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)",
                                              webglState: "passed", webglRenderer: "Apple GPU", canvasState: "passed"))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation() }
        )
        let settings = MoriSettings()
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = healthySnapshot()
        base.configFingerprint = settings.configFingerprint()

        let first = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(first.check(.fpHostDevice)?.status, .unknown)
        XCTAssertEqual(devCalls.value, 1)

        // Failed hostDevice observation must NOT be cached -> second run re-probes and succeeds.
        let second = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(second.check(.fpHostDevice)?.status, .pass)
        XCTAssertEqual(devCalls.value, 2)

        // Third run uses cached valid observation.
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(devCalls.value, 2)
    }

    func testTimezoneAliasesMultiZoneCountriesCNBrowserMessageAndEcosystemLocaleEdgeCases() {
        // 1. IANA alias Europe/Kiev == Europe/Kyiv must pass without false mismatch fail.
        var settingsUA = MoriSettings()
        settingsUA.country = "UA"
        var snapAlias = healthySnapshot(country: "UA")
        let kyivOffset = TimeZone(identifier: "Europe/Kyiv")!.secondsFromGMT(for: now) / 60
        snapAlias.intelligence = .success(IPIntelligenceData(
            providerName: "Net.Coffee", providerKind: .netCoffee, ip: "8.8.8.8",
            countryCode: "UA", timezone: "Europe/Kyiv", trustScore: 90,
            isResidential: true, isDatacenter: false, isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
        ))
        snapAlias.hostTimezone = HostTimezoneObservation(identifier: "Europe/Kiev", offsetMinutes: kyivOffset)
        snapAlias.browserRender = .success(BrowserRenderSnapshot(
            timeZone: "Europe/Kyiv", offsetMinutes: kyivOffset, languages: ["uk-UA"],
            platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)"
        ))
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settingsUA, snapshot: snapAlias).check(.fpTimezone)?.status, .pass)

        // 2. Browser CN timezone with non-CN host timezone must cite browser timezone in summary.
        var snapCNBrowser = healthySnapshot()
        snapCNBrowser.browserRender = .success(BrowserRenderSnapshot(
            timeZone: "Asia/Shanghai", offsetMinutes: 480, languages: ["ja-JP"],
            platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)"
        ))
        let cnTZ = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapCNBrowser).check(.fpTimezone)!
        XCTAssertEqual(cnTZ.status, .fail)
        XCTAssertTrue(cnTZ.summary.contains("Asia/Shanghai"))
        XCTAssertFalse(cnTZ.summary.contains("Asia/Tokyo"))

        // 3. Multi-timezone country (US) without provider timezone accepts US Eastern without false warn.
        var settingsUS = MoriSettings()
        settingsUS.country = "US"
        var snapUSEast = healthySnapshot(country: "US")
        let nyOffset = TimeZone(identifier: "America/New_York")!.secondsFromGMT(for: now) / 60
        snapUSEast.intelligence = nil
        snapUSEast.hostTimezone = HostTimezoneObservation(identifier: "America/New_York", offsetMinutes: nyOffset)
        snapUSEast.browserRender = .success(BrowserRenderSnapshot(
            timeZone: "America/New_York", offsetMinutes: nyOffset, languages: ["en-US"],
            platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)"
        ))
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settingsUS, snapshot: snapUSEast).check(.fpTimezone)?.status, .pass)

        // 4. Ecosystem status.json fetch failure must return warn instead of pass.
        var snapEcoErr = healthySnapshot()
        snapEcoErr.ecosystem = EcosystemObservation(
            endpoints: [
                EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 80, reachable: true),
                EcosystemEndpointProbe(host: "api.anthropic.com", httpStatus: 401, milliseconds: 90, reachable: true),
            ],
            serviceIndicator: nil,
            serviceError: "status.json 请求超时"
        )
        XCTAssertEqual(AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapEcoErr).check(.egressEcosystem)?.status, .warn)

        // 5. Country missing from language table (e.g. KZ) must return unknown instead of false pass.
        var settingsKZ = MoriSettings()
        settingsKZ.country = "KZ"
        var snapKZ = healthySnapshot(country: "KZ")
        snapKZ.intelligence = nil
        snapKZ.hostLocale = HostLocaleObservation(appleLocale: "en_US", systemLanguages: ["en-US"], desktopLanguages: [])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settingsKZ, snapshot: snapKZ).check(.fpLocaleLang)?.status, .unknown)

        // 6. CustomHTTPS & NetCoffee separate trustScore vs riskScore, including restricted regions.
        var customSettings = MoriSettings()
        customSettings.auditPolicy.providerKind = .customHTTPS
        customSettings.auditPolicy.customReputationURL = "https://rep.example/check"
        var snapCustom = healthySnapshot(ip: "223.5.5.5", country: "CN")
        snapCustom.intelligence = .success(IPIntelligenceData(
            providerName: "自定义 HTTPS 信誉源", providerKind: .customHTTPS, ip: "223.5.5.5",
            countryCode: "CN", riskScore: 15, isVPN: false, isProxy: false, isTor: false, blacklistCount: 0
        ))
        let customRestricted = AuditEvaluator.evaluate(settings: customSettings, snapshot: snapCustom)
        XCTAssertNil(customRestricted.trustScore)
        XCTAssertEqual(customRestricted.riskScore, 100)

        // 7. Allow-list entries cannot bypass private, public IPv6 or mainland DNS detection.
        var strictDNS = MoriSettings()
        strictDNS.auditPolicy.allowedNICDNS = ["10.0.0.53", "2606:4700:4700::1111", "223.5.5.5"]
        var snapAllowed = healthySnapshot()
        snapAllowed.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: ["10.0.0.53", "2606:4700:4700::1111"])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: strictDNS, snapshot: snapAllowed).check(.leakNICDNS)?.status, .fail)

        var snapCNAllowed = healthySnapshot()
        snapCNAllowed.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: ["223.5.5.5"])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: strictDNS, snapshot: snapCNAllowed).check(.leakNICDNS)?.status, .fail)

        // 8. SystemHTTPS timed-out WebRTC/STUN probe must become .unknown (and block L2 when set to .block), never .warn.
        var stunBlockSettings = MoriSettings()
        stunBlockSettings.auditPolicy.setAction(.block, for: .leakWebRTCUDP)
        let proxyTransport = NetworkTransport.systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: 7890)!)
        var snapTimedOutSTUN = healthySnapshot(transport: proxyTransport)
        snapTimedOutSTUN.stun = nil
        snapTimedOutSTUN.timedOutChecks = [.leakWebRTCUDP]
        let timedOutSTUNReport = AuditEvaluator.evaluate(settings: stunBlockSettings, snapshot: snapTimedOutSTUN)
        XCTAssertEqual(timedOutSTUNReport.check(.leakWebRTCUDP)?.status, .unknown)
        XCTAssertEqual(timedOutSTUNReport.check(.leakWebRTCUDP)?.metadata["timedOut"], "true")
        XCTAssertFalse(timedOutSTUNReport.l2Decision.mayLaunch)

        // 9. A confirmed font match remains a failure even if another hardware probe timed out.
        var hostBlockSettings = MoriSettings()
        hostBlockSettings.auditPolicy.setAction(.block, for: .fpHostDevice)
        var snapFontAndErr = healthySnapshot()
        snapFontAndErr.hostDevice = HostDeviceObservation(
            matchedChineseFonts: ["msyh.ttf"], vmPresent: false, inspectionError: "system_profiler 超时"
        )
        let fontAndErrReport = AuditEvaluator.evaluate(settings: hostBlockSettings, snapshot: snapFontAndErr)
        XCTAssertEqual(fontAndErrReport.check(.fpHostDevice)?.status, .fail)
        XCTAssertFalse(fontAndErrReport.l2Decision.mayLaunch)
    }

    func testEcosystemStatusErrorIsNotCachedAcrossRuns() async {
        let ecoCalls = CallCounter()
        let probes = GateAuditRunner.Probes(
            consistency: { _ in
                EgressConsistencyObservation(
                    cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now)),
                    claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: self.now))
                )
            },
            ecosystem: { _ in
                ecoCalls.increment()
                if ecoCalls.value == 1 {
                    return EcosystemObservation(
                        endpoints: [EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)],
                        serviceIndicator: nil,
                        serviceError: "status.json timeout"
                    )
                }
                return EcosystemObservation(
                    endpoints: [EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 50, reachable: true)],
                    serviceIndicator: "none"
                )
            },
            intelligence: { ip, _, _, _ in
                .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                                            countryCode: "JP", trustScore: 95, isResidential: true, isDatacenter: false,
                                            isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false))
            },
            dnsLeak: { _ in .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "US")])) },
            stun: { _, _ in STUNObservation(mode: .autoTunnel, mappedIPs: ["8.8.8.8"], respondedServers: ["stun.cloudflare.com:3478"]) },
            ipv6: { HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", ipv6Enabled: false, active: true)]) },
            nicDNS: { HostNICDNSObservation(services: [RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1, state: .active, staticDNS: ["1.1.1.1"])]) },
            hostTimezone: { HostTimezoneObservation(identifier: "Asia/Tokyo", offsetMinutes: 540) },
            hostLocale: { HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"]) },
            hostDevice: { HostDeviceObservation(vmPresent: false) },
            browserRender: {
                .success(BrowserRenderSnapshot(timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                                              platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh)",
                                              webglState: "passed", webglRenderer: "Apple GPU", canvasState: "passed"))
            },
            cliEnv: { _, _, _ in HostCLIEnvObservation() }
        )

        let settings = MoriSettings()
        let runner = GateAuditRunner(probes: probes, now: { self.now })
        var base = healthySnapshot()
        base.configFingerprint = settings.configFingerprint()

        let first = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(first.check(.egressEcosystem)?.status, .warn)
        XCTAssertEqual(ecoCalls.value, 1)

        // Transient status.json error must not be cached -> second run retries and passes.
        let second = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(second.check(.egressEcosystem)?.status, .pass)
        XCTAssertEqual(ecoCalls.value, 2)

        // Third run reuses the healthy cached ecosystem observation.
        _ = await runner.runFullL2(settings: settings, baseSnapshot: base)
        XCTAssertEqual(ecoCalls.value, 2)
    }

    func testGateStatePermitPrefersSavingErrorWhenWriterUnavailable() {
        let settings = MoriSettings()

        var storageErrorSnap = healthySnapshot()
        storageErrorSnap.statePermit = AuditStatePermitObservation(
            hasWriter: false,
            savingError: "无法保存保护状态，请检查磁盘空间和目录权限后重试。"
        )
        let storageErrorResult = AuditEvaluator.evaluate(settings: settings, snapshot: storageErrorSnap)
            .check(.gateStatePermit)
        XCTAssertEqual(storageErrorResult?.status, .fail)
        XCTAssertEqual(storageErrorResult?.summary, "无法保存保护状态，请检查磁盘空间和目录权限后重试。")

        var anotherWindowSnap = healthySnapshot()
        anotherWindowSnap.statePermit = AuditStatePermitObservation(hasWriter: false, savingError: nil)
        let anotherWindowResult = AuditEvaluator.evaluate(settings: settings, snapshot: anotherWindowSnap)
            .check(.gateStatePermit)
        XCTAssertEqual(anotherWindowResult?.status, .fail)
        XCTAssertEqual(anotherWindowResult?.summary, "无法保存保护状态，请使用已打开的 Mori 窗口。")

        var emptyErrorSnap = healthySnapshot()
        emptyErrorSnap.statePermit = AuditStatePermitObservation(hasWriter: false, savingError: "")
        let emptyErrorResult = AuditEvaluator.evaluate(settings: settings, snapshot: emptyErrorSnap)
            .check(.gateStatePermit)
        XCTAssertEqual(emptyErrorResult?.status, .fail)
        XCTAssertEqual(emptyErrorResult?.summary, "无法保存保护状态，请使用已打开的 Mori 窗口。")
    }
}
