import Foundation

/// Presentation rules adapted from Net.Coffee, not inputs to MoriPolicy.
/// Reference: https://ip.net.coffee/claude/claude-page.js?v=20260916a
/// Inspected SHA-256: 910b7e2dea026150f4fcefec6c42613045ce932c47ac93b16487301b718b0ff9
public enum CoffeeLevel: String, Codable {
    case safe, info, warning, danger, unknown
}

public struct CoffeeVerdict {
    public let text: String
    public let level: CoffeeLevel
    public let detail: String

    public init(_ text: String, _ level: CoffeeLevel, detail: String = "") {
        self.text = text
        self.level = level
        self.detail = detail
    }
}

public enum CoffeeRules {
    // The site's list is deliberately kept separate from the user's target-country rule.
    public static let restrictedCountries = [
        "CN": "中国大陆", "HK": "香港", "MO": "澳门", "RU": "俄罗斯",
        "KP": "朝鲜", "IR": "伊朗", "SY": "叙利亚", "CU": "古巴",
        "BY": "白俄罗斯", "VE": "委内瑞拉"
    ]

    public static func restrictedName(_ risk: CoffeeRisk?) -> String? {
        restrictedCountries[(risk?.countryCode ?? "").uppercased()]
    }

    public static func displayedScore(ip: String?, risk: CoffeeRisk?) -> Double? {
        guard let ip, !ip.isEmpty, let risk else { return nil }
        return restrictedName(risk) == nil ? risk.trustScore : 0
    }

    public static func score(ip: String?, risk: CoffeeRisk?) -> CoffeeVerdict {
        guard let score = displayedScore(ip: ip, risk: risk) else {
            return CoffeeVerdict("无数据", .unknown, detail: "未取得网站评分数据")
        }
        if let country = restrictedName(risk) {
            return CoffeeVerdict("不可访问", .danger, detail: "网站将 \(country) 列为受限地区，评分按原规则显示为 0。")
        }
        switch score {
        case 95...: return CoffeeVerdict("极度纯净", .safe, detail: "该 IP 信誉极好")
        case 80...: return CoffeeVerdict("纯净", .safe, detail: "该 IP 信誉优异")
        case 50...: return CoffeeVerdict("良好", .info, detail: "该 IP 存在轻微风险")
        case 25...: return CoffeeVerdict("中性", .warning, detail: "该 IP 存在一定风险")
        default: return CoffeeVerdict("可疑", .danger, detail: "该 IP 风险极高")
        }
    }

    public static func region(ip: String?, risk: CoffeeRisk?) -> CoffeeVerdict {
        if let country = restrictedName(risk) { return CoffeeVerdict("\(country) · 受限地区", .danger) }
        guard let ip, !ip.isEmpty, let code = risk?.countryCode, !code.isEmpty else {
            return CoffeeVerdict("未知", .unknown)
        }
        return CoffeeVerdict("正常", .safe)
    }

    public static func flag(_ value: Bool?, yes: String = "是", no: String = "否") -> CoffeeVerdict {
        guard let value else { return CoffeeVerdict("未知", .unknown) }
        return CoffeeVerdict(value ? yes : no, value ? .danger : .safe)
    }

    public static func residential(_ risk: CoffeeRisk?) -> CoffeeVerdict {
        guard let risk else { return CoffeeVerdict("未知", .unknown) }
        guard let value = risk.isResidential ?? risk.isDatacenter.map({ !$0 }) else {
            return CoffeeVerdict("未知", .unknown)
        }
        return CoffeeVerdict(value ? "家庭住宅 IP" : "机房 IP", value ? .safe : .warning)
    }

    public static func dns(_ resolvers: [CoffeeResolver], claudeCountry: String?) -> CoffeeVerdict {
        if resolvers.isEmpty {
            return CoffeeVerdict("DNS 加密或未暴露出口", .safe, detail: "网站未返回 DNS 服务器；此结论不代表已证明不存在泄露。")
        }
        let country = (claudeCountry ?? "").lowercased()
        let claudeInChina = country.contains("china") || country.contains("中国")
        let codes = resolvers.compactMap { $0.geo?.countryCode?.uppercased() }.filter { $0.count == 2 && $0 != "XX" }
        guard !country.isEmpty else { return CoffeeVerdict("出口地区未知", .unknown) }
        if !claudeInChina && country != "cn" && codes.contains("CN") { return CoffeeVerdict("可能泄露", .warning) }
        guard codes.count == resolvers.count else { return CoffeeVerdict("DNS 地区未完全核实", .unknown) }
        return CoffeeVerdict("未检测到泄露", .safe)
    }

    public static func publicUDPAddresses(_ candidates: [String]) -> [String] {
        // Preserve the site's IPv4-only candidate filter, including its prefix rules.
        let excluded = ["192.168.", "10.", "172.", "198.18.", "198.19.", "100.64.", "127.", "0."]
        return candidates.filter { ip in !ip.contains(":") && !excluded.contains(where: ip.hasPrefix) }
    }

    public static func udp(_ candidates: [String], claudeIP: String?) -> CoffeeVerdict {
        let addresses = publicUDPAddresses(candidates)
        if addresses.isEmpty {
            return CoffeeVerdict(candidates.isEmpty ? "WebRTC 已禁用或无泄露" : "未检测到泄露", .safe,
                                 detail: "沿用网站的 IPv4 候选判断；未返回候选或只有 IPv6 候选不能证明所有路径安全。")
        }
        let leaked = claudeIP.map { ip in !ip.isEmpty && addresses.contains { $0 != ip } } ?? false
        return CoffeeVerdict(leaked ? "可能泄露" : "未检测到泄露", leaked ? .warning : .safe)
    }

    public static func availability(_ probe: CoffeeAvailability, risk: CoffeeRisk?) -> CoffeeVerdict {
        if restrictedName(risk) != nil || !probe.reachable { return CoffeeVerdict("不可访问", .danger) }
        if probe.milliseconds < 250 { return CoffeeVerdict("正常", .safe) }
        if probe.milliseconds < 500 { return CoffeeVerdict("良好", .safe) }
        return CoffeeVerdict("较慢", .warning)
    }

    public static func service(_ indicator: String) -> CoffeeVerdict {
        switch indicator {
        case "none": return CoffeeVerdict("全部服务正常", .safe)
        case "minor": return CoffeeVerdict("轻微故障", .warning)
        case "major": return CoffeeVerdict("重大故障", .danger)
        case "critical": return CoffeeVerdict("严重故障", .danger)
        case "maintenance": return CoffeeVerdict("维护中", .warning)
        default: return CoffeeVerdict("服务异常", .warning)
        }
    }

    public static func timezone(_ device: CoffeeBrowserSnapshot, risk: CoffeeRisk?, now: Date = Date()) -> CoffeeVerdict {
        let local = "\(device.timeZone) · UTC\(device.offsetMinutes >= 0 ? "+" : "")\(Double(device.offsetMinutes) / 60)"
        let representative = [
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
            "ZA": "Africa/Johannesburg", "EG": "Africa/Cairo", "NG": "Africa/Lagos", "KE": "Africa/Nairobi"
        ]
        let name = risk?.timezone ?? representative[(risk?.countryCode ?? "").uppercased()]
        let destination = name.flatMap(TimeZone.init(identifier:))
        let detail = [local, name.map { "Claude 出口：\($0)\(risk?.timezone == nil ? "（按地区估算）" : "")" }]
            .compactMap { $0 }.joined(separator: "\n")
        if ["Asia/Shanghai", "Asia/Urumqi"].contains(device.timeZone) {
            return CoffeeVerdict("不推荐使用中国大陆时区", .warning, detail: detail)
        }
        guard let destination else { return CoffeeVerdict(device.timeZone, .info, detail: local) }
        let matches = abs(destination.secondsFromGMT(for: now) / 60 - device.offsetMinutes) <= 60
        return CoffeeVerdict(matches ? "时区一致" : "时区不一致", matches ? .safe : .warning, detail: detail)
    }

    public static func language(_ languages: [String], risk: CoffeeRisk?) -> CoffeeVerdict {
        let map: [String: [String]] = [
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
            "CL": ["es"], "CO": ["es"], "PE": ["es"], "VE": ["es"]
        ]
        let actual = languages.joined(separator: ", ")
        guard let primary = languages.first?.split(separator: "-").first?.lowercased(),
              let expected = map[(risk?.countryCode ?? "").uppercased()] else {
            return CoffeeVerdict(actual.isEmpty ? "未知" : actual, .info)
        }
        let matches = expected.contains(primary)
        return CoffeeVerdict(matches ? "语言一致" : "语言不一致", matches ? .safe : .warning,
                             detail: matches ? actual : "本地：\(actual)\nClaude 出口所在地常用：\(expected.joined(separator: " / "))")
    }
}
