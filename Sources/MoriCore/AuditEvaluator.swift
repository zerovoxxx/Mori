import Foundation

/// Pure-function unified 2x2 gate evaluator producing all 22 `AuditCheckResult` entries
/// plus L1 (real-time guard) and L2 (launch & recovery gate) decisions.
public enum AuditEvaluator {
    public static let representativeTimeZones: [String: String] = [
        "CN": "Asia/Shanghai", "TW": "Asia/Taipei", "HK": "Asia/Hong_Kong", "MO": "Asia/Macau",
        "JP": "Asia/Tokyo", "KR": "Asia/Seoul", "SG": "Asia/Singapore", "MY": "Asia/Kuala_Lumpur",
        "TH": "Asia/Bangkok", "VN": "Asia/Ho_Chi_Minh", "ID": "Asia/Jakarta", "PH": "Asia/Manila",
        "IN": "Asia/Kolkata", "PK": "Asia/Karachi", "BD": "Asia/Dhaka", "IR": "Asia/Tehran",
        "IL": "Asia/Jerusalem", "AE": "Asia/Dubai", "SA": "Asia/Riyadh", "TR": "Europe/Istanbul",
        "RU": "Europe/Moscow", "UA": "Europe/Kyiv", "GB": "Europe/London", "IE": "Europe/Dublin",
        "FR": "Europe/Paris", "DE": "Europe/Berlin", "IT": "Europe/Rome", "ES": "Europe/Madrid",
        "PT": "Europe/Lisbon", "NL": "Europe/Amsterdam", "BE": "Europe/Brussels", "CH": "Europe/Zurich",
        "AT": "Europe/Vienna", "SE": "Europe/Stockholm", "NO": "Europe/Oslo", "DK": "Europe/Copenhagen",
        "FI": "Europe/Helsinki", "PL": "Europe/Warsaw", "CZ": "Europe/Prague", "GR": "Europe/Athens",
        "RO": "Europe/Bucharest", "US": "America/Los_Angeles", "CA": "America/Toronto",
        "MX": "America/Mexico_City", "BR": "America/Sao_Paulo", "AR": "America/Argentina/Buenos_Aires",
        "CL": "America/Santiago", "AU": "Australia/Sydney", "NZ": "Pacific/Auckland",
        "ZA": "Africa/Johannesburg", "EG": "Africa/Cairo", "NG": "Africa/Lagos", "KE": "Africa/Nairobi",
    ]

    public static let countryLanguages: [String: [String]] = [
        "CN": ["zh"], "TW": ["zh"], "HK": ["zh", "en"], "MO": ["zh", "en"],
        "JP": ["ja"], "KR": ["ko"], "TH": ["th"], "VN": ["vi"],
        "SG": ["en", "zh", "ms", "ta"], "MY": ["ms", "en", "zh", "ta"],
        "ID": ["id", "en"], "PH": ["en", "tl", "fil"], "IN": ["en", "hi"],
        "PK": ["ur", "en"], "BD": ["bn", "en"], "LK": ["si", "ta", "en"], "NP": ["ne", "en"],
        "US": ["en"], "GB": ["en"], "IE": ["en", "ga"], "AU": ["en"], "NZ": ["en", "mi"],
        "CA": ["en", "fr"], "DE": ["de"], "AT": ["de"], "CH": ["de", "fr", "it", "rm"],
        "BE": ["nl", "fr", "de"], "FR": ["fr"], "IT": ["it"], "ES": ["es", "ca", "gl", "eu"],
        "PT": ["pt"], "NL": ["nl", "fy"], "LU": ["lb", "fr", "de"], "SE": ["sv"],
        "NO": ["no", "nb", "nn"], "DK": ["da"], "FI": ["fi", "sv"], "IS": ["is", "en"],
        "PL": ["pl"], "CZ": ["cs"], "SK": ["sk"], "HU": ["hu"], "RO": ["ro"], "BG": ["bg"],
        "GR": ["el"], "RU": ["ru"], "UA": ["uk", "ru"], "BY": ["be", "ru"], "TR": ["tr"],
        "IL": ["he", "ar", "en"], "SA": ["ar"], "AE": ["ar", "en"], "EG": ["ar"],
        "IR": ["fa"], "IQ": ["ar", "ku"], "ZA": ["en", "af", "zu", "xh"], "KE": ["en", "sw"],
        "NG": ["en"], "ET": ["am", "en"], "BR": ["pt"], "AR": ["es"], "MX": ["es"],
        "CL": ["es"], "CO": ["es"], "PE": ["es"], "VE": ["es"],
    ]

    private static let chinaMainlandTimeZones: Set<String> = [
        "Asia/Shanghai", "Asia/Urumqi", "Asia/Chongqing", "Asia/Harbin", "Asia/Kashgar"
    ]

    /// Canonical IANA alias map so Foundation and WebKit/ICU aliases (e.g. Europe/Kiev vs Europe/Kyiv)
    /// compare equal without conflating distinct zones that happen to share an offset.
    private static let timeZoneAliases: [String: String] = [
        "Europe/Kiev": "Europe/Kyiv",
        "Asia/Calcutta": "Asia/Kolkata",
        "Asia/Saigon": "Asia/Ho_Chi_Minh",
        "Asia/Katmandu": "Asia/Kathmandu",
        "Asia/Rangoon": "Asia/Yangon",
        "America/Buenos_Aires": "America/Argentina/Buenos_Aires",
        "Pacific/Ponape": "Pacific/Pohnpei",
        "Pacific/Truk": "Pacific/Chuuk",
        "Asia/Chongqing": "Asia/Shanghai",
        "Asia/Chungking": "Asia/Shanghai",
        "Asia/Harbin": "Asia/Shanghai",
        "PRC": "Asia/Shanghai",
        "Asia/Kashgar": "Asia/Urumqi",
        "Asia/Ulan_Bator": "Asia/Ulaanbaatar",
        "Asia/Macao": "Asia/Macau",
        "Hongkong": "Asia/Hong_Kong",
        "Japan": "Asia/Tokyo",
        "ROK": "Asia/Seoul",
        "ROC": "Asia/Taipei",
        "Singapore": "Asia/Singapore",
        "US/Eastern": "America/New_York",
        "US/Central": "America/Chicago",
        "US/Mountain": "America/Denver",
        "US/Pacific": "America/Los_Angeles",
        "US/Alaska": "America/Anchorage",
        "US/Hawaii": "Pacific/Honolulu",
        "Canada/Eastern": "America/Toronto",
        "Canada/Central": "America/Winnipeg",
        "Canada/Mountain": "America/Edmonton",
        "Canada/Pacific": "America/Vancouver",
        "Canada/Atlantic": "America/Halifax",
        "Canada/Newfoundland": "America/St_Johns",
        "America/Montreal": "America/Toronto",
        "GB": "Europe/London",
        "GB-Eire": "Europe/London",
        "Europe/Belfast": "Europe/London",
        "Eire": "Europe/Dublin",
        "Etc/UTC": "UTC",
        "Etc/GMT": "UTC",
        "GMT": "UTC",
        "Universal": "UTC",
        "Zulu": "UTC",
        "Australia/ACT": "Australia/Sydney",
        "Australia/Canberra": "Australia/Sydney",
        "Australia/NSW": "Australia/Sydney",
        "Australia/Victoria": "Australia/Melbourne",
        "Australia/Queensland": "Australia/Brisbane",
        "Australia/West": "Australia/Perth",
        "Brazil/East": "America/Sao_Paulo",
        "Turkey": "Europe/Istanbul",
        "Israel": "Asia/Jerusalem",
        "Asia/Tel_Aviv": "Asia/Jerusalem",
        "Iran": "Asia/Tehran",
        "Poland": "Europe/Warsaw",
        "Portugal": "Europe/Lisbon",
        "W-SU": "Europe/Moscow",
        "America/Godthab": "America/Nuuk",
        "Atlantic/Faeroe": "Atlantic/Faroe",
        "Asia/Thimbu": "Asia/Thimphu",
        "Asia/Ashkhabad": "Asia/Ashgabat",
        "Asia/Dacca": "Asia/Dhaka",
        "Asia/Ujung_Pandang": "Asia/Makassar",
    ]

    /// Civilian timezones for multi-timezone countries when IP intelligence does not supply a city-level timezone.
    private static let multiZoneCountries: [String: [String]] = [
        "US": ["America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles", "America/Anchorage", "Pacific/Honolulu"],
        "CA": ["America/St_Johns", "America/Halifax", "America/Toronto", "America/Winnipeg", "America/Edmonton", "America/Vancouver"],
        "AU": ["Australia/Sydney", "Australia/Brisbane", "Australia/Adelaide", "Australia/Darwin", "Australia/Perth"],
        "BR": ["America/Noronha", "America/Sao_Paulo", "America/Manaus", "America/Rio_Branco"],
        "MX": ["America/Cancun", "America/Mexico_City", "America/Chihuahua", "America/Tijuana"],
        "RU": ["Europe/Kaliningrad", "Europe/Moscow", "Europe/Samara", "Asia/Yekaterinburg", "Asia/Omsk", "Asia/Krasnoyarsk", "Asia/Irkutsk", "Asia/Yakutsk", "Asia/Vladivostok", "Asia/Magadan", "Asia/Kamchatka"],
        "ID": ["Asia/Jakarta", "Asia/Makassar", "Asia/Jayapura"],
        "ES": ["Europe/Madrid", "Atlantic/Canary"],
        "PT": ["Europe/Lisbon", "Atlantic/Azores"],
        "CL": ["America/Santiago", "Pacific/Easter"],
        "NZ": ["Pacific/Auckland", "Pacific/Chatham"],
    ]

    public static func canonicalTimeZoneIdentifier(_ identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        return timeZoneAliases[trimmed] ?? trimmed
    }

    public static func evaluate(settings: MoriSettings,
                                snapshot: AuditObservationSnapshot,
                                ignoreLockForRecovery: Bool = false) -> AuditReport {
        let now = snapshot.now
        let policy = settings.auditPolicy
        let freshExit = freshExitObservation(snapshot.exit, now: now)

        func configurable(_ id: CheckID, _ evaluate: @autoclosure () -> AuditCheckResult) -> AuditCheckResult {
            guard snapshot.blockingOnly, policy.configurableAction(for: id) == .warn else { return evaluate() }
            if let last = snapshot.manualResults[id] {
                return AuditCheckResult(id: id, enforcement: .configurable(.warn), status: last.status, summary: last.summary,
                                        detail: last.detail, metadata: last.metadata, nicDNSDetails: last.nicDNSDetails,
                                        checkedAt: last.checkedAt, fromCache: last.fromCache)
            }
            return AuditCheckResult(id: id, enforcement: .configurable(.warn), status: .unknown,
                                    summary: "待手动检测", checkedAt: now)
        }

        var checks: [AuditCheckResult] = []
        checks.reserveCapacity(CheckID.allCases.count)

        // Domain 1: Network (2)
        let netTransport = evalNetTransport(snapshot: snapshot, now: now)
        let netStability = evalNetPathStability(snapshot: snapshot, now: now)
        checks.append(netTransport)
        checks.append(netStability)

        // Domain 2: Egress (6)
        let routes = [snapshot.consistency?.cloudflare.value, snapshot.consistency?.claude.value].map { route in
            route.flatMap { freshExitObservation(.known($0), now: now) }
        }
        let egressCountry = evaluateRoutes(.egressCountry, routes: routes, primary: freshExit, now: now,
                                           pass: "Cloudflare 与 Claude 出口均位于 \(settings.country)") {
            $0.country == settings.country ? nil : "出口地区为 \($0.country)，目标地区为 \(settings.country)。"
        }
        let egressRestricted = evaluateRoutes(.egressRestricted, routes: routes, primary: freshExit, now: now,
                                              pass: "出口不在受限地区内") {
            RestrictedRegions.restrictionReason(ip: $0.ip, countryCode: $0.country)
        }
        let egressIPPin = settings.pinEnabled
            ? evaluateRoutes(.egressIPPin, routes: routes, primary: freshExit, now: now, pass: "出口 IP 与指定地址一致") {
                IPAddress.normalized($0.ip) == IPAddress.normalized(settings.pinnedIP) ? nil : "出口 IP 与指定地址不一致。"
            }
            : AuditCheckResult(id: .egressIPPin, enforcement: .hard, status: .pass, summary: "未启用固定出口 IP", checkedAt: now)
        let egressConsistency = configurable(.egressConsistency, evalEgressConsistency(settings: settings, snapshot: snapshot, now: now))
        let egressIPChurn = configurable(.egressIPChurn, evalEgressIPChurn(policy: policy, snapshot: snapshot, freshExit: routes[1], now: now))
        let egressEcosystem = configurable(.egressEcosystem, evalEgressEcosystem(policy: policy, snapshot: snapshot, now: now))
        checks.append(contentsOf: [egressCountry, egressRestricted, egressIPPin, egressConsistency, egressIPChurn, egressEcosystem])

        // Domain 3: IP Intelligence (3)
        let ipTrust = configurable(.ipTrustScore, evalIPTrustScore(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now))
        let ipFlags = configurable(.ipRiskFlags, evalIPRiskFlags(policy: policy, snapshot: snapshot, now: now))
        let ipNetType = configurable(.ipNetworkType, evalIPNetworkType(policy: policy, snapshot: snapshot, now: now))
        checks.append(contentsOf: [ipTrust, ipFlags, ipNetType])

        // Domain 4: Leak Protection (4)
        let leakIPv6 = configurable(.leakIPv6, evalLeakIPv6(policy: policy, snapshot: snapshot, now: now))
        let leakNICDNS = configurable(.leakNICDNS, evalLeakNICDNS(policy: policy, snapshot: snapshot, now: now))
        let leakDNS = configurable(.leakDNS, evalLeakDNS(policy: policy, snapshot: snapshot, now: now))
        let leakWebRTC = snapshot.usesManualUDP
            ? evalLeakWebRTCUDP(policy: policy, snapshot: snapshot, now: now)
            : configurable(.leakWebRTCUDP, evalLeakWebRTCUDP(policy: policy, snapshot: snapshot, now: now))
        checks.append(contentsOf: [leakIPv6, leakNICDNS, leakDNS, leakWebRTC])

        // Domain 5: Fingerprint (4)
        let fpTZ = configurable(.fpTimezone, evalFingerprintTimezone(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now))
        let fpLocale = configurable(.fpLocaleLang, evalFingerprintLocale(settings: settings, snapshot: snapshot, now: now))
        let fpHost = configurable(.fpHostDevice, evalFingerprintHostDevice(policy: policy, snapshot: snapshot, now: now))
        let fpBrowser = configurable(.fpBrowserRender, evalFingerprintBrowserRender(policy: policy, snapshot: snapshot, now: now))
        checks.append(contentsOf: [fpTZ, fpLocale, fpHost, fpBrowser])

        // Domain 6: Gate & CLI Hygiene (3)
        let gateProc = evalGateProcessIntegrity(snapshot: snapshot, now: now)
        let gateState = evalGateStatePermit(snapshot: snapshot, ignoreLock: ignoreLockForRecovery, now: now)
        let gateCLI = configurable(.gateCLIEnv, evalGateCLIEnv(policy: policy, snapshot: snapshot, now: now))
        checks.append(contentsOf: [gateProc, gateState, gateCLI])

        if !snapshot.timedOutChecks.isEmpty {
            checks = checks.map { item in
                guard snapshot.timedOutChecks.contains(item.id) else { return item }
                var meta = item.metadata
                meta["timedOut"] = "true"
                return AuditCheckResult(
                    id: item.id,
                    enforcement: item.enforcement,
                    status: .unknown,
                    summary: "检测超时，结果未知",
                    detail: "本次未取得结果，请在网络恢复后重新检测。",
                    metadata: meta,
                    nicDNSDetails: item.nicDNSDetails,
                    checkedAt: now,
                    fromCache: false
                )
            }
        }

        let l1 = aggregateRuntime(settings: settings, snapshot: snapshot, checks: checks, freshExit: freshExit)
        let l2 = aggregateLaunch(l1Decision: l1, checks: snapshot.blockingOnly ? checks.filter(\.isBlockingStrategy) : checks)

        let claudeExit = snapshot.consistency?.claude.value
        let cfExit = snapshot.consistency?.cloudflare.value
        let intel = snapshot.intelligence?.value
        let displayedScores: (trust: Double?, risk: Double?) = {
            guard let intel else { return (nil, nil) }
            let restricted = RestrictedRegions.isRestricted(ip: claudeExit?.ip ?? freshExit?.ip ?? intel.ip,
                                                            countryCode: intel.countryCode ?? claudeExit?.country ?? freshExit?.country)
            if intel.providerKind == .netCoffee || intel.trustScore != nil {
                return (restricted ? 0 : intel.trustScore, intel.riskScore)
            }
            return (nil, restricted ? 100 : intel.riskScore)
        }()

        let fingerprint = snapshot.configFingerprint.isEmpty ? settings.configFingerprint() : snapshot.configFingerprint
        return AuditReport(
            configFingerprint: fingerprint,
            transport: snapshot.transport,
            completedAt: now,
            tier: snapshot.isCompleteL2 ? .l2 : .l1,
            isCompleteL2: snapshot.isCompleteL2,
            inspectedChecks: snapshot.inspectedChecks,
            exitIP: claudeExit?.ip ?? freshExit?.ip,
            exitCountry: claudeExit?.country ?? freshExit?.country,
            domesticIP: snapshot.consistency?.domesticIP,
            cloudflareExit: cfExit,
            claudeExit: claudeExit,
            trustScore: displayedScores.trust,
            riskScore: displayedScores.risk,
            providerName: intel?.providerName,
            checks: checks,
            l1Decision: l1,
            l2Decision: l2
        )
    }

    // MARK: - Aggregation

    private static func aggregateRuntime(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                         checks: [AuditCheckResult], freshExit: ExitObservation?) -> Decision {
        let fixedFailures = checks.filter { $0.enforcement.isHard && $0.status == .fail }
        for id in [CheckID.netTransport, .netPathStability, .egressRestricted, .egressIPPin, .egressCountry, .gateStatePermit] {
            if id == .gateStatePermit && snapshot.statePermit.permitFingerprintMatches && snapshot.statePermit.savingError == nil { continue }
            if let failure = fixedFailures.first(where: { $0.id == id }) { return .trip(failure.summary) }
        }
        let failures = checks.filter { $0.enforcement == .configurable(.block) && $0.status == .fail }
        if let failure = failures.first(where: { $0.id != .egressEcosystem || snapshot.consecutiveEcosystemFailures >= 2 }) {
            return .trip("\(failure.id.title)：\(failure.summary)")
        }
        if let error = settings.validationError { return .wait(error) }
        if let pending = checks.first(where: {
            [.netTransport, .netPathStability, .gateStatePermit, .gateProcessIntegrity].contains($0.id) && $0.isBlocking
        }) { return .wait(pending.summary) }
        guard freshExit != nil else {
            if case .unknown(let reason) = snapshot.exit { return .wait(reason) }
            return .wait("出口信息已过期，等待重新检测。")
        }
        if let first = failures.first { return .warn(first.summary) }
        if !snapshot.blockingOnly, let churn = checks.first(where: { $0.id == .egressIPChurn && $0.status == .fail }) {
            return .warn(churn.summary)
        }
        return .allow
    }

    private static func aggregateLaunch(l1Decision: Decision, checks: [AuditCheckResult]) -> Decision {
        switch l1Decision {
        case .trip(let reason): return .trip(reason)
        case .wait(let reason): return .wait(reason)
        case .allow, .warn: break
        }
        if let check = checks.first(where: \.isBlocking) {
            return .wait("\(check.id.title)：\(check.summary)")
        }
        if case .warn(let reason) = l1Decision { return .warn(reason) }
        if let warning = checks.first(where: { $0.status == .fail || $0.status == .warn || $0.status == .unknown }) {
            return .warn("\(warning.id.title)：\(warning.summary)")
        }
        return .allow
    }

    // MARK: - Helpers

    private static func freshExitObservation(_ exit: ExitHealth, now: Date) -> ExitObservation? {
        guard case .known(let obs) = exit, obs.isFresh(at: now) else { return nil }
        return obs
    }

    // MARK: - Domain 1: Network

    private static func evalNetTransport(snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        switch snapshot.local {
        case .healthy(let iface):
            return AuditCheckResult(
                id: .netTransport,
                enforcement: .hard,
                status: .pass,
                summary: "网络连接已确认 · \(iface)",
                detail: "已确认访问 Claude 所需站点的代理或隧道连接。",
                checkedAt: now
            )
        case .unsafe(let reason):
            return AuditCheckResult(
                id: .netTransport,
                enforcement: .hard,
                status: .fail,
                summary: reason,
                checkedAt: now
            )
        case .unknown(let reason):
            return AuditCheckResult(
                id: .netTransport,
                enforcement: .hard,
                status: .unknown,
                summary: reason,
                checkedAt: now
            )
        }
    }

    private static func evalNetPathStability(snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        if snapshot.verifyingTransportSwitch {
            return AuditCheckResult(id: .netPathStability, enforcement: .hard, status: .unknown,
                                    summary: "系统代理已切换，正在确认是否有运行中的 Claude。", checkedAt: now)
        }
        if let current = snapshot.transport, let last = snapshot.lastConfirmedTransport {
            if current.requiresProcessRestart(after: last) {
                return AuditCheckResult(
                    id: .netPathStability,
                    enforcement: .hard,
                    status: .fail,
                    summary: "系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。",
                    detail: "之前：\(last.summary)，现在：\(current.summary)",
                    checkedAt: now
                )
            }
            if current != last {
                return AuditCheckResult(
                    id: .netPathStability,
                    enforcement: .hard,
                    status: .warn,
                    summary: "隧道连接已更新，正在重新检测出口。",
                    detail: "先前：\(last.summary)；当前：\(current.summary)",
                    checkedAt: now
                )
            }
            return AuditCheckResult(
                id: .netPathStability,
                enforcement: .hard,
                status: .pass,
                summary: "网络连接稳定",
                checkedAt: now
            )
        }
        if case .healthy = snapshot.local {
            return AuditCheckResult(
                id: .netPathStability,
                enforcement: .hard,
                status: .pass,
                summary: "已确认当前网络连接",
                checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .netPathStability,
            enforcement: .hard,
            status: .unknown,
            summary: "网络连接待检测",
            checkedAt: now
        )
    }

    // MARK: - Domain 2: Egress

    private static func evaluateRoutes(_ id: CheckID, routes: [ExitObservation?], primary: ExitObservation?,
                                       now: Date, pass: String, violation: (ExitObservation) -> String?) -> AuditCheckResult {
        let metadata = primary.map { ["exitIP": $0.ip, "country": $0.country] } ?? [:]
        for (site, route) in zip(["Cloudflare", "Claude", "当前"], routes + [primary]) {
            if let route, let reason = violation(route) {
                return AuditCheckResult(id: id, enforcement: .hard, status: .fail, summary: "\(site) · \(reason)", metadata: metadata, checkedAt: now)
            }
        }
        guard routes.allSatisfy({ $0 != nil }) else {
            return AuditCheckResult(id: id, enforcement: .hard, status: .unknown, summary: "出口待检测", metadata: metadata, checkedAt: now)
        }
        return AuditCheckResult(id: id, enforcement: .hard, status: .pass, summary: pass, metadata: metadata, checkedAt: now)
    }

    private static func evalEgressConsistency(settings: MoriSettings,
                                              snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        let enforcement = settings.auditPolicy.enforcement(for: .egressConsistency)
        guard let pair = snapshot.consistency, let cf = pair.cloudflare.value, let cl = pair.claude.value,
              freshExitObservation(.known(cf), now: now) != nil, freshExitObservation(.known(cl), now: now) != nil else {
            return AuditCheckResult(id: .egressConsistency, enforcement: enforcement, status: .unknown,
                                    summary: "等待确认 Cloudflare 与 Claude 的出口 IP。", checkedAt: now)
        }
        let equal = IPAddress.normalized(cf.ip) == IPAddress.normalized(cl.ip)
        return AuditCheckResult(id: .egressConsistency, enforcement: enforcement, status: equal ? .pass : .fail,
                                summary: equal ? "Cloudflare 与 Claude 出口 IP 一致" : "Cloudflare 与 Claude 的出口 IP 不同。",
                                metadata: ["cloudflareIP": cf.ip, "claudeIP": cl.ip], checkedAt: now)
    }

    private static func evalEgressIPChurn(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .egressIPChurn)
        guard let obs = freshExit else {
            return AuditCheckResult(id: .egressIPChurn, enforcement: enf, status: .unknown,
                                    summary: "Claude 出口待检测", checkedAt: now)
        }
        let changed = !snapshot.confirmCurrentIPAsBaselineForRecovery && (snapshot.previousIP.map { IPAddress.normalized($0) != IPAddress.normalized(obs.ip) } ?? false)
        let distinct48h = max(snapshot.distinctIPCount48h, 1)
        let meta = ["distinct48h": String(distinct48h), "changed": changed ? "true" : "false"]
        if distinct48h >= 3 || changed {
            var parts: [String] = []
            if changed { parts.append("出口 IP 较上次发生变化") }
            if distinct48h >= 3 { parts.append("近 48 小时已使用 \(distinct48h) 个不同出口 IP，建议固定节点") }
            return AuditCheckResult(
                id: .egressIPChurn, enforcement: enf, status: changed ? .fail : .warn,
                summary: parts.joined(separator: "；"),
                detail: "可在「最近出口记录」查看近期使用的地址。",
                metadata: meta, checkedAt: now
            )
        }
        let summary = snapshot.previousIP == nil ? "首次记录出口 IP" : "出口 IP 稳定（近 48 小时内 \(distinct48h) 个 IP）"
        return AuditCheckResult(
            id: .egressIPChurn, enforcement: enf, status: .pass,
            summary: summary,
            metadata: meta, checkedAt: now
        )
    }

    private static func evalEgressEcosystem(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                            now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .egressEcosystem)
        let cached = snapshot.cachedChecks.contains(.egressEcosystem)
        guard let eco = snapshot.ecosystem, !eco.endpoints.isEmpty else {
            return AuditCheckResult(
                id: .egressEcosystem, enforcement: enf, status: .unknown,
                summary: "待检测",
                checkedAt: now, fromCache: cached
            )
        }
        var meta: [String: String] = [:]
        var detailLines: [String] = []
        for ep in eco.endpoints {
            let statusDesc = ep.reachable == true ? "可连接 · \(ep.milliseconds) ms" : (ep.error ?? "不可达")
            meta[ep.host] = statusDesc
            detailLines.append("\(ep.host)：\(statusDesc)")
        }
        if let indicator = eco.serviceIndicator {
            meta["serviceIndicator"] = indicator
            detailLines.append("官方服务状态：\(serviceIndicatorLabel(indicator))")
        } else if let err = eco.serviceError {
            detailLines.append("官方服务状态：\(err)")
        }
        let failed = eco.endpoints.filter { $0.reachable == false }
        if !failed.isEmpty {
            return AuditCheckResult(
                id: .egressEcosystem, enforcement: enf, status: .fail,
                summary: "\(failed.map(\.host).joined(separator: "、")) 无法连接",
                detail: detailLines.joined(separator: "\n"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if let pending = eco.endpoints.first(where: { $0.reachable == nil }) {
            return AuditCheckResult(id: .egressEcosystem, enforcement: enf, status: .unknown,
                                    summary: "\(pending.host) 连通性待确认", detail: detailLines.joined(separator: "\n"),
                                    metadata: meta, checkedAt: now, fromCache: cached)
        }
        let slow = eco.endpoints.filter { $0.milliseconds >= 500 }
        let degraded = eco.serviceIndicator != nil && eco.serviceIndicator != "none"
        let statusUnavailable = eco.serviceIndicator == nil && eco.serviceError != nil
        if !slow.isEmpty || degraded || statusUnavailable {
            var reasons: [String] = []
            if !slow.isEmpty { reasons.append("延迟较高（\(slow.map { "\($0.host) \($0.milliseconds) ms" }.joined(separator: "、"))）") }
            if let indicator = eco.serviceIndicator, indicator != "none" {
                reasons.append("官方状态：\(serviceIndicatorLabel(indicator))")
            } else if let err = eco.serviceError {
                reasons.append("官方状态未确认（\(err)）")
            }
            return AuditCheckResult(
                id: .egressEcosystem, enforcement: enf, status: .warn,
                summary: reasons.joined(separator: "；"),
                detail: detailLines.joined(separator: "\n"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        let maxMS = eco.endpoints.map(\.milliseconds).max() ?? 0
        return AuditCheckResult(
            id: .egressEcosystem, enforcement: enf, status: .pass,
            summary: "全部 \(eco.endpoints.count) 个站点可连接（最高延迟 \(maxMS) ms）",
            detail: detailLines.joined(separator: "\n"),
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func serviceIndicatorLabel(_ indicator: String) -> String {
        switch indicator {
        case "none": return "全部服务正常"
        case "minor": return "轻微故障"
        case "major": return "重大故障"
        case "critical": return "严重故障"
        case "maintenance": return "维护中"
        default: return "服务状态待确认"
        }
    }

    // MARK: - Domain 3: IP Intelligence

    private static func evalIPTrustScore(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                         freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        let enf = policy.enforcement(for: .ipTrustScore)
        let cached = snapshot.cachedChecks.contains(.ipTrustScore)
        if policy.providerKind == .disabled {
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "IP 信誉服务已关闭", checkedAt: now, fromCache: cached)
        }
        guard let outcome = snapshot.intelligence else {
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        case .failure(let err):
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "无法获取评分：\(err)", checkedAt: now, fromCache: cached)
        case .success(let data):
            let activeIP = snapshot.consistency?.claude.value?.ip ?? freshExit?.ip ?? data.ip
            let activeCountry = data.countryCode ?? snapshot.consistency?.claude.value?.country ?? freshExit?.country
            if let reason = RestrictedRegions.restrictionReason(ip: activeIP, countryCode: activeCountry) {
                let usesTrustScale = (data.providerKind == .netCoffee || data.trustScore != nil)
                let summary = usesTrustScale ? "受限地区，信任分强制为 0" : "受限地区，风险分强制为 100"
                let meta: [String: String] = usesTrustScale
                    ? ["provider": data.providerName, "score": "0"]
                    : ["provider": data.providerName, "riskScore": "100"]
                return AuditCheckResult(
                    id: .ipTrustScore, enforcement: enf, status: .fail,
                    summary: summary,
                    detail: reason,
                    metadata: meta,
                    checkedAt: now, fromCache: cached
                )
            }
            switch data.providerKind {
            case .netCoffee:
                guard let score = data.trustScore else {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                            summary: "Net.Coffee 未返回信任分", metadata: ["provider": data.providerName],
                                            checkedAt: now, fromCache: cached)
                }
                let formatted = String(format: "%.0f", score)
                let meta = ["provider": data.providerName, "score": formatted]
                if score >= 80 {
                    let label = score >= 95 ? "极佳" : "纯净"
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .pass,
                                            summary: "信任分 \(formatted) · \(label)",
                                            detail: "来自 \(data.providerName)（80 分及以上通过，25–79 分提醒，低于 25 分失败）",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                } else if score >= 25 {
                    let label = score >= 50 ? "良好" : "一般"
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .warn,
                                            summary: "信任分 \(formatted) · \(label)",
                                            detail: "该 IP 存在一定风险（来源：\(data.providerName)）。",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                } else {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .fail,
                                            summary: "信任分 \(formatted) · 可疑",
                                            detail: "该 IP 风险极高（来源：\(data.providerName)）。",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                }
            case .customHTTPS:
                guard let risk = data.riskScore else {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                            summary: "自定义信誉服务未返回风险分",
                                            metadata: ["provider": data.providerName],
                                            checkedAt: now, fromCache: cached)
                }
                let threshold = policy.customReputationThreshold
                let formatted = String(format: "%.1f", risk)
                var meta = ["provider": data.providerName, "riskScore": formatted, "threshold": String(format: "%.0f", threshold)]
                if let lvl = data.riskLevel { meta["riskLevel"] = lvl }
                if risk >= threshold {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .fail,
                                            summary: "风险分 \(formatted) 达到阈值 \(String(format: "%.0f", threshold))",
                                            detail: "来源：\(data.providerName)" + (data.riskLevel.map { " · 等级 \($0)" } ?? ""),
                                            metadata: meta, checkedAt: now, fromCache: cached)
                }
                return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .pass,
                                        summary: "风险分 \(formatted) 低于阈值 \(String(format: "%.0f", threshold))",
                                        detail: "来源：\(data.providerName)" + (data.riskLevel.map { " · 等级 \($0)" } ?? ""),
                                        metadata: meta, checkedAt: now, fromCache: cached)
            case .localIP2Proxy:
                guard let risk = data.riskScore else {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                            summary: "本地信誉库没有提供风险分",
                                            detail: "请选择包含风险分数据的信誉库。",
                                            metadata: ["provider": data.providerName],
                                            checkedAt: now, fromCache: cached)
                }
                let threshold = policy.customReputationThreshold
                let formatted = String(format: "%.0f", risk)
                let meta = ["provider": data.providerName, "riskScore": formatted]
                if risk >= threshold {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .fail,
                                            summary: "离线风险分 \(formatted) 达到阈值",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                }
                return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .pass,
                                        summary: "离线风险分 \(formatted) 正常",
                                        metadata: meta, checkedAt: now, fromCache: cached)
            case .disabled:
                return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                        summary: "IP 信誉服务已关闭", checkedAt: now, fromCache: cached)
            }
        }
    }

    private static func evalIPRiskFlags(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                        now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .ipRiskFlags)
        let cached = snapshot.cachedChecks.contains(.ipRiskFlags)
        if policy.providerKind == .disabled {
            return AuditCheckResult(id: .ipRiskFlags, enforcement: enf, status: .unknown,
                                    summary: "IP 信誉服务已关闭", checkedAt: now, fromCache: cached)
        }
        guard case .success(let data) = snapshot.intelligence else {
            let err = snapshot.intelligence?.error ?? "待检测"
            return AuditCheckResult(id: .ipRiskFlags, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now, fromCache: cached)
        }
        var meta: [String: String] = ["provider": data.providerName]
        func describe(_ v: Bool?) -> String { v.map { $0 ? "是" : "否" } ?? "未知" }
        meta["vpn"] = describe(data.isVPN)
        meta["proxy"] = describe(data.isProxy)
        meta["tor"] = describe(data.isTor)
        meta["crawler"] = describe(data.isCrawler)
        meta["abuser"] = describe(data.isAbuser)
        if let bl = data.blacklistCount { meta["blacklist"] = String(bl) }
        if let pt = data.proxyType, !pt.isEmpty { meta["proxyType"] = pt }

        var hits: [String] = []
        if data.isVPN == true { hits.append("VPN") }
        if data.isProxy == true { hits.append("代理") }
        if data.isTor == true { hits.append("Tor") }
        if data.isCrawler == true { hits.append("爬虫") }
        if data.isAbuser == true { hits.append("滥用记录") }
        if let bl = data.blacklistCount, bl >= 1 { hits.append("风险名单命中 \(bl) 次") }
        if !hits.isEmpty {
            return AuditCheckResult(
                id: .ipRiskFlags, enforcement: enf, status: .fail,
                summary: "命中风险标记：\(hits.joined(separator: "、"))",
                detail: "来自 \(data.providerName)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        // Fail-closed on missing key fields: never treat missing fields as clean.
        let missingFields: Bool
        switch data.providerKind {
        case .netCoffee:
            missingFields = (data.isVPN == nil || data.isProxy == nil || data.isTor == nil
                             || data.isCrawler == nil || data.isAbuser == nil)
        case .customHTTPS:
            missingFields = (data.isVPN == nil || data.isProxy == nil || data.isTor == nil || data.blacklistCount == nil)
        case .localIP2Proxy:
            missingFields = (data.isVPN == nil || data.isProxy == nil || data.isTor == nil)
        case .disabled:
            missingFields = true
        }
        if missingFields {
            return AuditCheckResult(
                id: .ipRiskFlags, enforcement: enf, status: .unknown,
                summary: "信誉服务返回的风险信息不完整，暂时无法确认",
                detail: "来自 \(data.providerName)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .ipRiskFlags, enforcement: enf, status: .pass,
            summary: "未检出 VPN、代理、Tor、滥用或风险名单标记",
            detail: "来自 \(data.providerName)",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func evalIPNetworkType(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .ipNetworkType)
        let cached = snapshot.cachedChecks.contains(.ipNetworkType)
        guard case .success(let data) = snapshot.intelligence else {
            let err = policy.providerKind == .disabled
                ? "IP 信誉服务已关闭"
                : (snapshot.intelligence?.error ?? "待检测")
            return AuditCheckResult(id: .ipNetworkType, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now, fromCache: cached)
        }
        var meta: [String: String] = ["provider": data.providerName]
        if let asn = data.asn { meta["asn"] = "AS\(asn)" }
        if let org = data.organization, !org.isEmpty { meta["organization"] = org }
        if let isp = data.isp, !isp.isEmpty { meta["isp"] = isp }
        if let cidr = data.cidr, !cidr.isEmpty { meta["cidr"] = cidr }
        if let usage = data.usageType, !usage.isEmpty { meta["usageType"] = usage }
        if let src = data.asnSource, !src.isEmpty { meta["asnSource"] = src }
        if let country = data.country, !country.isEmpty { meta["country"] = country }
        if let city = data.city, !city.isEmpty { meta["city"] = city }

        let orgLine = data.organization ?? data.isp ?? ""

        if data.isDatacenter == true {
            meta["networkType"] = "datacenter"
            return AuditCheckResult(
                id: .ipNetworkType, enforcement: enf, status: .warn,
                summary: "机房 IP" + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
                detail: "该出口被识别为机房 IP。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if data.isResidential == true || data.isDatacenter == false {
            let isResidential = data.isResidential == true
            meta["networkType"] = isResidential ? "residential" : "nonDatacenter"
            let classification = isResidential ? "住宅 IP" : "非机房 IP"
            return AuditCheckResult(
                id: .ipNetworkType, enforcement: enf, status: .pass,
                summary: classification + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .ipNetworkType, enforcement: enf, status: .unknown,
            summary: "暂时无法判断网络类型" + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    // MARK: - Domain 4: Leak Protection

    private static func evalLeakIPv6(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                     now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .leakIPv6)
        guard let obs = snapshot.ipv6 else {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now)
        }
        if let err = obs.inspectionError {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now)
        }
        guard !obs.activeServices.isEmpty else {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: "未检测到活跃网卡，暂时无法确认 IPv6 是否直连", checkedAt: now)
        }
        if obs.activeServices.contains(where: { $0.ipv6Enabled == nil }) {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: "部分活跃网络服务的 IPv6 状态未能读取。", checkedAt: now)
        }
        var hazards: [String] = []
        let enabledServices = obs.activeServices.filter { $0.ipv6Enabled == true }.map(\.name)
        if !enabledServices.isEmpty {
            hazards.append("活跃服务未关闭 IPv6：\(enabledServices.joined(separator: "、"))")
        }
        let nonTunnelGlobal = obs.globalIPv6Interfaces.filter { !LocalInspector.isTunnel($0) }
        if !nonTunnelGlobal.isEmpty {
            hazards.append("网卡 \(nonTunnelGlobal.joined(separator: "、")) 分配了公网 IPv6 地址，可能绕过代理")
        }
        if let routeIface = obs.defaultIPv6RouteInterface, !routeIface.isEmpty, !LocalInspector.isTunnel(routeIface) {
            hazards.append("公网 IPv6 路由经由非隧道网卡 \(routeIface)")
        }
        var meta = ["activeServices": obs.activeServices.map(\.name).joined(separator: ", ")]
        if let routeIface = obs.defaultIPv6RouteInterface { meta["ipv6Route"] = routeIface }
        if !hazards.isEmpty {
            return AuditCheckResult(
                id: .leakIPv6, enforcement: enf, status: .fail,
                summary: hazards.joined(separator: "；"),
                detail: "IPv6 直连可能绕过代理或隧道并暴露真实地址。",
                metadata: meta, checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .leakIPv6, enforcement: enf, status: .pass,
            summary: "已检查 \(obs.activeServices.count) 个活跃网络连接，未发现 IPv6 直连",
            metadata: meta, checkedAt: now
        )
    }

    private static func evalLeakNICDNS(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                       now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .leakNICDNS)
        guard let obs = snapshot.nicDNS else {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now)
        }
        if let err = obs.inspectionError {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now)
        }
        guard !obs.services.isEmpty else {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: "未找到可检查的网卡，请确认网络连接", checkedAt: now)
        }

        let transportHealthy: Bool = {
            if case .healthy = snapshot.local { return true }
            return false
        }()
        let allowedSet = Set(policy.allowedNICDNS.compactMap(IPAddress.normalized))

        func classifySingleDNS(_ raw: String) -> (CheckStatus, String) {
            guard let norm = IPAddress.normalized(raw) else {
                return (.unknown, "无效 DNS 地址（\(raw)）")
            }
            if RestrictedRegions.isChineseDNSResolver(norm) {
                return (.fail, "命中中国大陆 DNS（\(norm)）")
            }
            if isLoopbackOrFakeIP(norm) {
                return transportHealthy
                    ? (.pass, "本机代理 DNS（\(norm)）")
                    : (.warn, "本机代理 DNS（\(norm)），但代理尚未连通")
            }
            if isPrivateOrLinkLocalIP(norm) {
                return (.fail, "私网或路由器 DNS（\(norm)）")
            }
            if norm.contains(":") {
                return (.fail, "公网 IPv6 DNS（\(norm)）")
            }
            if !allowedSet.isEmpty && !allowedSet.contains(norm) {
                return (.fail, "不在允许的 DNS 列表中（\(norm)）")
            }
            return (.pass, "境外公共 DNS（\(norm)）")
        }

        let deviceCounts = Dictionary(grouping: obs.services, by: \.device).mapValues(\.count)
        var details: [PhysicalNICDNSDetail] = []
        details.reserveCapacity(obs.services.count)

        for nic in obs.services {
            let uniqueID: String
            if deviceCounts[nic.device, default: 0] > 1 {
                let hex = nic.serviceName.utf8.map { String(format: "%02x", $0) }.joined()
                uniqueID = "\(nic.device)-\(hex)"
            } else {
                uniqueID = nic.device
            }
            var effective: [String] = []
            var seen: Set<String> = []
            for addr in nic.staticDNS + nic.scopedLiveDNS {
                if let norm = IPAddress.normalized(addr), seen.insert(norm).inserted {
                    effective.append(norm)
                }
            }

            let status: CheckStatus
            let reason: String
            switch nic.state {
            case .disabled:
                status = .skip
                reason = "此网卡已停用"
            case .disconnected:
                if nic.staticDNSReadFailed {
                    status = .unknown
                    reason = "无法读取未连接备用卡静态 DNS"
                } else if nic.staticDNS.isEmpty {
                    status = .warn
                    reason = "备用网卡会自动获取 DNS，接入网络后可能使用路由器或国内的 DNS。"
                } else {
                    let evaluated = nic.staticDNS.map(classifySingleDNS)
                    if let bad = evaluated.first(where: { $0.0 == .fail }) {
                        // Disconnected standby NIC with static CN DNS => warn (active NIC => fail)
                        status = .warn
                        reason = "未连接备用网卡静态配置存在风险：\(bad.1)"
                    } else if let w = evaluated.first(where: { $0.0 == .warn }) {
                        status = .warn
                        reason = "未连接备用网卡：\(w.1)"
                    } else {
                        status = .pass
                        reason = "未连接备用网卡已静态配置境外 DNS"
                    }
                }
            case .active:
                if nic.staticDNSReadFailed {
                    status = .unknown
                    reason = "无法读取活跃网卡 DNS 配置"
                } else if effective.isEmpty {
                    status = .fail
                    reason = "活跃网卡的自动 DNS 尚未确认。"
                } else {
                    let evaluated = effective.map(classifySingleDNS)
                    if let f = evaluated.first(where: { $0.0 == .fail }) {
                        status = .fail
                        reason = f.1
                    } else if let u = evaluated.first(where: { $0.0 == .unknown }) {
                        status = .unknown
                        reason = u.1
                    } else if let w = evaluated.first(where: { $0.0 == .warn }) {
                        status = .warn
                        reason = w.1
                    } else {
                        let sourceTag = nic.staticDNS.isEmpty ? "自动获取的 DNS" : "静态配置"
                        status = .pass
                        reason = "\(sourceTag)安全（\(effective.joined(separator: ", "))）"
                    }
                }
            }

            details.append(PhysicalNICDNSDetail(
                id: uniqueID,
                serviceName: nic.serviceName,
                hardwarePort: nic.hardwarePort,
                device: nic.device,
                priority: nic.priority,
                state: nic.state,
                staticDNS: nic.staticDNS,
                scopedLiveDNS: nic.scopedLiveDNS,
                effectiveDNS: effective,
                status: status,
                reason: reason
            ))
        }

        let activeDetails = details.filter { $0.state == .active }
        let standbyDetails = details.filter { $0.state == .disconnected }
        let supplementalCN = obs.unexpectedSupplementalResolvers.contains(where: { RestrictedRegions.isChineseDNSResolver($0) })

        let overall: CheckStatus
        let summary: String
        if let activeFail = activeDetails.first(where: { $0.status == .fail }) {
            overall = .fail
            summary = "活跃网卡 \(activeFail.serviceName)（\(activeFail.device)）：\(activeFail.reason)"
        } else if supplementalCN {
            overall = .fail
            summary = "发现额外的 DNS 设置指向国内服务器"
        } else if let activeUnknown = activeDetails.first(where: { $0.status == .unknown }) {
            overall = .unknown
            summary = "活跃网卡 \(activeUnknown.serviceName)（\(activeUnknown.device)）：\(activeUnknown.reason)"
        } else if let activeWarn = activeDetails.first(where: { $0.status == .warn }) {
            overall = .warn
            summary = "活跃网卡 \(activeWarn.serviceName)（\(activeWarn.device)）：\(activeWarn.reason)"
        } else if let standbyWarn = standbyDetails.first(where: { $0.status == .warn || $0.status == .unknown }) {
            overall = .warn
            summary = "备用网卡 \(standbyWarn.serviceName)（\(standbyWarn.device)）：\(standbyWarn.reason)"
        } else if !obs.unexpectedSupplementalResolvers.isEmpty {
            overall = .warn
            summary = "发现无法确认用途的额外 DNS 设置（\(obs.unexpectedSupplementalResolvers.count) 项）"
        } else if activeDetails.isEmpty {
            overall = .unknown
            summary = "未检测到活跃网卡（全部已停用或未连接），无法确认当前出口 DNS（共检查 \(details.count) 块网卡）"
        } else {
            overall = .pass
            summary = "\(activeDetails.count) 块活跃网卡的 DNS 均安全（共检查 \(details.count) 块网卡）"
        }

        let meta = [
            "nicCount": String(details.count),
            "activeCount": String(activeDetails.count),
        ]
        return AuditCheckResult(
            id: .leakNICDNS,
            enforcement: enf,
            status: overall,
            summary: summary,
            detail: "已检查各网卡的静态 DNS 与当前生效的 DNS。",
            metadata: meta,
            nicDNSDetails: details,
            checkedAt: now
        )
    }

    private static func isLoopbackOrFakeIP(_ normalized: String) -> Bool {
        if normalized == "::1" { return true }
        if let v4 = OfflineCNIPv4.parseIPv4(normalized) {
            if (v4 >> 24) == 127 { return true } // 127.0.0.0/8
            if (v4 >> 17) == (0xc612_0000 >> 17) { return true } // 198.18.0.0/15
        }
        return false
    }

    private static func isPrivateOrLinkLocalIP(_ normalized: String) -> Bool {
        if isLoopbackOrFakeIP(normalized) { return false }
        return IPAddress.isSafeLocalBypass(normalized)
    }

    private static func evalLeakDNS(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                    now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .leakDNS)
        let cached = snapshot.cachedChecks.contains(.leakDNS)
        guard let outcome = snapshot.dnsLeak else {
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        case .failure(let err):
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "DNS 出口探测失败：\(err)", checkedAt: now, fromCache: cached)
        case .success(let obs):
            guard let first = obs.resolvers.first else {
                return AuditCheckResult(
                    id: .leakDNS, enforcement: enf, status: .warn,
                    summary: "DNS 加密或未暴露出口",
                    detail: "没有取得 DNS 出口地址，暂时无法判断是否泄露。",
                    metadata: ["resolverCount": "0"], checkedAt: now, fromCache: cached
                )
            }
            // This check compares the DNS region with Claude's exit. The fixed
            // egress restrictions and local network adapter checks are independent.
            let claude = snapshot.consistency == nil ? freshExitObservation(snapshot.exit, now: now) : snapshot.consistency?.claude.value
            let claudeInChina: Bool
            if let risk = snapshot.intelligence?.value, risk.providerKind == .netCoffee,
               let ip = risk.ip.flatMap(IPAddress.normalized), ip == claude.flatMap({ IPAddress.normalized($0.ip) }),
               let country = risk.country, !country.isEmpty {
                claudeInChina = country.lowercased().contains("china") || country.contains("中国")
            } else {
                claudeInChina = claude?.country.uppercased() == "CN"
            }
            let leak = claudeInChina ? nil : obs.resolvers.first { $0.regionCode == "CN" }
            let unresolved = obs.resolvers.filter { $0.regionCode == nil }
            var meta = ["resolverCount": String(obs.resolverCount)]
            var details = unresolved.map { resolver in
                let reason = resolver.lookupError ?? "未返回有效地区码"
                return "地区待确认 · \(resolver.ip)（\(reason)）"
            }
            if !unresolved.isEmpty {
                meta["unresolvedCount"] = String(unresolved.count)
                if leak == nil {
                    return AuditCheckResult(
                        id: .leakDNS, enforcement: enf,
                        status: unresolved.count == obs.resolvers.count ? .unknown : .warn,
                        summary: "\(unresolved.count)/\(obs.resolverCount) 个 DNS 出口的地区待确认",
                        detail: details.joined(separator: "\n"), metadata: meta, checkedAt: now, fromCache: cached
                    )
                }
            }
            let displayed = leak ?? first
            meta["resolverIPs"] = displayed.ip
            meta["resolverCountries"] = displayed.regionCode
            meta["isp"] = displayed.isp
            if let country = displayed.regionCode { details.insert("DNS 出口地区：\(country)", at: 0) }
            return AuditCheckResult(
                id: .leakDNS, enforcement: enf, status: leak == nil ? .pass : .fail,
                summary: leak == nil ? "未检测到泄露" : "可能泄露 · 检测到中国大陆 DNS",
                detail: details.joined(separator: "\n"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
    }

    private static func evalLeakWebRTCUDP(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .leakWebRTCUDP)
        let cached = snapshot.cachedChecks.contains(.leakWebRTCUDP)
        if snapshot.usesManualUDP, snapshot.stun?.mode != .forcedSystemHTTPS,
           !snapshot.timedOutChecks.contains(.leakWebRTCUDP) {
            let last = snapshot.lastManualUDPTest
            let currentIP = snapshot.consistency?.claude.value?.ip
            let samePath = last?.isHistorical == false && last?.transport == snapshot.transport
            if let last, samePath, last.exitIP == currentIP {
                let result = last.result
                return AuditCheckResult(id: .leakWebRTCUDP, enforcement: enf, status: result.status,
                                        summary: result.summary, detail: result.detail, metadata: result.metadata,
                                        checkedAt: result.checkedAt, fromCache: true)
            }
            let summary: String
            if last == nil { summary = "等待手动测试 UDP" }
            else if samePath && currentIP == nil { summary = "等待确认 Claude 出口，已保留上次 UDP 结果" }
            else { summary = "网络或出口已变化，请手动复测 UDP" }
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .skip, summary: summary,
                detail: last.map { "上次结果仅供参考 · \($0.result.summary)" } ?? "",
                metadata: ["mode": STUNExecutionMode.skippedSystemHTTPS.rawValue],
                checkedAt: now
            )
        }
        guard let stun = snapshot.stun else {
            return AuditCheckResult(id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        }
        if stun.mode == .skippedNoTransport {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                summary: stun.error ?? "确认网络连接后才能测试 UDP",
                detail: "确认代理或隧道连接后可重新检测。",
                metadata: ["mode": stun.mode.rawValue],
                checkedAt: now, fromCache: cached
            )
        }
        let publicIPs = stun.mappedIPs.compactMap(IPAddress.normalized).filter(IPAddress.isPublic)
        var meta: [String: String] = [
            "mode": stun.mode.rawValue,
            "respondedServers": stun.respondedServers.joined(separator: ", "),
        ]
        if !publicIPs.isEmpty { meta["mappedIPs"] = publicIPs.joined(separator: ", ") }

        if let err = stun.error, publicIPs.isEmpty {
            return AuditCheckResult(id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                                    summary: "UDP 测试失败：\(err)", metadata: meta, checkedAt: now, fromCache: cached)
        }
        if publicIPs.isEmpty {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .warn,
                summary: "UDP 测试无响应，泄露风险待确认",
                detail: "UDP 测试未收到回应，暂时无法确认出口地址",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        let refIP = snapshot.consistency?.claude.value.flatMap { freshExitObservation(.known($0), now: now) }.flatMap { IPAddress.normalized($0.ip) }
        let serverNames = stun.respondedServers.map { address in
            switch address.split(separator: ":").first {
            case "stun.miwifi.com": return "小米"
            case "stun.chat.bilibili.com": return "哔哩哔哩"
            case "stun.l.google.com": return "Google"
            case "stun.cloudflare.com": return "Cloudflare"
            default: return address
            }
        }
        if publicIPs.contains(where: { RestrictedRegions.isRestricted(ip: $0) }) {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .fail,
                summary: "UDP 测试发现受限地区公网 IP，有泄露风险",
                detail: "测试服务器：\(serverNames.joined(separator: "、"))",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        guard let refIP else {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                summary: "已确认 UDP 出口，Claude 出口待检测",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if publicIPs.contains(where: { $0 != refIP }) {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .fail,
                summary: "UDP 与 Claude 的出口 IP 不同，有泄露风险",
                detail: "测试服务器：\(serverNames.joined(separator: "、"))",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .leakWebRTCUDP, enforcement: enf, status: .pass,
            summary: "UDP 出口与 Claude 出口一致",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    // MARK: - Domain 5: Fingerprint

    private static func evalFingerprintTimezone(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                                freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        let enf = policy.enforcement(for: .fpTimezone)
        guard let host = snapshot.hostTimezone else {
            return AuditCheckResult(id: .fpTimezone, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now)
        }
        var meta = [
            "systemTimeZone": host.identifier,
            "systemOffsetMinutes": String(host.offsetMinutes),
        ]
        if let link = host.localtimeLink { meta["localtimeLink"] = link }
        let browser = snapshot.useBrowserForLocalChecks ? snapshot.browserRender?.value : nil
        if let b = browser {
            meta["browserTimeZone"] = b.timeZone
            meta["browserOffsetMinutes"] = String(b.offsetMinutes)
        }
        let hostCanonical = canonicalTimeZoneIdentifier(host.identifier)
        let browserCanonical = browser.map { canonicalTimeZoneIdentifier($0.timeZone) }
        let hostIsCN = chinaMainlandTimeZones.contains(host.identifier) || chinaMainlandTimeZones.contains(hostCanonical)
        let browserIsCN = browser.map { chinaMainlandTimeZones.contains($0.timeZone) || chinaMainlandTimeZones.contains(browserCanonical ?? "") } ?? false
        if hostIsCN || browserIsCN {
            var cnSources: [String] = []
            if hostIsCN { cnSources.append("系统 \(host.identifier)") }
            if browserIsCN, let b = browser { cnSources.append("浏览器 \(b.timeZone)") }
            return AuditCheckResult(
                id: .fpTimezone, enforcement: enf, status: .fail,
                summary: "检测到中国大陆时区（\(cnSources.joined(separator: "、"))）",
                detail: "建议将系统时区调整至目标出口地区对应时区。",
                metadata: meta, checkedAt: now
            )
        }
        if let b = browser, !b.timeZone.isEmpty, browserCanonical != hostCanonical {
            return AuditCheckResult(
                id: .fpTimezone, enforcement: enf, status: .fail,
                summary: "系统时区（\(host.identifier)）与浏览器时区（\(b.timeZone)）不一致",
                metadata: meta, checkedAt: now
            )
        }
        let targetCode = (snapshot.intelligence?.value?.countryCode ?? freshExit?.country ?? settings.country).uppercased()
        if let providerTZName = snapshot.intelligence?.value?.timezone, !providerTZName.isEmpty {
            meta["expectedTimeZone"] = providerTZName
            if let expectedTZ = TimeZone(identifier: providerTZName) {
                let expectedOffset = expectedTZ.secondsFromGMT(for: now) / 60
                if abs(expectedOffset - host.offsetMinutes) > 60 {
                    return AuditCheckResult(
                        id: .fpTimezone, enforcement: enf, status: .warn,
                        summary: "系统时区（\(host.identifier)）与目标出口时区（\(providerTZName)）偏移超过 60 分钟",
                        metadata: meta, checkedAt: now
                    )
                }
            }
        } else {
            let candidateNames = multiZoneCountries[targetCode] ?? representativeTimeZones[targetCode].map { [$0] } ?? []
            if let first = candidateNames.first {
                meta["expectedTimeZone"] = candidateNames.count > 1 ? candidateNames.joined(separator: "/") : first
            }
            let candidates = candidateNames.compactMap { name -> (name: String, diff: Int)? in
                guard let tz = TimeZone(identifier: name) else { return nil }
                return (name, abs(tz.secondsFromGMT(for: now) / 60 - host.offsetMinutes))
            }
            if let nearest = candidates.min(by: { $0.diff < $1.diff }), nearest.diff > 60 {
                return AuditCheckResult(
                    id: .fpTimezone, enforcement: enf, status: .warn,
                    summary: "系统时区（\(host.identifier)）与目标地区参考时区（\(nearest.name)）偏移超过 60 分钟",
                    metadata: meta, checkedAt: now
                )
            }
        }
        return AuditCheckResult(
            id: .fpTimezone, enforcement: enf, status: .pass,
            summary: "时区一致（\(host.identifier)）",
            metadata: meta, checkedAt: now
        )
    }

    private static func evalFingerprintLocale(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                              now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        let enf = policy.enforcement(for: .fpLocaleLang)
        guard let host = snapshot.hostLocale else {
            return AuditCheckResult(id: .fpLocaleLang, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now)
        }
        let targetCode = settings.country.uppercased()
        let expected = countryLanguages[targetCode]
        let effectiveClientLang = host.desktopLanguages.first ?? host.systemLanguages.first ?? ""
        let systemPrimary = host.systemLanguages.first ?? ""
        let browser = snapshot.useBrowserForLocalChecks ? snapshot.browserRender?.value : nil
        let browserPrimary = browser?.languages.first
        var meta: [String: String] = [
            "targetCountry": targetCode,
            "systemLanguages": host.systemLanguages.prefix(3).joined(separator: ", "),
        ]
        if let locale = host.appleLocale { meta["appleLocale"] = locale }
        if !host.desktopLanguages.isEmpty {
            meta["desktopLanguages"] = host.desktopLanguages.prefix(3).joined(separator: ", ")
        }
        if let bl = browser?.languages, !bl.isEmpty {
            meta["browserLanguages"] = bl.prefix(3).joined(separator: ", ")
        }

        func isSimplifiedChinese(_ lang: String) -> Bool {
            let lower = lang.lowercased()
            return lower.hasPrefix("zh-hans") || lower == "zh-cn" || lower == "zh_cn"
        }
        func prefix(_ lang: String) -> String {
            lang.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() ?? ""
        }

        var warnings: [String] = []
        let desktopPrimary = host.desktopLanguages.first ?? ""
        let desktopIsZH = !desktopPrimary.isEmpty && isSimplifiedChinese(desktopPrimary)
        let systemIsZH = !systemPrimary.isEmpty && isSimplifiedChinese(systemPrimary)
        if desktopIsZH || systemIsZH {
            var zhSources: [String] = []
            if desktopIsZH { zhSources.append("Claude Desktop \(desktopPrimary)") }
            if systemIsZH { zhSources.append("系统 \(systemPrimary)") }
            warnings.append("检测到简体中文首选语言（\(zhSources.joined(separator: "、"))）")
        } else if let expected {
            if !systemPrimary.isEmpty && !expected.contains(prefix(systemPrimary)) {
                warnings.append("系统首选语言（\(systemPrimary)）与目标地区 \(targetCode) 不符")
            }
            if !desktopPrimary.isEmpty && !expected.contains(prefix(desktopPrimary)) {
                warnings.append("Claude Desktop 首选语言（\(effectiveClientLang)）与目标地区 \(targetCode) 常用语言（\(expected.joined(separator: "/"))）不符")
            }
            if let bp = browserPrimary, !bp.isEmpty, !expected.contains(prefix(bp)) {
                warnings.append("浏览器语言（\(bp)）与目标地区 \(targetCode) 不符")
            }
        } else {
            return AuditCheckResult(
                id: .fpLocaleLang, enforcement: enf, status: .unknown,
                summary: "暂不支持核对 \(targetCode) 的常用语言",
                metadata: meta, checkedAt: now
            )
        }
        if !warnings.isEmpty {
            return AuditCheckResult(
                id: .fpLocaleLang, enforcement: enf, status: .fail,
                summary: warnings.joined(separator: "；"),
                metadata: meta, checkedAt: now
            )
        }
        guard !effectiveClientLang.isEmpty else {
            return AuditCheckResult(id: .fpLocaleLang, enforcement: enf, status: .unknown,
                                    summary: "未能读取首选语言", metadata: meta, checkedAt: now)
        }
        let display = effectiveClientLang
        return AuditCheckResult(
            id: .fpLocaleLang, enforcement: enf, status: .pass,
            summary: "地区与语言符合目标 \(targetCode)（\(display)）",
            metadata: meta, checkedAt: now
        )
    }

    private static func evalFingerprintHostDevice(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                                  now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .fpHostDevice)
        let cached = snapshot.cachedChecks.contains(.fpHostDevice)
        guard let dev = snapshot.hostDevice else {
            return AuditCheckResult(id: .fpHostDevice, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        }
        var meta: [String: String] = [
            "gpu": dev.gpuModel.isEmpty ? "未知" : dev.gpuModel,
            "resolution": dev.resolution.isEmpty ? "未知" : dev.resolution,
            "vmPresent": dev.vmPresent.map { $0 ? "true" : "false" } ?? "unknown",
        ]
        if !dev.matchedChineseFonts.isEmpty {
            meta["chineseFonts"] = dev.matchedChineseFonts.prefix(12).joined(separator: ", ")
        }
        let confirmedVirtualization = (dev.vmPresent == true || dev.virtualGPUDetected)
        var warnings: [String] = []
        if confirmedVirtualization {
            warnings.append("检测到虚拟机或虚拟图形设备特征")
        }
        if !dev.matchedChineseFonts.isEmpty {
            warnings.append("检测到 \(dev.matchedChineseFonts.count) 个常见中文字体（\(dev.matchedChineseFonts.prefix(4).joined(separator: "、"))）")
        }
        if !warnings.isEmpty {
            let extra = dev.inspectionError ?? ""
            return AuditCheckResult(
                id: .fpHostDevice, enforcement: enf, status: .fail,
                summary: warnings.joined(separator: "；"),
                detail: extra,
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if let err = dev.inspectionError {
            return AuditCheckResult(id: .fpHostDevice, enforcement: enf, status: .unknown, summary: err, metadata: meta, checkedAt: now)
        }
        guard dev.vmPresent != nil else {
            return AuditCheckResult(id: .fpHostDevice, enforcement: enf, status: .unknown,
                                    summary: "无法确认是否在虚拟机环境中运行", metadata: meta, checkedAt: now)
        }
        return AuditCheckResult(
            id: .fpHostDevice, enforcement: enf, status: .pass,
            summary: "未检测到虚拟机或常见中文字体",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func evalFingerprintBrowserRender(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                                     now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .fpBrowserRender)
        let cached = snapshot.cachedChecks.contains(.fpBrowserRender)
        guard let outcome = snapshot.browserRender else {
            return AuditCheckResult(id: .fpBrowserRender, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .fpBrowserRender, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now, fromCache: cached)
        case .failure(let err):
            return AuditCheckResult(id: .fpBrowserRender, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now, fromCache: cached)
        case .success(let b):
            var meta: [String: String] = [
                "platform": b.platform,
                "userAgent": b.userAgent,
                "cookies": b.cookiesEnabled ? "已启用" : "已禁用",
                "doNotTrack": b.doNotTrack,
                "touchPoints": String(b.touchPoints),
                "screen": "\(b.screenWidth)×\(b.screenHeight) @\(b.pixelRatio)x",
                "webglState": b.webglState,
                "webglVendor": b.webglVendor,
                "webglRenderer": b.webglRenderer,
                "webglHash": b.webglHash,
                "canvasState": b.canvasState,
                "canvasHash": b.canvasHash,
                "audioState": b.audioState,
            ]
            if !b.audioLabels.isEmpty { meta["audioLabels"] = b.audioLabels.joined(separator: ", ") }
            if let chp = b.clientHintsPlatform { meta["clientHintsPlatform"] = chp }

            var anomalies: [String] = []
            let softRenderers = ["swiftshader", "llvmpipe", "softpipe", "virtio", "paravirtual"]
            let gpuLower = (b.webglRenderer + " " + b.webglVendor).lowercased()
            if softRenderers.contains(where: { gpuLower.contains($0) }) {
                anomalies.append("检测到软件或虚拟图形渲染（\(b.webglRenderer)）")
            }
            if b.webglState != "passed" {
                anomalies.append("浏览器 3D 渲染异常")
            }
            if b.canvasState != "passed" {
                anomalies.append("浏览器画布渲染异常")
            }
            if b.userAgent.isEmpty || b.platform.isEmpty {
                anomalies.append("缺少浏览器或平台信息")
            } else {
                let uaLower = b.userAgent.lowercased()
                let platforms = [b.platform, b.clientHintsPlatform ?? ""].map { $0.lowercased() }
                if platforms.contains(where: { platform in
                    (uaLower.contains("mac os x") && (platform.contains("win") || platform.contains("linux")))
                        || (uaLower.contains("windows") && (platform.contains("mac") || platform.contains("linux")))
                        || (uaLower.contains("linux") && (platform.contains("win") || platform.contains("mac")))
                }) {
                    anomalies.append("浏览器报告的平台信息不一致")
                }
            }
            if !anomalies.isEmpty {
                return AuditCheckResult(
                    id: .fpBrowserRender, enforcement: enf, status: .fail,
                    summary: anomalies.joined(separator: "；"),
                    detail: "绘图设备：\(b.webglRenderer.isEmpty ? "未知" : b.webglRenderer)",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            return AuditCheckResult(
                id: .fpBrowserRender, enforcement: enf, status: .pass,
                summary: "浏览器绘图与设备信息正常",
                detail: "绘图设备：\(b.webglRenderer.isEmpty ? "正常" : b.webglRenderer)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
    }

    // MARK: - Domain 6: Gate & CLI Hygiene

    private static func evalGateProcessIntegrity(snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        guard let processes = snapshot.processes else {
            return AuditCheckResult(
                id: .gateProcessIntegrity, enforcement: .hard, status: .unknown,
                summary: "进程与安装位置待检测",
                checkedAt: now
            )
        }
        switch processes {
        case .healthy(let count):
            return AuditCheckResult(
                id: .gateProcessIntegrity, enforcement: .hard, status: .pass,
                summary: "进程检查已完成 · 已识别 \(count) 个受保护进程",
                metadata: ["targetCount": String(count)],
                checkedAt: now
            )
        case .partial(let count, let reason):
            return AuditCheckResult(
                id: .gateProcessIntegrity, enforcement: .hard, status: .unknown,
                summary: reason,
                detail: "已确认 \(count) 个受保护的进程。待全部确认后才能启动。",
                metadata: ["targetCount": String(count)],
                checkedAt: now
            )
        case .unknown(let reason):
            return AuditCheckResult(
                id: .gateProcessIntegrity, enforcement: .hard, status: .unknown,
                summary: reason,
                checkedAt: now
            )
        }
    }

    private static func evalGateStatePermit(snapshot: AuditObservationSnapshot, ignoreLock: Bool,
                                            now: Date) -> AuditCheckResult {
        let s = snapshot.statePermit
        if !s.hasWriter {
            let summary = (s.savingError?.isEmpty == false ? s.savingError : nil)
                ?? "无法保存保护状态，请使用已打开的 Mori 窗口。"
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: summary, checkedAt: now)
        }
        if let err = s.savingError {
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: err, checkedAt: now)
        }
        if s.needsRepair {
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: "原有设置需要修复，请重新保存设置后检查并解锁。", checkedAt: now)
        }
        if !s.permitFingerprintMatches {
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: "保护规则已变更，请重新检查并解锁。", checkedAt: now)
        }
        if !ignoreLock, let locked = s.lockedReason {
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: "保护已锁定：\(MoriTextMasker.currentProtectionMessage(locked))", checkedAt: now)
        }
        return AuditCheckResult(
            id: .gateStatePermit, enforcement: .hard, status: .pass,
            summary: "保护状态已确认",
            checkedAt: now
        )
    }

    private static func evalGateCLIEnv(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                       now: Date) -> AuditCheckResult {
        let enf = policy.enforcement(for: .gateCLIEnv)
        guard let obs = snapshot.cliEnv else {
            return AuditCheckResult(id: .gateCLIEnv, enforcement: enf, status: .unknown,
                                    summary: "待检测", checkedAt: now)
        }
        var meta = [
            "cliInstallCount": String(obs.cliInstallationPaths.count),
            "authEnvKeys": obs.detectedAuthEnvKeys.joined(separator: ", "),
        ]
        if !obs.cliInstallationPaths.isEmpty {
            meta["cliCountLabel"] = "\(obs.cliInstallationPaths.count) 处真实安装"
        }
        var issues: [String] = []
        if obs.cliInstallationPaths.count >= 2 {
            issues.append("发现 \(obs.cliInstallationPaths.count) 处 Claude Code 安装")
        }
        if obs.terminalOverrideDetected || !obs.detectedAuthEnvKeys.isEmpty {
            issues.append("终端环境变量覆盖了 Claude 的默认登录或代理设置")
        }
        if !issues.isEmpty {
            return AuditCheckResult(
                id: .gateCLIEnv, enforcement: enf, status: .fail,
                summary: issues.joined(separator: "；"),
                detail: "可检查终端的登录和连接设置。",
                metadata: meta, checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .gateCLIEnv, enforcement: enf, status: .pass,
            summary: "Claude Code 安装与终端设置没有发现冲突",
            metadata: meta, checkedAt: now
        )
    }
}
