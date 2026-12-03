import Foundation

/// L2 unified audit orchestrator with bounded TTL cache keyed by `(configFingerprint, transport, exitIP)`.
/// Supports:
/// - Cold-start tiered local-only execution (zero external heavy probes)
/// - Full L2 concurrent execution with 18s overall budget and cooperative cancellation
/// - Strict zero-invocation guarantee for any `.skip` configurable check
/// - Automatic cache invalidation on fingerprint, transport, exitIP change or `invalidateCache()`
public actor GateAuditRunner {
    public struct RunOutput: Equatable, Sendable {
        public let report: AuditReport
        public let snapshot: AuditObservationSnapshot

        public init(report: AuditReport, snapshot: AuditObservationSnapshot) {
            self.report = report
            self.snapshot = snapshot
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
                    await STUNProbe.inspect(transport: transport, force: force)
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

    // TTL constants per SPEC
    private let ecosystemTTL: TimeInterval = 180      // 3m
    private let intelligenceTTL: TimeInterval = 600   // 10m
    private let dnsLeakTTL: TimeInterval = 600        // 10m
    private let stunTTL: TimeInterval = 600           // 10m
    private let hostDeviceTTL: TimeInterval = 1800    // 30m
    private let browserRenderTTL: TimeInterval = 1800 // 30m

    private var cachedEcosystem: TimedValue<EcosystemObservation>?
    private var cachedIntelligence: TimedValue<ProbeOutcome<IPIntelligenceData>>?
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

    public func invalidateCache() {
        cacheEpoch &+= 1
        cachedEcosystem = nil
        cachedIntelligence = nil
        cachedDNSLeak = nil
        cachedSTUN = nil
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

    private func validCache<T>(_ entry: TimedValue<T>?, key: CacheKey, ttl: TimeInterval, now: Date) -> T? {
        guard let entry, entry.key == key else { return nil }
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
        let now = nowProvider()
        let policy = settings.auditPolicy
        var snapshot = baseSnapshot
        snapshot.now = now
        snapshot.isCompleteL2 = false
        snapshot.timedOutChecks = []

        let runIPv6 = !policy.isSkipped(.leakIPv6)
        let runNICDNS = !policy.isSkipped(.leakNICDNS)
        let runTZ = !policy.isSkipped(.fpTimezone)
        let runLocale = !policy.isSkipped(.fpLocaleLang)
        let runCLI = !policy.isSkipped(.gateCLIEnv)

        async let ipv6Task: HostIPv6Observation? = runIPv6 ? await probes.ipv6() : nil
        async let nicTask: HostNICDNSObservation? = runNICDNS ? await probes.nicDNS() : nil
        async let tzTask: HostTimezoneObservation? = runTZ ? await probes.hostTimezone() : nil
        async let localeTask: HostLocaleObservation? = runLocale ? await probes.hostLocale() : nil
        async let cliTask: HostCLIEnvObservation? = runCLI ? await probes.cliEnv(settings, installations, environment) : nil

        snapshot.ipv6 = await ipv6Task
        snapshot.nicDNS = await nicTask
        snapshot.hostTimezone = await tzTask
        snapshot.hostLocale = await localeTask
        snapshot.cliEnv = await cliTask

        // Reuse valid cached heavy observations if they match current fingerprint/transport/exitIP.
        let exitIP: String? = {
            if case .known(let obs) = snapshot.exit { return obs.ip }
            return nil
        }()
        let key = CacheKey(configFingerprint: snapshot.configFingerprint, transport: snapshot.transport, exitIP: exitIP)
        invalidateIfKeyChanged(key)
        var cachedSet: Set<CheckID> = []
        if !policy.isSkipped(.egressEcosystem), let eco = validCache(cachedEcosystem, key: key, ttl: ecosystemTTL, now: now) {
            snapshot.ecosystem = eco
            cachedSet.insert(.egressEcosystem)
        }
        if let intel = validCache(cachedIntelligence, key: key, ttl: intelligenceTTL, now: now) {
            snapshot.intelligence = intel
            cachedSet.formUnion([.ipTrustScore, .ipRiskFlags, .ipNetworkType])
        }
        if !policy.isSkipped(.leakDNS), let dns = validCache(cachedDNSLeak, key: key, ttl: dnsLeakTTL, now: now) {
            snapshot.dnsLeak = dns
            cachedSet.insert(.leakDNS)
        }
        if !policy.isSkipped(.leakWebRTCUDP), let stun = validCache(cachedSTUN, key: key, ttl: stunTTL, now: now) {
            snapshot.stun = stun
            cachedSet.insert(.leakWebRTCUDP)
        }
        if !policy.isSkipped(.fpHostDevice), let dev = validCache(cachedHostDevice, key: key, ttl: hostDeviceTTL, now: now) {
            snapshot.hostDevice = dev
            cachedSet.insert(.fpHostDevice)
        }
        if !policy.isSkipped(.fpBrowserRender), let br = validCache(cachedBrowserRender, key: key, ttl: browserRenderTTL, now: now) {
            snapshot.browserRender = br
            cachedSet.insert(.fpBrowserRender)
        }
        snapshot.cachedChecks = cachedSet

        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot, ignoreLockForRecovery: ignoreLockForRecovery)
        return RunOutput(report: report, snapshot: snapshot)
    }

    /// Full L2 gate audit: runs local checks, multi-target consistency, and cache-miss heavy probes
    /// concurrently within an 18s total deadline. Skipped checks invoke ZERO probes.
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
        let startedMonotonic = ContinuousClock.now
        let now = nowProvider()
        let policy = settings.auditPolicy
        var snapshot = baseSnapshot
        snapshot.now = now
        snapshot.isCompleteL2 = true
        snapshot.timedOutChecks = []

        let exitIP: String? = {
            if case .known(let obs) = snapshot.exit { return obs.ip }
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

        let needIntelligence = (!policy.isSkipped(.ipTrustScore) || !policy.isSkipped(.ipRiskFlags) || !policy.isSkipped(.ipNetworkType))
            && policy.providerKind != .disabled
        let needEcosystem = !policy.isSkipped(.egressEcosystem)
        let needDNSLeak = !policy.isSkipped(.leakDNS)
        let needSTUN = !policy.isSkipped(.leakWebRTCUDP)
        let needIPv6 = !policy.isSkipped(.leakIPv6)
        let needNICDNS = !policy.isSkipped(.leakNICDNS)
        let needTZ = !policy.isSkipped(.fpTimezone)
        let needLocale = !policy.isSkipped(.fpLocaleLang)
        let needHostDevice = !policy.isSkipped(.fpHostDevice)
        let needBrowser = !policy.isSkipped(.fpBrowserRender)
        let needCLI = !policy.isSkipped(.gateCLIEnv)

        var cachedSet: Set<CheckID> = []
        let cachedEco = needEcosystem ? validCache(cachedEcosystem, key: key, ttl: ecosystemTTL, now: now) : nil
        if cachedEco != nil { cachedSet.insert(.egressEcosystem) }
        let cachedIntel = needIntelligence ? validCache(cachedIntelligence, key: key, ttl: intelligenceTTL, now: now) : nil
        if cachedIntel != nil { cachedSet.formUnion([.ipTrustScore, .ipRiskFlags, .ipNetworkType]) }
        let cachedDNS = needDNSLeak ? validCache(cachedDNSLeak, key: key, ttl: dnsLeakTTL, now: now) : nil
        if cachedDNS != nil { cachedSet.insert(.leakDNS) }
        let cachedStunVal = (needSTUN && !forceSTUN) ? validCache(cachedSTUN, key: key, ttl: stunTTL, now: now) : nil
        if cachedStunVal != nil { cachedSet.insert(.leakWebRTCUDP) }
        let cachedDev = needHostDevice ? validCache(cachedHostDevice, key: key, ttl: hostDeviceTTL, now: now) : nil
        if cachedDev != nil { cachedSet.insert(.fpHostDevice) }
        let cachedBR = needBrowser ? validCache(cachedBrowserRender, key: key, ttl: browserRenderTTL, now: now) : nil
        if cachedBR != nil { cachedSet.insert(.fpBrowserRender) }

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

        await withTaskGroup(of: TaskSlot.self) { group in
            // 1. Always-fresh local checks
            if needIPv6 {
                group.addTask { .ipv6(await probes.ipv6()) }
            }
            if needNICDNS {
                group.addTask { .nicDNS(await probes.nicDNS()) }
            }
            if needTZ {
                group.addTask { .hostTimezone(await probes.hostTimezone()) }
            }
            if needLocale {
                group.addTask { .hostLocale(await probes.hostLocale()) }
            }
            if needCLI {
                group.addTask { .cliEnv(await probes.cliEnv(settings, installations, environment)) }
            }

            // 2. Network & heavy probes
            if let transport {
                group.addTask { .consistency(await probes.consistency(transport)) }
                if needEcosystem && ecoOut == nil {
                    group.addTask { .ecosystem(await probes.ecosystem(transport)) }
                }
                if needIntelligence && intelOut == nil, let targetIP = exitIP {
                    group.addTask { .intelligence(await probes.intelligence(targetIP, transport, policy, apiKey, forceRefresh)) }
                }
                if needDNSLeak && dnsOut == nil {
                    group.addTask { .dnsLeak(await probes.dnsLeak(transport)) }
                }
                if needSTUN && stunOut == nil {
                    group.addTask { .stun(await probes.stun(transport, forceSTUN)) }
                }
            }
            if needHostDevice && devOut == nil {
                group.addTask { .hostDevice(await probes.hostDevice()) }
            }
            if needBrowser && browserOut == nil {
                group.addTask { .browserRender(await probes.browserRender()) }
            }

            // Overall L2 budget timer (18s default)
            let pendingCount = { () -> Int in
                var count = 0
                if needIPv6 { count += 1 }
                if needNICDNS { count += 1 }
                if needTZ { count += 1 }
                if needLocale { count += 1 }
                if needCLI { count += 1 }
                if transport != nil {
                    count += 1 // consistency
                    if needEcosystem && ecoOut == nil { count += 1 }
                    if needIntelligence && intelOut == nil && exitIP != nil { count += 1 }
                    if needDNSLeak && dnsOut == nil { count += 1 }
                    if needSTUN && stunOut == nil { count += 1 }
                }
                if needHostDevice && devOut == nil { count += 1 }
                if needBrowser && browserOut == nil { count += 1 }
                return count
            }()

            if pendingCount > 0 {
                group.addTask {
                    do { try await Task.sleep(nanoseconds: timeoutNs) } catch { return .deadlineExpired }
                    return .deadlineExpired
                }
            }

            var completed = 0
            while completed < pendingCount, let slot = await group.next() {
                switch slot {
                case .deadlineExpired:
                    deadlineExpired = true
                    group.cancelAll()
                    completed = pendingCount
                case .consistency(let v): consistencyOut = v; completed += 1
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

        // If primary exitIP was nil when task group started but consistency returned an IP,
        // fetch intelligence ONLY if budget remains and neither deadline nor cancellation tripped.
        if needIntelligence && intelOut == nil,
           !deadlineExpired, !Task.isCancelled,
           let transport,
           let resolvedIP = consistencyOut?.claude.value?.ip ?? consistencyOut?.cloudflare.value?.ip {
            let elapsed = startedMonotonic.duration(to: ContinuousClock.now)
            let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let remainingSeconds = totalTimeoutSeconds - elapsedSeconds
            if remainingSeconds >= 1.0 {
                let remainingNs = UInt64(remainingSeconds * 1_000_000_000)
                intelOut = await withTaskGroup(of: ProbeOutcome<IPIntelligenceData>?.self) { group in
                    group.addTask {
                        await probes.intelligence(resolvedIP, transport, policy, apiKey, forceRefresh)
                    }
                    group.addTask {
                        do { try await Task.sleep(nanoseconds: remainingNs) } catch { return nil }
                        return nil
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
                if intelOut == nil {
                    deadlineExpired = true
                }
            } else {
                deadlineExpired = true
            }
        }

        // Persist newly fetched values into TTL cache ONLY when not cancelled, within budget,
        // and no invalidation occurred across suspension points (actor reentrancy guard).
        if !Task.isCancelled && !deadlineExpired && entryEpoch == cacheEpoch {
            let finalIP = exitIP ?? consistencyOut?.claude.value?.ip ?? consistencyOut?.cloudflare.value?.ip
            let finalKey = CacheKey(configFingerprint: snapshot.configFingerprint, transport: transport, exitIP: finalIP)
            lastCacheKey = finalKey
            let cacheTime = nowProvider()

            if let v = ecoOut, cachedEco == nil, !v.endpoints.isEmpty, v.endpoints.allSatisfy(\.reachable), v.serviceError == nil {
                cachedEcosystem = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = intelOut, cachedIntel == nil, case .success = v {
                cachedIntelligence = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = dnsOut, cachedDNS == nil, case .success = v {
                cachedDNSLeak = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = stunOut, (cachedStunVal == nil || forceSTUN), v.error == nil, v.mode != .skippedNoTransport {
                cachedSTUN = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = devOut, cachedDev == nil, v.inspectionError == nil, v.vmPresent != nil {
                cachedHostDevice = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
            if let v = browserOut, cachedBR == nil, case .success = v {
                cachedBrowserRender = TimedValue(value: v, storedAt: cacheTime, key: finalKey)
            }
        }

        var timedOut: Set<CheckID> = []
        if deadlineExpired {
            if transport != nil && consistencyOut == nil { timedOut.insert(.egressConsistency) }
            if needEcosystem && transport != nil && ecoOut == nil { timedOut.insert(.egressEcosystem) }
            if needIntelligence && transport != nil && intelOut == nil {
                timedOut.formUnion([.ipTrustScore, .ipRiskFlags, .ipNetworkType])
            }
            if needDNSLeak && transport != nil && dnsOut == nil { timedOut.insert(.leakDNS) }
            if needSTUN && transport != nil && stunOut == nil { timedOut.insert(.leakWebRTCUDP) }
            if needIPv6 && ipv6Out == nil { timedOut.insert(.leakIPv6) }
            if needNICDNS && nicOut == nil { timedOut.insert(.leakNICDNS) }
            if needTZ && tzOut == nil { timedOut.insert(.fpTimezone) }
            if needLocale && localeOut == nil { timedOut.insert(.fpLocaleLang) }
            if needHostDevice && devOut == nil { timedOut.insert(.fpHostDevice) }
            if needBrowser && browserOut == nil { timedOut.insert(.fpBrowserRender) }
            if needCLI && cliOut == nil { timedOut.insert(.gateCLIEnv) }
        }

        snapshot.consistency = consistencyOut
        snapshot.ecosystem = ecoOut
        snapshot.intelligence = intelOut
        snapshot.dnsLeak = dnsOut
        snapshot.stun = stunOut
        snapshot.ipv6 = ipv6Out
        snapshot.nicDNS = nicOut
        snapshot.hostTimezone = tzOut
        snapshot.hostLocale = localeOut
        snapshot.hostDevice = devOut
        snapshot.browserRender = browserOut
        snapshot.cliEnv = cliOut
        snapshot.cachedChecks = cachedSet
        snapshot.timedOutChecks = timedOut
        // Preserve entry-time `snapshot.now` so up to 18s of L2 probe latency never falsely expires a fresh L1 exit.
        snapshot.now = now

        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot, ignoreLockForRecovery: ignoreLockForRecovery)
        return RunOutput(report: report, snapshot: snapshot)
    }
}
