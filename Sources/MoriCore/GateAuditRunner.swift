import Foundation

/// L2 unified audit orchestrator with bounded TTL cache keyed by `(configFingerprint, transport, exitIP)`.
/// Supports:
/// - Cold-start tiered local-only execution (zero external heavy probes)
/// - Full L2 concurrent execution with 18s overall budget and cooperative cancellation
/// - Automatic cache invalidation on fingerprint, transport, exitIP change or `invalidateCache()`
public actor GateAuditRunner {
    public struct RunOutput: Equatable, Sendable {
        public let report: AuditReport
        public let snapshot: AuditObservationSnapshot
        public let cachedSampleDates: [CheckID: Date]

        public init(report: AuditReport, snapshot: AuditObservationSnapshot, cachedSampleDates: [CheckID: Date] = [:]) {
            self.report = report
            self.snapshot = snapshot
            self.cachedSampleDates = cachedSampleDates
        }
    }

    public struct Probes: Sendable {
        public var consistency: @Sendable (NetworkTransport) async -> EgressConsistencyObservation
        public var ecosystem: @Sendable (NetworkTransport) async -> EcosystemObservation
        public var intelligence: @Sendable (String, NetworkTransport, AuditPolicyConfig, String?, Bool) async -> ProbeOutcome<IPIntelligenceData>
        public var dnsLeak: @Sendable (NetworkTransport) async -> ProbeOutcome<DNSLeakObservation>
        public var stun: @Sendable (NetworkTransport?, Bool) async -> STUNObservation
        public var ipv6: @Sendable () async -> HostIPv6Observation
        public var nicDNS: @Sendable () async -> HostNICDNSObservation
        public var hostTimezone: @Sendable () async -> HostTimezoneObservation
        public var hostLocale: @Sendable () async -> HostLocaleObservation
        public var hostDevice: @Sendable () async -> HostDeviceObservation
        public var browserRender: @Sendable () async -> ProbeOutcome<BrowserRenderSnapshot>
        public var cliEnv: @Sendable (MoriSettings, ClaudeInstallations?, [String: String]) async -> HostCLIEnvObservation

        public static func live(secretDirectory: URL = MoriIdentity.dataDirectory,
                                browserRender: @escaping @Sendable () async -> ProbeOutcome<BrowserRenderSnapshot> = { .notChecked }) -> Probes {
            Probes(
                consistency: { transport in
                    await EgressConsistencyInspector(transport: transport).inspectConsistency()
                },
                ecosystem: { transport in
                    await EgressConsistencyInspector(transport: transport).inspectEcosystem()
                },
                intelligence: { ip, transport, policy, apiKey, ignoreDiskCache in
                    let baseOutcome: ProbeOutcome<IPIntelligenceData>
                    switch policy.providerKind {
                    case .netCoffee:
                        baseOutcome = await NetCoffeeProvider().lookup(ip: ip, transport: transport)
                    case .customHTTPS:
                        let provider = CustomHTTPSReputationProvider(
                            endpointURL: policy.customReputationURL,
                            apiKey: apiKey,
                            cacheDays: policy.customReputationCacheDays,
                            cacheDirectory: secretDirectory,
                            ignoreDiskCache: ignoreDiskCache
                        )
                        baseOutcome = await provider.lookup(ip: ip, transport: transport)
                    case .localIP2Proxy:
                        let reader = IP2ProxyBinaryReader(databasePath: policy.ip2ProxyDatabasePath)
                        baseOutcome = await reader.lookup(ip: ip, transport: transport)
                    case .disabled:
                        return .notChecked
                    }
                    if policy.enableASNFallback, case .success(let base) = baseOutcome {
                        let enriched = await ASNFallbackInspector().enrich(base, ip: ip, transport: transport)
                        return .success(enriched)
                    }
                    return baseOutcome
                },
                dnsLeak: { transport in
                    await DNSLeakProbe(transport: transport).inspect()
                },
                stun: { transport, force in
                    // A full check can spend several seconds sampling Claude before UDP runs.
                    // Reconfirm the UDP route before an automatic send, including mixed mode.
                    if !force, case .tunnel = transport {
                        let current = await LocalInspector.currentConnection()
                        guard current.udpTransport == transport, !Task.isCancelled else {
                            return STUNObservation(mode: .skippedNoTransport, error: "隧道路由已变化，未发送 UDP 请求")
                        }
                    }
                    return await STUNProbe.inspect(transport: transport, force: force)
                },
                ipv6: {
                    await Command.runCancellable { isCancelled in
                        HostEnvironmentInspector.inspectIPv6(isCancelled: isCancelled)
                    }
                },
                nicDNS: {
                    await Command.runCancellable { isCancelled in
                        HostEnvironmentInspector.inspectNICDNS(isCancelled: isCancelled)
                    }
                },
                hostTimezone: {
                    HostEnvironmentInspector.inspectTimezone()
                },
                hostLocale: {
                    await Command.runCancellable { isCancelled in
                        HostEnvironmentInspector.inspectLocale(isCancelled: isCancelled)
                    }
                },
                hostDevice: {
                    await Command.runCancellable { isCancelled in
                        HostEnvironmentInspector.inspectHostDevice(isCancelled: isCancelled)
                    }
                },
                browserRender: browserRender,
                cliEnv: { settings, installs, env in
                    await Command.runCancellable { isCancelled in
                        guard !isCancelled() else { return HostCLIEnvObservation() }
                        return HostEnvironmentInspector.inspectCLIEnv(settings: settings, installations: installs, environment: env)
                    }
                }
            )
        }

        public init(consistency: @escaping @Sendable (NetworkTransport) async -> EgressConsistencyObservation,
                    ecosystem: @escaping @Sendable (NetworkTransport) async -> EcosystemObservation,
                    intelligence: @escaping @Sendable (String, NetworkTransport, AuditPolicyConfig, String?, Bool) async -> ProbeOutcome<IPIntelligenceData>,
                    dnsLeak: @escaping @Sendable (NetworkTransport) async -> ProbeOutcome<DNSLeakObservation>,
                    stun: @escaping @Sendable (NetworkTransport?, Bool) async -> STUNObservation,
                    ipv6: @escaping @Sendable () async -> HostIPv6Observation,
                    nicDNS: @escaping @Sendable () async -> HostNICDNSObservation,
                    hostTimezone: @escaping @Sendable () async -> HostTimezoneObservation,
                    hostLocale: @escaping @Sendable () async -> HostLocaleObservation,
                    hostDevice: @escaping @Sendable () async -> HostDeviceObservation,
                    browserRender: @escaping @Sendable () async -> ProbeOutcome<BrowserRenderSnapshot>,
                    cliEnv: @escaping @Sendable (MoriSettings, ClaudeInstallations?, [String: String]) async -> HostCLIEnvObservation) {
            self.consistency = consistency
            self.ecosystem = ecosystem
            self.intelligence = intelligence
            self.dnsLeak = dnsLeak
            self.stun = stun
            self.ipv6 = ipv6
            self.nicDNS = nicDNS
            self.hostTimezone = hostTimezone
            self.hostLocale = hostLocale
            self.hostDevice = hostDevice
            self.browserRender = browserRender
            self.cliEnv = cliEnv
        }

        public init(consistency: @escaping @Sendable (NetworkTransport) async -> EgressConsistencyObservation,
                    ecosystem: @escaping @Sendable (NetworkTransport) async -> EcosystemObservation,
                    intelligence: @escaping @Sendable (String, NetworkTransport, AuditPolicyConfig, String?) async -> ProbeOutcome<IPIntelligenceData>,
                    dnsLeak: @escaping @Sendable (NetworkTransport) async -> ProbeOutcome<DNSLeakObservation>,
                    stun: @escaping @Sendable (NetworkTransport?, Bool) async -> STUNObservation,
                    ipv6: @escaping @Sendable () async -> HostIPv6Observation,
                    nicDNS: @escaping @Sendable () async -> HostNICDNSObservation,
                    hostTimezone: @escaping @Sendable () async -> HostTimezoneObservation,
                    hostLocale: @escaping @Sendable () async -> HostLocaleObservation,
                    hostDevice: @escaping @Sendable () async -> HostDeviceObservation,
                    browserRender: @escaping @Sendable () async -> ProbeOutcome<BrowserRenderSnapshot>,
                    cliEnv: @escaping @Sendable (MoriSettings, ClaudeInstallations?, [String: String]) async -> HostCLIEnvObservation) {
            self.init(
                consistency: consistency,
                ecosystem: ecosystem,
                intelligence: { ip, transport, policy, key, _ in
                    await intelligence(ip, transport, policy, key)
                },
                dnsLeak: dnsLeak,
                stun: stun,
                ipv6: ipv6,
                nicDNS: nicDNS,
                hostTimezone: hostTimezone,
                hostLocale: hostLocale,
                hostDevice: hostDevice,
                browserRender: browserRender,
                cliEnv: cliEnv
            )
        }
    }

    public struct CacheKey: Equatable, Sendable {
        public let configFingerprint: String
        public let transport: NetworkTransport?
        public let exitIP: String?
    }

    private struct TimedValue<T: Sendable>: Sendable {
        let value: T
        let storedAt: Date
        let key: CacheKey
    }

    private let probes: Probes
    private let nowProvider: @Sendable () -> Date
    private let totalTimeoutSeconds: TimeInterval

    private var cachedEcosystem: TimedValue<EcosystemObservation>?
    private var cachedIntelligence: TimedValue<ProbeOutcome<IPIntelligenceData>>?
    private var cachedIntelligenceIncludesASN = false
    private var cachedDNSLeak: TimedValue<ProbeOutcome<DNSLeakObservation>>?
    private var cachedSTUN: TimedValue<STUNObservation>?
    private var cachedHostDevice: TimedValue<HostDeviceObservation>?
    private var cachedBrowserRender: TimedValue<ProbeOutcome<BrowserRenderSnapshot>>?
    private var lastCacheKey: CacheKey?
    private var cacheEpoch: UInt64 = 0

    public init(probes: Probes = .live(),
                totalTimeoutSeconds: TimeInterval = 18,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.probes = probes
        self.totalTimeoutSeconds = max(0.05, totalTimeoutSeconds)
        self.nowProvider = now
    }

    public func invalidateUDPCache() {
        cacheEpoch &+= 1
        cachedSTUN = nil
    }

    public func invalidateCache() {
        invalidateUDPCache()
        cachedEcosystem = nil
        cachedIntelligence = nil
        cachedDNSLeak = nil
        cachedHostDevice = nil
        cachedBrowserRender = nil
        lastCacheKey = nil
    }

    private func invalidateIfKeyChanged(_ key: CacheKey) {
        if let last = lastCacheKey, last != key {
            invalidateCache()
        }
        lastCacheKey = key
    }

    private func validCache<T>(_ entry: TimedValue<T>?, key: CacheKey, for check: CheckID, now: Date) -> T? {
        guard let ttl = check.probeTTL, let entry, entry.key == key else { return nil }
        let age = now.timeIntervalSince(entry.storedAt)
        guard age >= 0 && age < ttl else { return nil }
        return entry.value
    }

    /// Cold-start tier (Plan A): runs ONLY L1 inputs + zero-latency local L2 checks.
    /// NEVER invokes external reputation, authoritative DNS, STUN, ecosystem, host device profiler, or WebKit.
    public func runColdStartLocal(settings: MoriSettings,
                                  baseSnapshot: AuditObservationSnapshot,
                                  installations: ClaudeInstallations? = nil,
                                  environment: [String: String] = ProcessInfo.processInfo.environment,
                                  ignoreLockForRecovery: Bool = false) async -> AuditReport {
        await runColdStartLocalWithSnapshot(
            settings: settings,
            baseSnapshot: baseSnapshot,
            installations: installations,
            environment: environment,
            ignoreLockForRecovery: ignoreLockForRecovery
        ).report
    }

    public func runColdStartLocalWithSnapshot(settings: MoriSettings,
                                              baseSnapshot: AuditObservationSnapshot,
                                              installations: ClaudeInstallations? = nil,
                                              environment: [String: String] = ProcessInfo.processInfo.environment,
                                              ignoreLockForRecovery: Bool = false) async -> RunOutput {
        let local = settings.auditPolicy.activeBlockingConfigurableChecks.filter { $0.frequencyTier == .f3 }
        return await runTargetedChecks(local, settings: settings, baseSnapshot: baseSnapshot,
                                       installations: installations, environment: environment,
                                       ignoreLockForRecovery: ignoreLockForRecovery)
    }

    /// Full L2 gate audit: runs local checks, multi-target consistency, and cache-miss heavy probes
    /// concurrently within an 18s total deadline.
    public func runFullL2(settings: MoriSettings,
                          baseSnapshot: AuditObservationSnapshot,
                          apiKey: String? = nil,
                          installations: ClaudeInstallations? = nil,
                          environment: [String: String] = ProcessInfo.processInfo.environment,
                          forceRefresh: Bool = false,
                          forceSTUN: Bool = false,
                          ignoreLockForRecovery: Bool = false) async -> AuditReport {
        await runFullL2WithSnapshot(
            settings: settings,
            baseSnapshot: baseSnapshot,
            apiKey: apiKey,
            installations: installations,
            environment: environment,
            forceRefresh: forceRefresh,
            forceSTUN: forceSTUN,
            ignoreLockForRecovery: ignoreLockForRecovery
        ).report
    }

    public func runFullL2WithSnapshot(settings: MoriSettings,
                                      baseSnapshot: AuditObservationSnapshot,
                                      apiKey: String? = nil,
                                      installations: ClaudeInstallations? = nil,
                                      environment: [String: String] = ProcessInfo.processInfo.environment,
                                      forceRefresh: Bool = false,
                                      forceSTUN: Bool = false,
                                      ignoreLockForRecovery: Bool = false) async -> RunOutput {
        await runTargetedChecks(Set(CheckID.allCases), settings: settings, baseSnapshot: baseSnapshot,
                                apiKey: apiKey, installations: installations, environment: environment,
                                forceRefresh: forceRefresh, forceSTUN: forceSTUN, ignoreLockForRecovery: ignoreLockForRecovery)
    }

    /// F2 observations are normally supplied by the exit sampler. A caller can explicitly
    /// request egressCountry to collect a new pair. Both dynamic F4 rules use that same pair.
    public func runTargetedChecks(_ targets: Set<CheckID>, settings: MoriSettings,
                                  baseSnapshot: AuditObservationSnapshot,
                                  apiKey: String? = nil, installations: ClaudeInstallations? = nil,
                                  environment: [String: String] = ProcessInfo.processInfo.environment,
                                  forceRefresh: Bool = false, forceSTUN: Bool = false,
                                  ignoreLockForRecovery: Bool = false) async -> RunOutput {
        let now = nowProvider()
        var selectedPolicy = settings.auditPolicy
        selectedPolicy.enableASNFallback = selectedPolicy.enableASNFallback && targets.contains(.ipNetworkType)
        let policy = selectedPolicy
        var snapshot = baseSnapshot
        snapshot.now = now
        let fullAudit = targets.count == CheckID.allCases.count
        snapshot.blockingOnly = !fullAudit
        snapshot.isCompleteL2 = baseSnapshot.isCompleteL2 || fullAudit
        snapshot.confirmCurrentIPAsBaselineForRecovery = ignoreLockForRecovery

        let exitIP: String? = {
            if let pair = snapshot.consistency {
                return pair.claude.value.flatMap { $0.isFresh(at: now) ? $0.ip : nil }
            }
            if case .known(let obs) = snapshot.exit, obs.isFresh(at: now) { return obs.ip }
            return nil
        }()
        let key = CacheKey(configFingerprint: snapshot.configFingerprint, transport: snapshot.transport, exitIP: exitIP)
        if forceRefresh {
            invalidateCache()
            lastCacheKey = key
        } else {
            invalidateIfKeyChanged(key)
        }
        let entryEpoch = cacheEpoch

        let intelIDs: Set<CheckID> = [.ipTrustScore, .ipRiskFlags, .ipNetworkType]
        let needsIntelData = !targets.isDisjoint(with: intelIDs)
        let needIntelligence = needsIntelData && policy.providerKind != .disabled
        let refreshIntelligenceSource = forceRefresh || !settings.auditPolicy.activeBlockingConfigurableChecks.isDisjoint(with: intelIDs)
        let collectRoutes = targets.contains(.egressCountry)

        var cachedSet: Set<CheckID> = []
        let cachedEco = targets.contains(.egressEcosystem) ? validCache(cachedEcosystem, key: key, for: .egressEcosystem, now: now) : nil
        if cachedEco != nil { cachedSet.insert(.egressEcosystem) }
        let cachedIntel = needIntelligence && (!policy.enableASNFallback || cachedIntelligenceIncludesASN) ? validCache(cachedIntelligence, key: key, for: .ipTrustScore, now: now) : nil
        if cachedIntel != nil { cachedSet.formUnion([.ipTrustScore, .ipRiskFlags, .ipNetworkType]) }
        let cachedDNS = targets.contains(.leakDNS) ? validCache(cachedDNSLeak, key: key, for: .leakDNS, now: now) : nil
        if cachedDNS != nil { cachedSet.insert(.leakDNS) }
        let udpTransport = snapshot.udpTransport ?? snapshot.transport
        let sampleUDP = targets.contains(.leakWebRTCUDP) && (forceSTUN || !snapshot.usesManualUDP)
        let stunKey = CacheKey(configFingerprint: key.configFingerprint, transport: udpTransport, exitIP: exitIP)
        let cachedStunVal = forceSTUN || !sampleUDP ? nil : validCache(cachedSTUN, key: stunKey, for: .leakWebRTCUDP, now: now)
        if cachedStunVal != nil { cachedSet.insert(.leakWebRTCUDP) }
        let cachedDev = targets.contains(.fpHostDevice) ? validCache(cachedHostDevice, key: key, for: .fpHostDevice, now: now) : nil
        if cachedDev != nil { cachedSet.insert(.fpHostDevice) }
        let cachedBR = targets.contains(.fpBrowserRender) ? validCache(cachedBrowserRender, key: key, for: .fpBrowserRender, now: now) : nil
        if cachedBR != nil { cachedSet.insert(.fpBrowserRender) }
        let maySampleBrowser = targets.contains(.fpBrowserRender) && (cachedBR == nil || collectRoutes)
        let hostIdentity = settings.auditPolicy.activeBlockingConfigurableChecks.intersection([.fpTimezone, .fpLocaleLang])
        let selected = maySampleBrowser ? targets.union(hostIdentity) : targets

        enum TaskSlot: Sendable {
            case consistency(EgressConsistencyObservation)
            case ecosystem(EcosystemObservation)
            case intelligence(ProbeOutcome<IPIntelligenceData>)
            case dnsLeak(ProbeOutcome<DNSLeakObservation>)
            case stun(STUNObservation)
            case ipv6(HostIPv6Observation)
            case nicDNS(HostNICDNSObservation)
            case hostTimezone(HostTimezoneObservation)
            case hostLocale(HostLocaleObservation)
            case hostDevice(HostDeviceObservation)
            case browserRender(ProbeOutcome<BrowserRenderSnapshot>)
            case cliEnv(HostCLIEnvObservation)
            case deadlineExpired
        }

        let transport = snapshot.transport
        let probes = self.probes
        let timeoutNs = UInt64(totalTimeoutSeconds * 1_000_000_000)

        // Scheduled probes start at nil so deadline expiration never silently reuses stale baseSnapshot data.
        var consistencyOut: EgressConsistencyObservation? = nil
        var ecoOut = cachedEco
        var intelOut = cachedIntel
        var dnsOut = cachedDNS
        var stunOut = cachedStunVal
        var ipv6Out: HostIPv6Observation? = nil
        var nicOut: HostNICDNSObservation? = nil
        var tzOut: HostTimezoneObservation? = nil
        var localeOut: HostLocaleObservation? = nil
        var devOut = cachedDev
        var browserOut = cachedBR
        var cliOut: HostCLIEnvObservation? = nil
        var deadlineExpired = false

        var jobs: [@Sendable () async -> TaskSlot] = []
        var jobsAfterExit: [@Sendable () async -> TaskSlot] = []
        var jobsForChangedExit: [@Sendable () async -> TaskSlot] = []
        func enqueue(cached: Bool, usesExit: Bool = false, _ job: @escaping @Sendable () async -> TaskSlot) {
            if cached { jobsForChangedExit.append(job) }
            else if usesExit && collectRoutes { jobsAfterExit.append(job) }
            else { jobs.append(job) }
        }
        if targets.contains(.leakIPv6) { jobs.append { .ipv6(await probes.ipv6()) } }
        if targets.contains(.leakNICDNS) { jobs.append { .nicDNS(await probes.nicDNS()) } }
        if selected.contains(.fpTimezone) { jobs.append { .hostTimezone(await probes.hostTimezone()) } }
        if selected.contains(.fpLocaleLang) { jobs.append { .hostLocale(await probes.hostLocale()) } }
        if targets.contains(.gateCLIEnv) { jobs.append { .cliEnv(await probes.cliEnv(settings, installations, environment)) } }
        if let transport {
            if collectRoutes { jobs.append { .consistency(await probes.consistency(transport)) } }
            if targets.contains(.egressEcosystem) { enqueue(cached: ecoOut != nil, usesExit: true) { .ecosystem(await probes.ecosystem(transport)) } }
            if !collectRoutes, needIntelligence, intelOut == nil, let exitIP {
                jobs.append { .intelligence(await probes.intelligence(exitIP, transport, policy, apiKey, refreshIntelligenceSource)) }
            }
            if targets.contains(.leakDNS) { enqueue(cached: dnsOut != nil, usesExit: true) { .dnsLeak(await probes.dnsLeak(transport)) } }
            if sampleUDP, let udpTransport {
                enqueue(cached: stunOut != nil, usesExit: true) { .stun(await probes.stun(udpTransport, forceSTUN)) }
            }
        }
        if targets.contains(.fpHostDevice) { enqueue(cached: devOut != nil) { .hostDevice(await probes.hostDevice()) } }
        if targets.contains(.fpBrowserRender) { enqueue(cached: browserOut != nil) { .browserRender(await probes.browserRender()) } }

        await withTaskGroup(of: TaskSlot.self) { group in
            var pendingCount = jobs.count
            for job in jobs { group.addTask(operation: job) }
            group.addTask {
                do { try await Task.sleep(nanoseconds: timeoutNs) } catch { return .deadlineExpired }
                return .deadlineExpired
            }

            var completed = 0
            while completed < pendingCount, let slot = await group.next() {
                switch slot {
                case .deadlineExpired:
                    deadlineExpired = true
                    group.cancelAll()
                    completed = pendingCount
                case .consistency(let pair):
                    consistencyOut = pair
                    completed += 1
                    let receivedAt = nowProvider()
                    let sampledIP = pair.claude.value.flatMap { $0.isFresh(at: receivedAt) ? $0.ip : nil }
                    for job in jobsAfterExit { group.addTask(operation: job) }
                    pendingCount += jobsAfterExit.count
                    if sampledIP != exitIP {
                        cachedSet.removeAll()
                        intelOut = nil
                        if cachedEco != nil { ecoOut = nil }
                        if cachedDNS != nil { dnsOut = nil }
                        if cachedStunVal != nil { stunOut = nil }
                        if cachedDev != nil { devOut = nil }
                        if cachedBR != nil { browserOut = nil }
                        for job in jobsForChangedExit { group.addTask(operation: job) }
                        pendingCount += jobsForChangedExit.count
                    }
                    if needIntelligence, intelOut == nil, let sampledIP, let transport {
                        pendingCount += 1
                        group.addTask { .intelligence(await probes.intelligence(sampledIP, transport, policy, apiKey, refreshIntelligenceSource)) }
                    }
                case .ecosystem(let v): ecoOut = v; completed += 1
                case .intelligence(let v): intelOut = v; completed += 1
                case .dnsLeak(let v): dnsOut = v; completed += 1
                case .stun(let v): stunOut = v; completed += 1
                case .ipv6(let v): ipv6Out = v; completed += 1
                case .nicDNS(let v): nicOut = v; completed += 1
                case .hostTimezone(let v): tzOut = v; completed += 1
                case .hostLocale(let v): localeOut = v; completed += 1
                case .hostDevice(let v): devOut = v; completed += 1
                case .browserRender(let v): browserOut = v; completed += 1
                case .cliEnv(let v): cliOut = v; completed += 1
                }
            }
            group.cancelAll()
        }

        let completedAt = nowProvider()
        let sampledClaude = consistencyOut?.claude.value.flatMap { $0.isFresh(at: completedAt) ? $0 : nil }
        let finalIP = collectRoutes ? sampledClaude?.ip : exitIP
        if collectRoutes, sampledClaude == nil {
            intelOut = nil
            cachedSet.subtract(intelIDs)
        }
        if collectRoutes, consistencyOut == nil {
            ecoOut = nil
            dnsOut = nil
            stunOut = nil
            cachedSet.subtract([.egressEcosystem, .leakDNS, .leakWebRTCUDP])
        }

        // Persist newly fetched values into TTL cache ONLY when not cancelled, within budget,
        // and no invalidation occurred across suspension points (actor reentrancy guard).
        if !Task.isCancelled && !deadlineExpired && entryEpoch == cacheEpoch {
            let finalKey = CacheKey(configFingerprint: snapshot.configFingerprint, transport: transport, exitIP: finalIP)
            lastCacheKey = finalKey
            let cacheTime = nowProvider()

            if let v = ecoOut, !cachedSet.contains(.egressEcosystem), !v.endpoints.isEmpty, v.endpoints.allSatisfy({ $0.reachable == true }), v.serviceError == nil {
                cachedEcosystem = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = intelOut, !cachedSet.contains(.ipTrustScore), case .success = v {
                cachedIntelligenceIncludesASN = policy.enableASNFallback
                cachedIntelligence = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = dnsOut, !cachedSet.contains(.leakDNS), case .success(let observation) = v,
               observation.resolvers.allSatisfy({ $0.regionCode != nil }) {
                cachedDNSLeak = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = stunOut, !cachedSet.contains(.leakWebRTCUDP), v.error == nil, v.mode == .autoTunnel {
                let path = CacheKey(configFingerprint: key.configFingerprint, transport: udpTransport, exitIP: finalIP)
                cachedSTUN = TimedValue(value: v, storedAt: cacheTime, key: path)
            }
            if let v = devOut, !cachedSet.contains(.fpHostDevice), v.inspectionError == nil, v.vmPresent != nil {
                cachedHostDevice = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = browserOut, !cachedSet.contains(.fpBrowserRender), case .success = v {
                cachedBrowserRender = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
        }

        var timedOut: Set<CheckID> = []
        if deadlineExpired {
            if collectRoutes && transport != nil && consistencyOut == nil { timedOut.insert(.egressConsistency) }
            if transport != nil && ecoOut == nil { timedOut.insert(.egressEcosystem) }
            if needIntelligence && transport != nil && intelOut == nil {
                timedOut.formUnion([.ipTrustScore, .ipRiskFlags, .ipNetworkType])
            }
            if transport != nil && dnsOut == nil { timedOut.insert(.leakDNS) }
            if sampleUDP && transport != nil && stunOut == nil { timedOut.insert(.leakWebRTCUDP) }
            if ipv6Out == nil { timedOut.insert(.leakIPv6) }
            if nicOut == nil { timedOut.insert(.leakNICDNS) }
            if tzOut == nil { timedOut.insert(.fpTimezone) }
            if localeOut == nil { timedOut.insert(.fpLocaleLang) }
            if devOut == nil { timedOut.insert(.fpHostDevice) }
            if browserOut == nil { timedOut.insert(.fpBrowserRender) }
            if cliOut == nil { timedOut.insert(.gateCLIEnv) }
        }

        if collectRoutes {
            snapshot.consistency = consistencyOut
            if let sampledClaude { snapshot.exit = .known(sampledClaude) }
        }
        snapshot.noteUDPReferenceExit(snapshot.consistency?.claude.value?.ip)
        if targets.contains(.egressEcosystem) { snapshot.ecosystem = ecoOut }
        if needsIntelData { snapshot.intelligence = intelOut }
        if targets.contains(.leakDNS) { snapshot.dnsLeak = dnsOut }
        if targets.contains(.leakWebRTCUDP) { snapshot.stun = stunOut }
        if targets.contains(.leakIPv6) { snapshot.ipv6 = ipv6Out }
        if targets.contains(.leakNICDNS) { snapshot.nicDNS = nicOut }
        if selected.contains(.fpTimezone) { snapshot.hostTimezone = tzOut }
        if selected.contains(.fpLocaleLang) { snapshot.hostLocale = localeOut }
        if targets.contains(.fpHostDevice) { snapshot.hostDevice = devOut }
        if targets.contains(.fpBrowserRender) { snapshot.browserRender = browserOut }
        // Compare host and browser identity only when both are sampled in this audit.
        snapshot.useBrowserForLocalChecks = maySampleBrowser && !cachedSet.contains(.fpBrowserRender) && browserOut?.value != nil
        if targets.contains(.gateCLIEnv) { snapshot.cliEnv = cliOut }
        var sampled = needsIntelData ? selected.union(intelIDs) : selected
        if snapshot.usesManualUDP && !sampleUDP {
            sampled.remove(.leakWebRTCUDP)
            snapshot.timedOutChecks.remove(.leakWebRTCUDP)
            snapshot.cachedChecks.remove(.leakWebRTCUDP)
        }
        snapshot.inspectedChecks.formUnion(sampled)
        snapshot.cachedChecks = snapshot.cachedChecks.subtracting(sampled).union(cachedSet)
        snapshot.timedOutChecks = snapshot.timedOutChecks.subtracting(sampled).union(timedOut.intersection(sampled))
        snapshot.now = completedAt

        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot, ignoreLockForRecovery: ignoreLockForRecovery)
        // Bind a manual diagnosis to the connection it measured. Unlike tunnel samples
        // this result survives ordinary refreshes and never enters the automatic TTL cache.
        if snapshot.usesManualUDP, sampleUDP, let transport, !Task.isCancelled,
           let result = report.check(.leakWebRTCUDP), stunOut != nil || timedOut.contains(.leakWebRTCUDP) {
            snapshot.lastManualUDPTest = .init(transport: transport, exitIP: snapshot.consistency?.claude.value?.ip, result: result)
            snapshot.stun = nil
            snapshot.timedOutChecks.remove(.leakWebRTCUDP)
        }
        if fullAudit {
            snapshot.manualResults = Dictionary(uniqueKeysWithValues: report.configurableChecks.map { ($0.id, $0) })
        }
        let storedDates: [CheckID: Date?] = [
            .egressEcosystem: cachedEcosystem?.storedAt, .ipTrustScore: cachedIntelligence?.storedAt,
            .ipRiskFlags: cachedIntelligence?.storedAt, .ipNetworkType: cachedIntelligence?.storedAt,
            .leakDNS: cachedDNSLeak?.storedAt, .leakWebRTCUDP: cachedSTUN?.storedAt,
            .fpHostDevice: cachedHostDevice?.storedAt, .fpBrowserRender: cachedBrowserRender?.storedAt,
        ]
        return RunOutput(report: report, snapshot: snapshot, cachedSampleDates: storedDates.filter { cachedSet.contains($0.key) }.compactMapValues { $0 })
    }
}
