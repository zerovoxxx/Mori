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

        var checks: [AuditCheckResult] = []
        checks.reserveCapacity(CheckID.allCases.count)

        // Domain 1: Network (2)
        let netTransport = evalNetTransport(snapshot: snapshot, now: now)
        let netStability = evalNetPathStability(snapshot: snapshot, now: now)
        checks.append(netTransport)
        checks.append(netStability)

        // Domain 2: Egress (6)
        let egressCountry = evalEgressCountry(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now)
        let egressRestricted = evalEgressRestricted(snapshot: snapshot, freshExit: freshExit, now: now)
        let egressIPPin = evalEgressIPPin(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now)
        let egressConsistency = evalEgressConsistency(settings: settings, snapshot: snapshot, now: now)
        let egressIPChurn = evalEgressIPChurn(policy: policy, snapshot: snapshot, freshExit: freshExit, now: now)
        let egressEcosystem = evalEgressEcosystem(policy: policy, snapshot: snapshot, now: now)
        checks.append(contentsOf: [egressCountry, egressRestricted, egressIPPin, egressConsistency, egressIPChurn, egressEcosystem])

        // Domain 3: IP Intelligence (3)
        let ipTrust = evalIPTrustScore(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now)
        let ipFlags = evalIPRiskFlags(policy: policy, snapshot: snapshot, now: now)
        let ipNetType = evalIPNetworkType(policy: policy, snapshot: snapshot, now: now)
        checks.append(contentsOf: [ipTrust, ipFlags, ipNetType])

        // Domain 4: Leak Protection (4)
        let leakIPv6 = evalLeakIPv6(policy: policy, snapshot: snapshot, now: now)
        let leakNICDNS = evalLeakNICDNS(policy: policy, snapshot: snapshot, now: now)
        let leakDNS = evalLeakDNS(policy: policy, snapshot: snapshot, now: now)
        let leakWebRTC = evalLeakWebRTCUDP(policy: policy, snapshot: snapshot, freshExit: freshExit, now: now)
        checks.append(contentsOf: [leakIPv6, leakNICDNS, leakDNS, leakWebRTC])

        // Domain 5: Fingerprint (4)
        let fpTZ = evalFingerprintTimezone(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now)
        let fpLocale = evalFingerprintLocale(settings: settings, snapshot: snapshot, freshExit: freshExit, now: now)
        let fpHost = evalFingerprintHostDevice(policy: policy, snapshot: snapshot, now: now)
        let fpBrowser = evalFingerprintBrowserRender(policy: policy, snapshot: snapshot, now: now)
        checks.append(contentsOf: [fpTZ, fpLocale, fpHost, fpBrowser])

        // Domain 6: Gate & CLI Hygiene (3)
        let gateProc = evalGateProcessIntegrity(snapshot: snapshot, now: now)
        let gateState = evalGateStatePermit(snapshot: snapshot, ignoreLock: ignoreLockForRecovery, now: now)
        let gateCLI = evalGateCLIEnv(policy: policy, snapshot: snapshot, now: now)
        checks.append(contentsOf: [gateProc, gateState, gateCLI])

        if !snapshot.timedOutChecks.isEmpty {
            checks = checks.map { item in
                guard item.status != .skip, snapshot.timedOutChecks.contains(item.id) else { return item }
                var meta = item.metadata
                meta["timedOut"] = "true"
                return AuditCheckResult(
                    id: item.id,
                    enforcement: item.enforcement,
                    status: .unknown,
                    summary: "检测超时（超过 L2 预算），按 fail-closed 判未知",
                    detail: "本项探测未在 L2 超时预算内完成，已取消并按未知处理，未沿用旧结果。",
                    metadata: meta,
                    nicDNSDetails: item.nicDNSDetails,
                    checkedAt: now,
                    fromCache: false
                )
            }
        }

        let l1 = aggregateL1(
            settings: settings,
            snapshot: snapshot,
            freshExit: freshExit,
            netTransport: netTransport,
            netStability: netStability,
            egressRestricted: egressRestricted,
            egressIPPin: egressIPPin,
            egressCountry: egressCountry,
            gateProc: gateProc,
            gateState: gateState
        )
        let l2 = aggregateL2(l1Decision: l1, checks: checks)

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

    private static func aggregateL1(settings: MoriSettings,
                                    snapshot: AuditObservationSnapshot,
                                    freshExit: ExitObservation?,
                                    netTransport: AuditCheckResult,
                                    netStability: AuditCheckResult,
                                    egressRestricted: AuditCheckResult,
                                    egressIPPin: AuditCheckResult,
                                    egressCountry: AuditCheckResult,
                                    gateProc: AuditCheckResult,
                                    gateState: AuditCheckResult) -> Decision {
        if netTransport.status == .fail { return .trip(netTransport.summary) }
        if netStability.status == .fail { return .trip(netStability.summary) }
        if let error = settings.validationError { return .wait(error) }
        if case .known(let obs) = snapshot.exit {
            if freshExit == nil {
                return .wait("出口信息已过期，等待重新检测。")
            }
            if egressRestricted.status == .fail { return .trip(egressRestricted.summary) }
            if egressIPPin.status == .fail { return .trip(egressIPPin.summary) }
            if egressCountry.status == .fail { return .trip(egressCountry.summary) }
            _ = obs
        }
        if netTransport.status == .unknown { return .wait(netTransport.summary) }
        if gateState.status == .fail { return .wait(gateState.summary) }
        if gateProc.status == .unknown { return .wait(gateProc.summary) }
        guard let obs = freshExit else {
            if case .unknown(let reason) = snapshot.exit { return .wait(reason) }
            return .wait("等待出口检测。")
        }
        if let previousIP = snapshot.previousIP, IPAddress.normalized(previousIP) != IPAddress.normalized(obs.ip) {
            return .warn("出口 IP 已变化，地区仍符合要求。")
        }
        return .allow
    }

    private static func aggregateL2(l1Decision: Decision, checks: [AuditCheckResult]) -> Decision {
        switch l1Decision {
        case .trip(let reason): return .trip(reason)
        case .wait(let reason): return .wait(reason)
        case .allow, .warn: break
        }
        // L2 Hard checks (egress.consistency) block via .wait (never .trip)
        for check in checks where check.tier == .l2 && check.enforcement.isHard {
            if check.status == .fail || check.status == .unknown {
                return .wait("\(check.id.title)：\(check.summary)")
            }
        }
        // Configurable checks with action == .block block via .wait (never .trip)
        for check in checks where !check.enforcement.isHard {
            if case .configurable(.block) = check.enforcement,
               check.status == .fail || check.status == .unknown {
                return .wait("\(check.id.title)：\(check.summary)")
            }
        }
        if case .warn(let reason) = l1Decision { return .warn(reason) }
        if let warning = checks.first(where: { $0.status == .fail || $0.status == .warn || $0.status == .unknown }) {
            return .warn("\(warning.id.title)：\(warning.summary)")
        }
        return .allow
    }

    // MARK: - Helpers

    private static func freshExitObservation(_ exit: ExitHealth, now: Date) -> ExitObservation? {
        guard case .known(let obs) = exit else { return nil }
        let age = now.timeIntervalSince(obs.timestamp)
        guard age >= -5 && age <= 25 else { return nil }
        return obs
    }

    private static func skipped(_ id: CheckID, now: Date) -> AuditCheckResult {
        AuditCheckResult(
            id: id,
            enforcement: .configurable(.skip),
            status: .skip,
            summary: "用户已配置跳过（未执行探测）",
            checkedAt: now
        )
    }

    // MARK: - Domain 1: Network

    private static func evalNetTransport(snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        switch snapshot.local {
        case .healthy(let iface):
            return AuditCheckResult(
                id: .netTransport,
                enforcement: .hard,
                status: .pass,
                summary: "网络路径已确认 · \(iface)",
                detail: "已校验系统静态 HTTPS 代理（8 个核心域与严格私网绕过）或完整隧道路由。",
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
        if let current = snapshot.transport, let last = snapshot.lastConfirmedTransport {
            if current.requiresProcessRestart(after: last) {
                return AuditCheckResult(
                    id: .netPathStability,
                    enforcement: .hard,
                    status: .fail,
                    summary: "系统代理路径已切换，已有进程可能仍使用旧代理，请检查并手动恢复。",
                    detail: "先前路径：\(last.summary)；当前路径：\(current.summary)",
                    checkedAt: now
                )
            }
            if current != last {
                return AuditCheckResult(
                    id: .netPathStability,
                    enforcement: .hard,
                    status: .warn,
                    summary: "隧道网卡编号已更新，已作废出口缓存并重新检测。",
                    detail: "先前：\(last.summary)；当前：\(current.summary)",
                    checkedAt: now
                )
            }
            return AuditCheckResult(
                id: .netPathStability,
                enforcement: .hard,
                status: .pass,
                summary: "保护期间网络路径保持稳定",
                checkedAt: now
            )
        }
        if case .healthy = snapshot.local {
            return AuditCheckResult(
                id: .netPathStability,
                enforcement: .hard,
                status: .pass,
                summary: "网络路径已建立基线",
                checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .netPathStability,
            enforcement: .hard,
            status: .unknown,
            summary: "等待确认稳定网络路径。",
            checkedAt: now
        )
    }

    // MARK: - Domain 2: Egress

    private static func evalEgressCountry(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                          freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        switch snapshot.exit {
        case .unknown(let reason):
            return AuditCheckResult(id: .egressCountry, enforcement: .hard, status: .unknown, summary: reason, checkedAt: now)
        case .known(let obs):
            guard freshExit != nil else {
                return AuditCheckResult(id: .egressCountry, enforcement: .hard, status: .unknown,
                                        summary: "出口信息已过期，等待重新检测。", checkedAt: now)
            }
            var meta = ["exitIP": obs.ip, "country": obs.country, "targetCountry": settings.country]
            if let source = snapshot.consistency?.primarySource { meta["source"] = source }
            if obs.country != settings.country {
                return AuditCheckResult(
                    id: .egressCountry, enforcement: .hard, status: .fail,
                    summary: "出口地区为 \(obs.country)，目标地区为 \(settings.country)。",
                    metadata: meta, checkedAt: now
                )
            }
            return AuditCheckResult(
                id: .egressCountry, enforcement: .hard, status: .pass,
                summary: "出口地区 \(obs.country) 符合目标 \(settings.country)",
                metadata: meta, checkedAt: now
            )
        }
    }

    private static func evalEgressRestricted(snapshot: AuditObservationSnapshot,
                                             freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        switch snapshot.exit {
        case .unknown(let reason):
            return AuditCheckResult(id: .egressRestricted, enforcement: .hard, status: .unknown, summary: reason, checkedAt: now)
        case .known:
            guard let obs = freshExit else {
                return AuditCheckResult(id: .egressRestricted, enforcement: .hard, status: .unknown,
                                        summary: "出口信息已过期，无法核验受限地区。", checkedAt: now)
            }
            if let reason = RestrictedRegions.restrictionReason(ip: obs.ip, countryCode: obs.country) {
                return AuditCheckResult(
                    id: .egressRestricted, enforcement: .hard, status: .fail,
                    summary: reason,
                    detail: "10 国受限表（CN/HK/MO/RU/KP/IR/SY/CU/BY/VE）及离线 APNIC 中国大陆 IPv4 网段强制硬阻断。",
                    metadata: ["exitIP": obs.ip, "country": obs.country],
                    checkedAt: now
                )
            }
            return AuditCheckResult(
                id: .egressRestricted, enforcement: .hard, status: .pass,
                summary: "未命中 10 国受限名单及离线 CN 网段（\(obs.country)）",
                detail: "已离线核验 \(OfflineCNIPv4.rangeCount) 条合并中国大陆 IPv4 连续段。",
                metadata: ["country": obs.country],
                checkedAt: now
            )
        }
    }

    private static func evalEgressIPPin(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                        freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        guard settings.pinEnabled else {
            return AuditCheckResult(
                id: .egressIPPin, enforcement: .hard, status: .pass,
                summary: "未启用固定出口 IP",
                checkedAt: now
            )
        }
        guard let obs = freshExit else {
            return AuditCheckResult(
                id: .egressIPPin, enforcement: .hard, status: .unknown,
                summary: "出口未知，无法核对指定出口 IP。",
                checkedAt: now
            )
        }
        if IPAddress.normalized(settings.pinnedIP) != IPAddress.normalized(obs.ip) {
            return AuditCheckResult(
                id: .egressIPPin, enforcement: .hard, status: .fail,
                summary: "出口 IP 与手动指定的地址不一致。",
                metadata: ["exitIP": obs.ip],
                checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .egressIPPin, enforcement: .hard, status: .pass,
            summary: "出口 IP 与指定地址严格匹配",
            metadata: ["exitIP": obs.ip],
            checkedAt: now
        )
    }

    private static func evalEgressConsistency(settings: MoriSettings,
                                              snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        let cached = snapshot.cachedChecks.contains(.egressConsistency)
        guard let consistency = snapshot.consistency else {
            return AuditCheckResult(
                id: .egressConsistency, enforcement: .hard, status: .unknown,
                summary: "尚未执行多目标出口一致性检测",
                detail: "进入「环境门禁检测」或执行受管启动时自动并发核对 Cloudflare 与 Claude 出口。",
                checkedAt: now, fromCache: cached
            )
        }
        var meta: [String: String] = [:]
        if let dom = consistency.domesticIP { meta["domesticIP"] = dom }
        if let cf = consistency.cloudflare.value {
            meta["cloudflareIP"] = cf.ip
            meta["cloudflareCountry"] = cf.country
        }
        if let cl = consistency.claude.value {
            meta["claudeIP"] = cl.ip
            meta["claudeCountry"] = cl.country
        }
        if let cl = consistency.claude.value {
            if let reason = RestrictedRegions.restrictionReason(ip: cl.ip, countryCode: cl.country) {
                return AuditCheckResult(
                    id: .egressConsistency, enforcement: .hard, status: .fail,
                    summary: "Claude 出口命中受限地区：\(reason)",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            if cl.country != settings.country {
                return AuditCheckResult(
                    id: .egressConsistency, enforcement: .hard, status: .fail,
                    summary: "Claude 出口地区为 \(cl.country)，与目标地区 \(settings.country) 不符。",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
        }
        if let cf = consistency.cloudflare.value {
            if let reason = RestrictedRegions.restrictionReason(ip: cf.ip, countryCode: cf.country) {
                return AuditCheckResult(
                    id: .egressConsistency, enforcement: .hard, status: .fail,
                    summary: "Cloudflare 出口命中受限地区：\(reason)",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            if cf.country != settings.country {
                return AuditCheckResult(
                    id: .egressConsistency, enforcement: .hard, status: .fail,
                    summary: "Cloudflare 出口地区为 \(cf.country)，与目标地区 \(settings.country) 不符。",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
        }
        guard let cf = consistency.cloudflare.value, let cl = consistency.claude.value else {
            let err = consistency.claude.error ?? consistency.cloudflare.error ?? "多目标 trace 未全部完成"
            return AuditCheckResult(
                id: .egressConsistency, enforcement: .hard, status: .unknown,
                summary: "多目标出口探测未完整返回：\(err)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if IPAddress.normalized(cf.ip) == IPAddress.normalized(cl.ip) {
            return AuditCheckResult(
                id: .egressConsistency, enforcement: .hard, status: .pass,
                summary: "Cloudflare 与 Claude 出口完全一致（\(cl.country)）",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if settings.auditPolicy.requireExactMultiTargetIP {
            return AuditCheckResult(
                id: .egressConsistency, enforcement: .hard, status: .fail,
                summary: "Cloudflare 与 Claude 出口 IP 不一致（已开启严格同 IP 要求）。",
                detail: "两路地区均为 \(cl.country)，但出口 IP 不同。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .egressConsistency, enforcement: .hard, status: .warn,
            summary: "两路均在 \(cl.country)，但出口 IP 不同",
            detail: "Cloudflare 与 Claude 走不同出口节点；如需强制同 IP 可在「出口与规则」开启严格一致。",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func evalEgressIPChurn(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        if policy.isSkipped(.egressIPChurn) { return skipped(.egressIPChurn, now: now) }
        let enf = policy.enforcement(for: .egressIPChurn)
        guard let obs = freshExit else {
            return AuditCheckResult(id: .egressIPChurn, enforcement: enf, status: .unknown,
                                    summary: "出口未知，无法评估 IP 变化与 48h 抖动。", checkedAt: now)
        }
        let changed = snapshot.previousIP.map { IPAddress.normalized($0) != IPAddress.normalized(obs.ip) } ?? false
        let distinct48h = max(snapshot.distinctIPCount48h, 1)
        let meta = ["distinct48h": String(distinct48h), "changed": changed ? "true" : "false"]
        if distinct48h >= 3 || changed {
            var parts: [String] = []
            if changed { parts.append("出口 IP 较上次发生变化") }
            if distinct48h >= 3 { parts.append("48h 内已出现 \(distinct48h) 个不同出口 IP，建议固定节点") }
            return AuditCheckResult(
                id: .egressIPChurn, enforcement: enf, status: .warn,
                summary: parts.joined(separator: "；"),
                detail: "本机历史保存在 exit-history.json（最多保留 20 条，UI 展示最近 6 条 24h 去重记录）。",
                metadata: meta, checkedAt: now
            )
        }
        let summary = snapshot.previousIP == nil ? "首次记录出口 IP" : "出口 IP 稳定（48h 内 \(distinct48h) 个 IP）"
        return AuditCheckResult(
            id: .egressIPChurn, enforcement: enf, status: .pass,
            summary: summary,
            metadata: meta, checkedAt: now
        )
    }

    private static func evalEgressEcosystem(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                            now: Date) -> AuditCheckResult {
        if policy.isSkipped(.egressEcosystem) { return skipped(.egressEcosystem, now: now) }
        let enf = policy.enforcement(for: .egressEcosystem)
        let cached = snapshot.cachedChecks.contains(.egressEcosystem)
        guard let eco = snapshot.ecosystem, !eco.endpoints.isEmpty else {
            return AuditCheckResult(
                id: .egressEcosystem, enforcement: enf, status: .unknown,
                summary: "尚未执行 Claude 生态可达性检测",
                checkedAt: now, fromCache: cached
            )
        }
        var meta: [String: String] = [:]
        var detailLines: [String] = []
        for ep in eco.endpoints {
            let statusDesc = ep.reachable ? "HTTP \(ep.httpStatus ?? 0) · \(ep.milliseconds) ms" : (ep.error ?? "不可达")
            meta[ep.host] = statusDesc
            detailLines.append("\(ep.host)：\(statusDesc)")
        }
        if let indicator = eco.serviceIndicator {
            meta["serviceIndicator"] = indicator
            detailLines.append("官方服务状态：\(serviceIndicatorLabel(indicator))")
        } else if let err = eco.serviceError {
            detailLines.append("官方服务状态：\(err)")
        }
        detailLines.append("注：任何合法 TLS+HTTP 响应仅证明网络可达，不代表账号授权或模型配额。")
        let failed = eco.endpoints.filter { !$0.reachable }
        if !failed.isEmpty {
            return AuditCheckResult(
                id: .egressEcosystem, enforcement: enf, status: .fail,
                summary: "\(failed.map(\.host).joined(separator: "、")) 连接或 TLS 失败",
                detail: detailLines.joined(separator: "\n"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        let slow = eco.endpoints.filter { $0.milliseconds >= 500 }
        let degraded = eco.serviceIndicator != nil && eco.serviceIndicator != "none"
        let statusUnavailable = eco.serviceIndicator == nil && eco.serviceError != nil
        if !slow.isEmpty || degraded || statusUnavailable {
            var reasons: [String] = []
            if !slow.isEmpty { reasons.append("延迟较高（\(slow.map { "\($0.host) \($0.milliseconds)ms" }.joined(separator: "、"))）") }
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
            summary: "全部 \(eco.endpoints.count) 个核心端点可达（最高 \(maxMS) ms）",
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
        default: return "服务异常（\(indicator)）"
        }
    }

    // MARK: - Domain 3: IP Intelligence

    private static func evalIPTrustScore(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                         freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        if policy.isSkipped(.ipTrustScore) { return skipped(.ipTrustScore, now: now) }
        let enf = policy.enforcement(for: .ipTrustScore)
        let cached = snapshot.cachedChecks.contains(.ipTrustScore)
        if policy.providerKind == .disabled {
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "IP 信誉数据源已关闭", checkedAt: now, fromCache: cached)
        }
        guard let outcome = snapshot.intelligence else {
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "尚未查询 IP 信誉评分", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                    summary: "尚未查询 IP 信誉评分", checkedAt: now, fromCache: cached)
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
                    let label = score >= 95 ? "极度纯净" : "纯净"
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .pass,
                                            summary: "信任分 \(formatted) · \(label)",
                                            detail: "来源：\(data.providerName)（≥80 通过，25–79 提醒，<25 失败）。",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                } else if score >= 25 {
                    let label = score >= 50 ? "良好" : "中性"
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
                                            summary: "自定义信誉源未返回风险评分字段",
                                            metadata: ["provider": data.providerName],
                                            checkedAt: now, fromCache: cached)
                }
                let threshold = policy.customReputationThreshold
                let formatted = String(format: "%.1f", risk)
                var meta = ["provider": data.providerName, "riskScore": formatted, "threshold": String(format: "%.0f", threshold)]
                if let lvl = data.riskLevel { meta["riskLevel"] = lvl }
                if threshold > 0 && risk >= threshold {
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
                                            summary: "本地 IP2PROXY.BIN 未包含风险分字段",
                                            detail: "仅 PX12 数据库提供欺诈风险分；低版本数据库按未知处理。",
                                            metadata: ["provider": data.providerName],
                                            checkedAt: now, fromCache: cached)
                }
                let threshold = policy.customReputationThreshold
                let formatted = String(format: "%.0f", risk)
                let meta = ["provider": data.providerName, "riskScore": formatted]
                if threshold > 0 && risk >= threshold {
                    return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .fail,
                                            summary: "离线风险分 \(formatted) 达到阈值",
                                            metadata: meta, checkedAt: now, fromCache: cached)
                }
                return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .pass,
                                        summary: "离线风险分 \(formatted) 正常",
                                        metadata: meta, checkedAt: now, fromCache: cached)
            case .disabled:
                return AuditCheckResult(id: .ipTrustScore, enforcement: enf, status: .unknown,
                                        summary: "IP 信誉数据源已关闭", checkedAt: now, fromCache: cached)
            }
        }
    }

    private static func evalIPRiskFlags(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                        now: Date) -> AuditCheckResult {
        if policy.isSkipped(.ipRiskFlags) { return skipped(.ipRiskFlags, now: now) }
        let enf = policy.enforcement(for: .ipRiskFlags)
        let cached = snapshot.cachedChecks.contains(.ipRiskFlags)
        if policy.providerKind == .disabled {
            return AuditCheckResult(id: .ipRiskFlags, enforcement: enf, status: .unknown,
                                    summary: "IP 信誉数据源已关闭", checkedAt: now, fromCache: cached)
        }
        guard case .success(let data) = snapshot.intelligence else {
            let err = snapshot.intelligence?.error ?? "尚未查询风险标记"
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
        if data.isProxy == true { hits.append("代理/Proxy") }
        if data.isTor == true { hits.append("Tor") }
        if data.isCrawler == true { hits.append("爬虫/Crawler") }
        if data.isAbuser == true { hits.append("滥用记录") }
        if let bl = data.blacklistCount, bl >= 1 { hits.append("黑名单命中 \(bl) 次") }
        if !hits.isEmpty {
            return AuditCheckResult(
                id: .ipRiskFlags, enforcement: enf, status: .fail,
                summary: "命中风险标记：\(hits.joined(separator: "、"))",
                detail: "来源：\(data.providerName)。",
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
                summary: "部分关键风险标记字段缺失，无法确认无风险",
                detail: "按 fail-closed 原则，缺失字段不得视为干净（来源：\(data.providerName)）。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .ipRiskFlags, enforcement: enf, status: .pass,
            summary: "未检出 VPN / 代理 / Tor / 滥用 / 黑名单标记",
            detail: "来源：\(data.providerName)。",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func evalIPNetworkType(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          now: Date) -> AuditCheckResult {
        if policy.isSkipped(.ipNetworkType) { return skipped(.ipNetworkType, now: now) }
        let enf = policy.enforcement(for: .ipNetworkType)
        let cached = snapshot.cachedChecks.contains(.ipNetworkType)
        guard case .success(let data) = snapshot.intelligence else {
            let err = policy.providerKind == .disabled
                ? "IP 信誉数据源已关闭"
                : (snapshot.intelligence?.error ?? "尚未查询网络画像")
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

        let orgLine = [data.asn.map { "AS\($0)" }, data.organization ?? data.isp, data.usageType]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

        if data.isDatacenter == true || data.isResidential == false {
            // Datacenter IP is ALWAYS warn, never fail.
            return AuditCheckResult(
                id: .ipNetworkType, enforcement: enf, status: .warn,
                summary: "机房 / 数据中心 IP" + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
                detail: "数据中心属性仅提示风险，不直接判失败。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if data.isResidential == true || data.isDatacenter == false {
            return AuditCheckResult(
                id: .ipNetworkType, enforcement: enf, status: .pass,
                summary: "家庭住宅 / ISP IP" + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .ipNetworkType, enforcement: enf, status: .unknown,
            summary: "未取得住宅/机房分类" + (orgLine.isEmpty ? "" : "（\(orgLine)）"),
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    // MARK: - Domain 4: Leak Protection

    private static func evalLeakIPv6(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                     now: Date) -> AuditCheckResult {
        if policy.isSkipped(.leakIPv6) { return skipped(.leakIPv6, now: now) }
        let enf = policy.enforcement(for: .leakIPv6)
        guard let obs = snapshot.ipv6 else {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: "尚未检查本机 IPv6 旁路风险", checkedAt: now)
        }
        if let err = obs.inspectionError {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now)
        }
        guard !obs.activeServices.isEmpty else {
            return AuditCheckResult(id: .leakIPv6, enforcement: enf, status: .unknown,
                                    summary: "未识别到活跃物理网络服务，无法确认 IPv6 防护状态。", checkedAt: now)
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
            hazards.append("非隧道网卡存在公网 IPv6（2000::/3）：\(nonTunnelGlobal.joined(separator: "、"))")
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
                detail: "IPv6 直连可能绕过 IPv4 代理/隧道暴露真实源地址。",
                metadata: meta, checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .leakIPv6, enforcement: enf, status: .pass,
            summary: "全部 \(obs.activeServices.count) 个活跃物理服务已关闭 IPv6，无非隧道全局 IPv6 路由",
            metadata: meta, checkedAt: now
        )
    }

    private static func evalLeakNICDNS(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                       now: Date) -> AuditCheckResult {
        if policy.isSkipped(.leakNICDNS) { return skipped(.leakNICDNS, now: now) }
        let enf = policy.enforcement(for: .leakNICDNS)
        guard let obs = snapshot.nicDNS else {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: "尚未检查物理网卡 DNS", checkedAt: now)
        }
        if let err = obs.inspectionError {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: err, checkedAt: now)
        }
        guard !obs.services.isEmpty else {
            return AuditCheckResult(id: .leakNICDNS, enforcement: enf, status: .unknown,
                                    summary: "未识别到物理网卡服务（按 fail-closed 判未知）。", checkedAt: now)
        }

        let transportHealthy: Bool = {
            if case .healthy = snapshot.local { return true }
            return false
        }()
        let strict = policy.strictNICDNS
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
                    ? (.pass, "本机代理/Fake-IP DNS（\(norm)）")
                    : (.warn, "本机代理 DNS（\(norm)），但代理路径未就绪")
            }
            if isPrivateOrLinkLocalIP(norm) {
                if strict && allowedSet.contains(norm) {
                    return (.pass, "自定义允许 DNS 白名单（\(norm)）")
                }
                return strict
                    ? (.fail, "严格模式禁止私网/路由器 DNS（\(norm)）")
                    : (.warn, "局域网/路由器私网 DNS（\(norm)）")
            }
            if norm.contains(":") {
                // Public non-CN IPv6 DNS
                if strict && allowedSet.contains(norm) {
                    return (.pass, "自定义允许 DNS 白名单（\(norm)）")
                }
                return strict
                    ? (.fail, "严格模式禁止公网 IPv6 DNS（\(norm)）")
                    : (.warn, "公网 IPv6 DNS（\(norm)）")
            }
            // Foreign non-restricted public IPv4 DNS
            if strict && !allowedSet.isEmpty && !allowedSet.contains(norm) {
                return (.fail, "不在自定义允许 DNS 白名单中（\(norm)）")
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
                reason = "网络服务已停用（*），仅展示不告警"
            case .disconnected:
                if nic.staticDNSReadFailed {
                    status = .unknown
                    reason = "无法读取未连接备用卡静态 DNS"
                } else if nic.staticDNS.isEmpty {
                    status = .warn
                    reason = "未连接备用网卡处于 DHCP 自动获取，接入网络后可能继承路由器/国内 DNS"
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
                    status = strict ? .fail : .warn
                    reason = strict
                        ? "严格模式：活跃网卡为 DHCP 自动获取且未在 scutil --dns 中发现 scoped 解析器"
                        : "活跃网卡为 DHCP 自动获取且未在 scutil --dns 中发现 scoped 解析器"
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
                        let sourceTag = nic.staticDNS.isEmpty ? "DHCP 实时下发" : "静态配置"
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
            summary = "scutil --dns 存在指向国内 DNS 的附加解析器"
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
            summary = "scutil --dns 存在非预期 supplemental resolver（\(obs.unexpectedSupplementalResolvers.count) 项）"
        } else if activeDetails.isEmpty {
            overall = .unknown
            summary = "未检测到活跃物理网卡（全部已停用或未连接），无法确认当前出口 DNS（共检查 \(details.count) 块物理网卡）"
        } else {
            overall = .pass
            summary = "全部 \(activeDetails.count) 块活跃物理网卡 DNS 安全（共检查 \(details.count) 块物理网卡）"
        }

        let meta = [
            "nicCount": String(details.count),
            "activeCount": String(activeDetails.count),
            "strictMode": strict ? "true" : "false",
        ]
        return AuditCheckResult(
            id: .leakNICDNS,
            enforcement: enf,
            status: overall,
            summary: summary,
            detail: "已联合采集 networksetup 静态设置与 scutil --dns scoped 实时解析器（覆盖多网卡及同端口多服务）。",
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
        if policy.isSkipped(.leakDNS) { return skipped(.leakDNS, now: now) }
        let enf = policy.enforcement(for: .leakDNS)
        let cached = snapshot.cachedChecks.contains(.leakDNS)
        guard let outcome = snapshot.dnsLeak else {
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "尚未执行远端权威 DNS 出口探测", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "尚未执行远端权威 DNS 出口探测", checkedAt: now, fromCache: cached)
        case .failure(let err):
            return AuditCheckResult(id: .leakDNS, enforcement: enf, status: .unknown,
                                    summary: "DNS 出口探测失败：\(err)", checkedAt: now, fromCache: cached)
        case .success(let obs):
            if obs.resolvers.isEmpty {
                return AuditCheckResult(
                    id: .leakDNS, enforcement: enf, status: .warn,
                    summary: "未返回递归解析器（未返回解析器 ≠ 证明零泄露）",
                    detail: "权威 DNS 接口返回空列表，不能据此视为已证明无 DNS 泄露。",
                    metadata: ["resolverCount": "0"],
                    checkedAt: now, fromCache: cached
                )
            }
            let restrictedResolvers = obs.resolvers.filter {
                RestrictedRegions.isRestricted(ip: $0.ip, countryCode: $0.countryCode)
            }
            let detailLines = obs.resolvers.map { r in
                let geo = r.geoSummary.isEmpty ? (r.countryCode ?? "归属未知") : r.geoSummary
                return "\(r.ip)（\(geo)）"
            }
            let meta = [
                "resolverCount": String(obs.resolvers.count),
                "resolverIPs": obs.resolvers.map(\.ip).joined(separator: ", "),
                "resolverCountries": Array(Set(obs.resolvers.compactMap(\.countryCode))).sorted().joined(separator: ", "),
            ]
            if !restrictedResolvers.isEmpty {
                return AuditCheckResult(
                    id: .leakDNS, enforcement: enf, status: .fail,
                    summary: "检测到 \(restrictedResolvers.count) 个递归 DNS 归属受限地区，存在 DNS 泄露",
                    detail: detailLines.joined(separator: "\n"),
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            let incompleteGeo = obs.resolvers.contains { r in
                guard let code = r.countryCode?.uppercased() else { return true }
                return code.count != 2 || code == "XX"
            }
            if incompleteGeo {
                return AuditCheckResult(
                    id: .leakDNS, enforcement: enf, status: .warn,
                    summary: "已发现 \(obs.resolvers.count) 个解析器，但部分归属地未能完全核实",
                    detail: detailLines.joined(separator: "\n"),
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            return AuditCheckResult(
                id: .leakDNS, enforcement: enf, status: .pass,
                summary: "全部 \(obs.resolvers.count) 个递归 DNS 均归属非受限地区",
                detail: detailLines.joined(separator: "\n"),
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
    }

    private static func evalLeakWebRTCUDP(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                          freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        if policy.isSkipped(.leakWebRTCUDP) { return skipped(.leakWebRTCUDP, now: now) }
        let enf = policy.enforcement(for: .leakWebRTCUDP)
        let cached = snapshot.cachedChecks.contains(.leakWebRTCUDP)
        guard let stun = snapshot.stun else {
            if case .systemHTTPS = snapshot.transport {
                return AuditCheckResult(
                    id: .leakWebRTCUDP, enforcement: enf, status: .warn,
                    summary: "系统 HTTPS 代理不接管 UDP，默认未盲发直连 STUN 包",
                    detail: "为防止在物理网卡直接暴露真实 IP，默认不主动发包；可点击行内「强制实测 UDP」手动实测。",
                    metadata: ["mode": STUNExecutionMode.skippedSystemHTTPS.rawValue],
                    checkedAt: now, fromCache: cached
                )
            }
            return AuditCheckResult(id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                                    summary: "尚未执行 UDP STUN 探测", checkedAt: now, fromCache: cached)
        }
        if stun.mode == .skippedSystemHTTPS {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .warn,
                summary: "系统 HTTPS 代理不接管 UDP，默认未盲发直连 STUN 包",
                detail: "为防止在物理网卡直接暴露真实 IP，默认不主动发包；可点击行内「强制实测 UDP」手动实测。",
                metadata: ["mode": stun.mode.rawValue],
                checkedAt: now, fromCache: cached
            )
        }
        if stun.mode == .skippedNoTransport {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                summary: stun.error ?? "网络路径未确认，未发送直连 UDP STUN 包",
                detail: "按 fail-closed 安全策略，在确认代理或隧道路由前不发送直连 UDP 探测包。",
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
                                    summary: "STUN 探测异常：\(err)", metadata: meta, checkedAt: now, fromCache: cached)
        }
        if publicIPs.isEmpty {
            if policy.udpBlockedByPolicy {
                return AuditCheckResult(
                    id: .leakWebRTCUDP, enforcement: enf, status: .pass,
                    summary: "STUN 无响应（已按节点禁用 UDP 策略标注通过）",
                    detail: "用户已显式声明节点禁用 UDP 转发，4 源 STUN 均未返回公网候选。",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .warn,
                summary: "4 源 STUN 均无响应（无响应 ≠ 证明零暴露）",
                detail: "节点可能禁用了 UDP 或防火墙拦截了 STUN；如确认节点已禁 UDP，可在规则页开启对应声明。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        let refIP = (snapshot.consistency?.claude.value?.ip ?? freshExit?.ip).flatMap(IPAddress.normalized)
        if publicIPs.contains(where: { RestrictedRegions.isRestricted(ip: $0) }) {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .fail,
                summary: "UDP STUN 暴露受限地区公网 IP（存在真实 IP 泄露）",
                detail: "响应源：\(stun.respondedServers.joined(separator: "、"))",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        guard let refIP else {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .unknown,
                summary: "收到 STUN 候选但缺少 Claude 出口 IP 对照",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if publicIPs.contains(where: { $0 != refIP }) {
            return AuditCheckResult(
                id: .leakWebRTCUDP, enforcement: enf, status: .fail,
                summary: "UDP STUN 出口 IP 与 Claude 出口不一致，存在 UDP 旁路泄露风险",
                detail: "响应源：\(stun.respondedServers.joined(separator: "、"))",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .leakWebRTCUDP, enforcement: enf, status: .pass,
            summary: "UDP STUN 出口与 Claude 出口一致（\(stun.respondedServers.count) 源响应）",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    // MARK: - Domain 5: Fingerprint

    private static func evalFingerprintTimezone(settings: MoriSettings, snapshot: AuditObservationSnapshot,
                                                freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        if policy.isSkipped(.fpTimezone) { return skipped(.fpTimezone, now: now) }
        let enf = policy.enforcement(for: .fpTimezone)
        guard let host = snapshot.hostTimezone else {
            return AuditCheckResult(id: .fpTimezone, enforcement: enf, status: .unknown,
                                    summary: "尚未读取系统时区", checkedAt: now)
        }
        var meta = [
            "systemTimeZone": host.identifier,
            "systemOffsetMinutes": String(host.offsetMinutes),
        ]
        if let link = host.localtimeLink { meta["localtimeLink"] = link }
        let browser = snapshot.browserRender?.value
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
                                              freshExit: ExitObservation?, now: Date) -> AuditCheckResult {
        let policy = settings.auditPolicy
        if policy.isSkipped(.fpLocaleLang) { return skipped(.fpLocaleLang, now: now) }
        let enf = policy.enforcement(for: .fpLocaleLang)
        guard let host = snapshot.hostLocale else {
            return AuditCheckResult(id: .fpLocaleLang, enforcement: enf, status: .unknown,
                                    summary: "尚未读取系统地区与语言配置", checkedAt: now)
        }
        let targetCode = (snapshot.intelligence?.value?.countryCode ?? freshExit?.country ?? settings.country).uppercased()
        let expected = countryLanguages[targetCode]
        let effectiveClientLang = host.desktopLanguages.first ?? host.systemLanguages.first ?? ""
        let systemPrimary = host.systemLanguages.first ?? ""
        let browserPrimary = snapshot.browserRender?.value?.languages.first
        var meta: [String: String] = [
            "targetCountry": targetCode,
            "systemLanguages": host.systemLanguages.prefix(3).joined(separator: ", "),
        ]
        if let locale = host.appleLocale { meta["appleLocale"] = locale }
        if !host.desktopLanguages.isEmpty {
            meta["desktopLanguages"] = host.desktopLanguages.prefix(3).joined(separator: ", ")
        }
        if let bl = snapshot.browserRender?.value?.languages, !bl.isEmpty {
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
            if desktopIsZH { zhSources.append("Claude 客户端 \(desktopPrimary)") }
            if systemIsZH { zhSources.append("系统 \(systemPrimary)") }
            warnings.append("检测到简体中文首选语言（\(zhSources.joined(separator: "、"))）")
        } else if let expected {
            if !effectiveClientLang.isEmpty && !expected.contains(prefix(effectiveClientLang)) {
                warnings.append("客户端/系统首选语言（\(effectiveClientLang)）与目标地区 \(targetCode) 常用语言（\(expected.joined(separator: "/"))）不符")
            }
            if let bp = browserPrimary, !bp.isEmpty, !expected.contains(prefix(bp)) {
                warnings.append("浏览器语言（\(bp)）与目标地区 \(targetCode) 不符")
            }
        } else {
            return AuditCheckResult(
                id: .fpLocaleLang, enforcement: enf, status: .unknown,
                summary: "暂无目标地区 \(targetCode) 的语言映射表，无法校验语言一致性",
                metadata: meta, checkedAt: now
            )
        }
        if !warnings.isEmpty {
            let status: CheckStatus = (policy.configurableAction(for: .fpLocaleLang) == .block) ? .fail : .warn
            return AuditCheckResult(
                id: .fpLocaleLang, enforcement: enf, status: status,
                summary: warnings.joined(separator: "；"),
                metadata: meta, checkedAt: now
            )
        }
        let display = effectiveClientLang.isEmpty ? (host.appleLocale ?? "已匹配") : effectiveClientLang
        return AuditCheckResult(
            id: .fpLocaleLang, enforcement: enf, status: .pass,
            summary: "地区与语言符合目标 \(targetCode)（\(display)）",
            metadata: meta, checkedAt: now
        )
    }

    private static func evalFingerprintHostDevice(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                                  now: Date) -> AuditCheckResult {
        if policy.isSkipped(.fpHostDevice) { return skipped(.fpHostDevice, now: now) }
        let enf = policy.enforcement(for: .fpHostDevice)
        let cached = snapshot.cachedChecks.contains(.fpHostDevice)
        guard let dev = snapshot.hostDevice else {
            return AuditCheckResult(id: .fpHostDevice, enforcement: enf, status: .unknown,
                                    summary: "尚未执行宿主机字体/VM/GPU 体检", checkedAt: now, fromCache: cached)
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
            warnings.append("检测到虚拟化/虚拟 GPU 特征（\(dev.gpuModel.isEmpty ? "kern.hv_vmm_present=1" : dev.gpuModel)）")
        }
        if !dev.matchedChineseFonts.isEmpty {
            warnings.append("检出 \(dev.matchedChineseFonts.count) 个中文办公字体（\(dev.matchedChineseFonts.prefix(4).joined(separator: "、"))）")
        }
        // Fail-closed: if hardware VM/GPU probes did not complete and virtualization wasn't already confirmed,
        // return .unknown even when Chinese fonts were found so `.block` enforcement cannot be bypassed.
        if !confirmedVirtualization, let err = dev.inspectionError {
            let fontNote = warnings.isEmpty ? "" : "；另：\(warnings.joined(separator: "；"))"
            return AuditCheckResult(
                id: .fpHostDevice, enforcement: enf, status: .unknown,
                summary: err,
                detail: "探测未完整完成，按 fail-closed 判未知，未视为物理机通过\(fontNote)。",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if !confirmedVirtualization, dev.vmPresent == nil {
            let fontNote = warnings.isEmpty ? "" : " · \(warnings.joined(separator: "；"))"
            return AuditCheckResult(
                id: .fpHostDevice, enforcement: enf, status: .unknown,
                summary: "无法读取宿主机虚拟化标记（kern.hv_vmm_present），无法确认物理机环境",
                detail: "GPU：\(meta["gpu"]!) · 分辨率：\(meta["resolution"]!)\(fontNote)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        if !warnings.isEmpty {
            let extra = dev.inspectionError.map { " · 注：\($0)" } ?? ""
            return AuditCheckResult(
                id: .fpHostDevice, enforcement: enf, status: .warn,
                summary: warnings.joined(separator: "；"),
                detail: "GPU：\(meta["gpu"]!) · 分辨率：\(meta["resolution"]!)\(extra)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
        return AuditCheckResult(
            id: .fpHostDevice, enforcement: enf, status: .pass,
            summary: "物理机环境，未发现中文办公字体或虚拟 GPU",
            detail: "GPU：\(meta["gpu"]!) · 分辨率：\(meta["resolution"]!)",
            metadata: meta, checkedAt: now, fromCache: cached
        )
    }

    private static func evalFingerprintBrowserRender(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                                     now: Date) -> AuditCheckResult {
        if policy.isSkipped(.fpBrowserRender) { return skipped(.fpBrowserRender, now: now) }
        let enf = policy.enforcement(for: .fpBrowserRender)
        let cached = snapshot.cachedChecks.contains(.fpBrowserRender)
        guard let outcome = snapshot.browserRender else {
            return AuditCheckResult(id: .fpBrowserRender, enforcement: enf, status: .unknown,
                                    summary: "尚未执行浏览器渲染与 UA 指纹检测", checkedAt: now, fromCache: cached)
        }
        switch outcome {
        case .notChecked:
            return AuditCheckResult(id: .fpBrowserRender, enforcement: enf, status: .unknown,
                                    summary: "尚未执行浏览器渲染与 UA 指纹检测", checkedAt: now, fromCache: cached)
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
                anomalies.append("检测到软件/虚拟 WebGL 渲染器（\(b.webglRenderer)）")
            }
            if b.webglState != "passed" {
                anomalies.append("WebGL 4×4 着色器绘制校验异常（\(b.webglState)）")
            }
            if b.canvasState != "passed" {
                anomalies.append("Canvas 2D 绘制校验异常（\(b.canvasState)）")
            }
            if b.userAgent.isEmpty || b.platform.isEmpty {
                anomalies.append("UA 或 Platform 信息为空")
            } else if let chp = b.clientHintsPlatform, !chp.isEmpty {
                let uaLower = b.userAgent.lowercased()
                let chLower = chp.lowercased()
                if (chLower.contains("win") && uaLower.contains("mac os x"))
                    || (chLower.contains("mac") && uaLower.contains("windows"))
                    || (chLower.contains("linux") && uaLower.contains("mac os x")) {
                    anomalies.append("UA 与 Client Hints 平台矛盾（\(chp)）")
                }
            }
            if !anomalies.isEmpty {
                return AuditCheckResult(
                    id: .fpBrowserRender, enforcement: enf, status: .warn,
                    summary: anomalies.joined(separator: "；"),
                    detail: "WebGL：\(b.webglRenderer.isEmpty ? "未知" : b.webglRenderer) · Canvas Hash：\(b.canvasHash)",
                    metadata: meta, checkedAt: now, fromCache: cached
                )
            }
            return AuditCheckResult(
                id: .fpBrowserRender, enforcement: enf, status: .pass,
                summary: "WebGL 着色器、Canvas 2D 与 UA 校验正常",
                detail: "WebGL：\(b.webglRenderer.isEmpty ? "正常" : b.webglRenderer) · Canvas：\(b.canvasHash) · WebGL Hash：\(b.webglHash)",
                metadata: meta, checkedAt: now, fromCache: cached
            )
        }
    }

    // MARK: - Domain 6: Gate & CLI Hygiene

    private static func evalGateProcessIntegrity(snapshot: AuditObservationSnapshot, now: Date) -> AuditCheckResult {
        guard let processes = snapshot.processes else {
            return AuditCheckResult(
                id: .gateProcessIntegrity, enforcement: .hard, status: .unknown,
                summary: "等待完成受保护进程与安装目录核验。",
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
                detail: "已核实 \(count) 个目标，存在未核实候选进程，启动门禁保持关闭。",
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
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: "无法取得保护状态独占写入权，请使用主实例。", checkedAt: now)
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
                                    summary: "配置指纹已漂移，会话许可已撤销。", checkedAt: now)
        }
        if !ignoreLock, let locked = s.lockedReason {
            return AuditCheckResult(id: .gateStatePermit, enforcement: .hard, status: .fail,
                                    summary: "保护已锁定：\(locked)", checkedAt: now)
        }
        return AuditCheckResult(
            id: .gateStatePermit, enforcement: .hard, status: .pass,
            summary: "守护状态、独占写入权与配置指纹一致",
            checkedAt: now
        )
    }

    private static func evalGateCLIEnv(policy: AuditPolicyConfig, snapshot: AuditObservationSnapshot,
                                       now: Date) -> AuditCheckResult {
        if policy.isSkipped(.gateCLIEnv) { return skipped(.gateCLIEnv, now: now) }
        let enf = policy.enforcement(for: .gateCLIEnv)
        guard let obs = snapshot.cliEnv else {
            return AuditCheckResult(id: .gateCLIEnv, enforcement: enf, status: .unknown,
                                    summary: "尚未检查 CLI 安装冲突与环境变量卫生", checkedAt: now)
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
            issues.append("检测到 \(obs.cliInstallationPaths.count) 处不同真实路径的 CLI 安装（多版本冲突）")
        }
        if !obs.detectedAuthEnvKeys.isEmpty {
            issues.append("检测到认证/端点覆盖环境变量：\(obs.detectedAuthEnvKeys.joined(separator: "、"))")
        }
        if !issues.isEmpty {
            let status: CheckStatus = (policy.configurableAction(for: .gateCLIEnv) == .block) ? .fail : .warn
            return AuditCheckResult(
                id: .gateCLIEnv, enforcement: enf, status: status,
                summary: issues.joined(separator: "；"),
                detail: "仅记录变量名，绝不读取或记录任何凭据值。",
                metadata: meta, checkedAt: now
            )
        }
        return AuditCheckResult(
            id: .gateCLIEnv, enforcement: enf, status: .pass,
            summary: "无 CLI 多安装冲突，未检出 7 项认证覆盖环境变量",
            metadata: meta, checkedAt: now
        )
    }
}
