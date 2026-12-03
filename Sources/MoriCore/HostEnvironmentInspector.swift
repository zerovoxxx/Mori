import Darwin
import Foundation

/// Pure-local host environment inspector (zero network I/O):
/// - Multi-NIC physical DNS (`networksetup` + `scutil --dns` scoped)
/// - Active physical NIC IPv6 & global route checks
/// - Host timezone, AppleLocale, system & Claude Desktop AppleLanguages
/// - Fonts, VM (`kern.hv_vmm_present`), GPU model & resolution
/// - CLI multi-installation conflicts & 7 auth override environment variable keys (NEVER values)
public enum HostEnvironmentInspector {
    public static let authOverrideEnvKeys: [String] = [
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_AUTH_TOKEN",
        "CLAUDE_CODE_OAUTH_TOKEN",
        "ANTHROPIC_BASE_URL",
        "CLAUDE_CODE_USE_BEDROCK",
        "CLAUDE_CODE_USE_VERTEX",
        "CLAUDE_CODE_USE_FOUNDRY",
    ]

    public static let chineseOfficeFontPatterns: [String] = [
        "simsun", "simhei", "simkai", "simfang", "msyh", "msjh",
        "dengxian", "wqy", "fzshu", "fzkai", "fzhei", "fangsong",
    ]

    public static let virtualGPUPatterns: [String] = [
        "virtual", "vmware", "parallels", "virtualbox", "swiftshader", "llvmpipe",
    ]

    // MARK: - 1. Multi-NIC Physical DNS (leak.nic_dns)

    public struct ParsedNetworkServiceOrder: Equatable, Sendable {
        public let priority: Int
        public let serviceName: String
        public let hardwarePort: String
        public let device: String
        public let disabled: Bool

        public init(priority: Int, serviceName: String, hardwarePort: String, device: String, disabled: Bool) {
            self.priority = priority
            self.serviceName = serviceName
            self.hardwarePort = hardwarePort
            self.device = device
            self.disabled = disabled
        }
    }

    public struct ParsedScutilDNS: Equatable, Sendable {
        public let globalResolvers: [String]
        public let scopedByDevice: [String: [String]]
        public let unexpectedSupplemental: [String]

        public init(globalResolvers: [String] = [], scopedByDevice: [String: [String]] = [:],
                    unexpectedSupplemental: [String] = []) {
            self.globalResolvers = globalResolvers
            self.scopedByDevice = scopedByDevice
            self.unexpectedSupplemental = unexpectedSupplemental
        }
    }

    public static func inspectNICDNS() -> HostNICDNSObservation {
        inspectNICDNS(isCancelled: { Task.isCancelled })
    }

    static func inspectNICDNS(isCancelled: @escaping @Sendable () -> Bool) -> HostNICDNSObservation {
        inspectNICDNSInternal(isCancelled: isCancelled) { exe, args, timeout in
            Command.run(exe, args, timeout: timeout, isCancelled: isCancelled)
        }
    }

    static func inspectNICDNSInternal(
        isCancelled: @escaping @Sendable () -> Bool = { false },
        runCommand: (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) -> CommandResult
    ) -> HostNICDNSObservation {
        guard !isCancelled() else {
            return HostNICDNSObservation(inspectionError: "物理网卡 DNS 检查已取消。")
        }
        let orderResult = runCommand("/usr/sbin/networksetup", ["-listnetworkserviceorder"], 3)
        guard orderResult.status == 0 else {
            return HostNICDNSObservation(inspectionError: "无法读取 macOS 网络服务顺序（networksetup 失败）。")
        }
        let parsedServices = parsePhysicalServices(from: orderResult.output)
        guard !parsedServices.isEmpty else {
            return HostNICDNSObservation(inspectionError: "未识别到任何物理网卡服务（en*）。")
        }
        guard !isCancelled() else {
            return HostNICDNSObservation(inspectionError: "物理网卡 DNS 检查已取消。")
        }
        let scutilResult = runCommand("/usr/sbin/scutil", ["--dns"], 3)
        guard scutilResult.status == 0 else {
            return HostNICDNSObservation(inspectionError: "无法读取 macOS 实时 DNS 配置（scutil --dns 失败）。")
        }
        let scutilParsed = parseScutilDNS(scutilResult.output)

        var rawServices: [RawPhysicalNICDNS] = []
        rawServices.reserveCapacity(parsedServices.count)
        for svc in parsedServices {
            guard !isCancelled() else {
                return HostNICDNSObservation(inspectionError: "物理网卡 DNS 检查已取消。")
            }
            let state: PhysicalNICState
            if svc.disabled {
                state = .disabled
            } else {
                let infoResult = runCommand("/usr/sbin/networksetup", ["-getinfo", svc.serviceName], 3)
                guard infoResult.status == 0 else {
                    return HostNICDNSObservation(inspectionError: "无法读取物理网络服务 \(svc.serviceName) 的连接状态（networksetup -getinfo 失败）。")
                }
                state = isServiceActive(fromGetInfo: infoResult.output) ? .active : .disconnected
            }
            guard !isCancelled() else {
                return HostNICDNSObservation(inspectionError: "物理网卡 DNS 检查已取消。")
            }
            let dnsResult = runCommand("/usr/sbin/networksetup", ["-getdnsservers", svc.serviceName], 3)
            let parsedDNS: [String]? = dnsResult.status == 0 ? parseNetworksetupDNS(dnsResult.output) : nil
            let scoped = state == .active ? (scutilParsed.scopedByDevice[svc.device] ?? []) : []
            rawServices.append(RawPhysicalNICDNS(
                serviceName: svc.serviceName,
                hardwarePort: svc.hardwarePort,
                device: svc.device,
                priority: svc.priority,
                state: state,
                staticDNS: parsedDNS ?? [],
                staticDNSReadFailed: parsedDNS == nil,
                scopedLiveDNS: scoped
            ))
        }
        return HostNICDNSObservation(
            services: rawServices,
            globalDNS: scutilParsed.globalResolvers,
            unexpectedSupplementalResolvers: scutilParsed.unexpectedSupplemental
        )
    }

    public static func parsePhysicalServices(from output: String) -> [ParsedNetworkServiceOrder] {
        var result: [ParsedNetworkServiceOrder] = []
        var pending: (priority: Int, name: String, disabled: Bool)?
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.range(of: "^\\([0-9*]+\\) ", options: .regularExpression) != nil,
               let closeParen = line.firstIndex(of: ")") {
                let marker = String(line[line.index(after: line.startIndex)..<closeParen])
                let disabledByMarker = marker == "*"
                let priority = Int(marker) ?? (result.count + 1)
                let rawName = String(line[line.index(after: closeParen)...]).trimmingCharacters(in: .whitespaces)
                let disabledByPrefix = rawName.hasPrefix("*")
                let cleanName = disabledByPrefix ? String(rawName.dropFirst()).trimmingCharacters(in: .whitespaces) : rawName
                pending = (priority, cleanName, disabledByMarker || disabledByPrefix)
                continue
            }
            guard let current = pending, line.hasPrefix("(Hardware Port: "),
                  let separator = line.range(of: ", Device: ") else { continue }
            let hardware = String(line.dropFirst("(Hardware Port: ".count).prefix(upTo: separator.lowerBound))
                .trimmingCharacters(in: .whitespaces)
            let device = String(line[separator.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: ") "))
            pending = nil

            let hwLower = hardware.lowercased()
            let excluded = ["bridge", "bluetooth", "firewire", "iphone", "ipad", "utun"]
            if excluded.contains(where: { hwLower.contains($0) }) { continue }
            let included = ["ethernet", "wi-fi", "wi fi", "lan", "usb", "thunderbolt"]
            guard included.contains(where: { hwLower.contains($0) }),
                  device.range(of: "^en[0-9]+$", options: .regularExpression) != nil,
                  !current.name.isEmpty, current.name.utf8.count <= 256 else {
                continue
            }
            if !result.contains(where: { $0.serviceName == current.name && $0.device == device }) {
                result.append(ParsedNetworkServiceOrder(
                    priority: current.priority,
                    serviceName: current.name,
                    hardwarePort: hardware,
                    device: device,
                    disabled: current.disabled
                ))
            }
        }
        return result
    }

    public static func isServiceActive(fromGetInfo output: String) -> Bool {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            for prefix in ["IP address:", "Router:"] {
                if line.hasPrefix(prefix) {
                    let val = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty, val.lowercased() != "none", IPAddress.normalized(val) != nil {
                        return true
                    }
                }
            }
        }
        return false
    }

    public static func parseNetworksetupDNS(_ output: String) -> [String]? {
        let lines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count == 1, lines[0].hasPrefix("There aren't any DNS Servers set on ") { return [] }
        guard !lines.isEmpty, lines.count <= 32,
              lines.allSatisfy({ IPAddress.normalized($0) != nil }) else { return nil }
        return lines.compactMap(IPAddress.normalized)
    }

    public static func parseScutilDNS(_ output: String) -> ParsedScutilDNS {
        var inScopedSection = false
        var globalResolvers: [String] = []
        var globalSeen: Set<String> = []
        var scopedByDevice: [String: [String]] = [:]
        var unexpectedSupplemental: [String] = []
        var suppSeen: Set<String> = []

        var currentDomain: String?
        var currentServers: [String] = []
        var currentDevice: String?
        var currentFlags: String = ""
        var inResolver = false

        func flushBlock() {
            guard inResolver else { return }
            if inScopedSection {
                if let dev = currentDevice, !currentServers.isEmpty {
                    var list = scopedByDevice[dev] ?? []
                    for s in currentServers where !list.contains(s) { list.append(s) }
                    scopedByDevice[dev] = list
                }
            } else {
                if let domain = currentDomain, !domain.isEmpty {
                    let lower = domain.lowercased()
                    let isMDNS = lower == "local" || lower.hasSuffix(".local") || lower.hasSuffix(".arpa")
                        || currentFlags.lowercased().contains("mdns")
                    if !isMDNS {
                        for s in currentServers where suppSeen.insert(s).inserted {
                            unexpectedSupplemental.append(s)
                        }
                    }
                } else {
                    for s in currentServers where globalSeen.insert(s).inserted {
                        globalResolvers.append(s)
                    }
                }
            }
            currentDomain = nil
            currentServers = []
            currentDevice = nil
            currentFlags = ""
            inResolver = false
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("DNS configuration (for scoped queries)") {
                flushBlock()
                inScopedSection = true
                continue
            }
            if line.hasPrefix("resolver #") {
                flushBlock()
                inResolver = true
                continue
            }
            guard inResolver else { continue }
            if line.hasPrefix("domain") && line.contains(":") {
                currentDomain = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("nameserver[") && line.contains(":") {
                let raw = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? ""
                // Strip optional %en0 scope zone from link-local IPv6
                let clean = raw.split(separator: "%", maxSplits: 1).first.map(String.init) ?? raw
                if let norm = IPAddress.normalized(clean) {
                    currentServers.append(norm)
                }
            } else if line.hasPrefix("if_index") && line.contains("(") && line.contains(")") {
                if let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close {
                    currentDevice = String(line[line.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
                }
            } else if line.hasPrefix("flags") && line.contains(":") {
                currentFlags = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? ""
            }
        }
        flushBlock()

        return ParsedScutilDNS(
            globalResolvers: globalResolvers,
            scopedByDevice: scopedByDevice,
            unexpectedSupplemental: unexpectedSupplemental
        )
    }

    // MARK: - 2. IPv6 Bypass Protection (leak.ipv6)

    public static func inspectIPv6() -> HostIPv6Observation {
        inspectIPv6(isCancelled: { Task.isCancelled })
    }

    static func inspectIPv6(isCancelled: @escaping @Sendable () -> Bool) -> HostIPv6Observation {
        guard !isCancelled() else {
            return HostIPv6Observation(inspectionError: "IPv6 旁路检查已取消。")
        }
        let orderResult = Command.run("/usr/sbin/networksetup", ["-listnetworkserviceorder"], timeout: 3, isCancelled: isCancelled)
        guard orderResult.status == 0 else {
            return HostIPv6Observation(inspectionError: "无法读取 macOS 网络服务列表（networksetup 失败）。")
        }
        let physicalServices = parsePhysicalServices(from: orderResult.output)

        var activeList: [HostIPv6Service] = []
        var fallbackPhysical: [HostIPv6Service] = []
        for svc in physicalServices where !svc.disabled {
            guard !isCancelled() else {
                return HostIPv6Observation(inspectionError: "IPv6 旁路检查已取消。")
            }
            let info = Command.run("/usr/sbin/networksetup", ["-getinfo", svc.serviceName], timeout: 3, isCancelled: isCancelled)
            guard info.status == 0 else {
                return HostIPv6Observation(inspectionError: "无法读取物理网络服务 \(svc.serviceName) 的 IPv6 状态（networksetup 失败）。")
            }
            let isActive = isServiceActive(fromGetInfo: info.output)
            let ipv6Enabled = parseIPv6Enabled(fromGetInfo: info.output)
            let item = HostIPv6Service(name: svc.serviceName, device: svc.device, ipv6Enabled: ipv6Enabled, active: isActive)
            if isActive {
                activeList.append(item)
            } else {
                fallbackPhysical.append(item)
            }
        }
        let selectedServices = activeList.isEmpty ? fallbackPhysical : activeList

        guard !isCancelled() else {
            return HostIPv6Observation(inspectionError: "IPv6 旁路检查已取消。")
        }
        let ifconfigRes = Command.run("/sbin/ifconfig", ["-a"], timeout: 3, isCancelled: isCancelled)
        guard ifconfigRes.status == 0 else {
            return HostIPv6Observation(inspectionError: "无法读取本机网卡 IPv6 地址（ifconfig -a 失败）。")
        }
        let globalV6Ifaces = parseGlobalIPv6Interfaces(ifconfigRes.output)
        guard !isCancelled() else {
            return HostIPv6Observation(inspectionError: "IPv6 旁路检查已取消。")
        }
        let routeRes = Command.run("/sbin/route", ["-n", "get", "-inet6", "2606:4700:4700::1111"], timeout: 3, isCancelled: isCancelled)
        let v6Route = routeRes.status == 0 ? LocalInspector.routeInterface(from: routeRes.output) : nil

        return HostIPv6Observation(
            activeServices: selectedServices,
            globalIPv6Interfaces: globalV6Ifaces,
            defaultIPv6RouteInterface: v6Route
        )
    }

    public static func parseAllNetworkServices(_ output: String) -> [(name: String, disabled: Bool)] {
        var services: [(String, Bool)] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("An asterisk (*)") { continue }
            let disabled = line.hasPrefix("*")
            let name = disabled ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line
            if !name.isEmpty { services.append((name, disabled)) }
        }
        return services
    }

    public static func parseIPv6Enabled(fromGetInfo output: String) -> Bool? {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("IPv6:") {
                let value = String(line.dropFirst("IPv6:".count)).trimmingCharacters(in: .whitespaces).lowercased()
                if value == "off" || value == "none" { return false }
                if !value.isEmpty { return true }
            }
        }
        return nil
    }

    public static func parseGlobalIPv6Interfaces(_ output: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        var currentIface: String?
        for line in output.components(separatedBy: .newlines) {
            if !line.hasPrefix("\t") && !line.hasPrefix(" "), let colon = line.firstIndex(of: ":") {
                currentIface = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let iface = currentIface else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("inet6 ") else { continue }
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard tokens.count >= 2 else { continue }
            let rawAddr = String(tokens[1]).split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
            if isGlobalUnicastIPv6(rawAddr), seen.insert(iface).inserted {
                result.append(iface)
            }
        }
        return result
    }

    public static func isGlobalUnicastIPv6(_ rawIP: String) -> Bool {
        guard let norm = IPAddress.normalized(rawIP), norm.contains(":") else { return false }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, norm, &v6) == 1 else { return false }
        let firstByte = withUnsafeBytes(of: &v6) { $0[0] }
        // 2000::/3 => top 3 bits are 001 (0x20...0x3f)
        return (firstByte & 0xe0) == 0x20 && IPAddress.isPublic(norm)
    }

    // MARK: - 3. Host Timezone & Locale / Client Languages

    public static func inspectTimezone() -> HostTimezoneObservation {
        let tz = TimeZone.current
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = readlink("/etc/localtime", &buffer, buffer.count - 1)
        let link = len > 0 ? String(cString: buffer) : nil
        return HostTimezoneObservation(
            identifier: tz.identifier,
            localtimeLink: link,
            offsetMinutes: tz.secondsFromGMT() / 60
        )
    }

    public static func inspectLocale() -> HostLocaleObservation {
        inspectLocale(isCancelled: { Task.isCancelled })
    }

    static func inspectLocale(isCancelled: @escaping @Sendable () -> Bool) -> HostLocaleObservation {
        let localeOut = Command.run("/usr/bin/defaults", ["read", "-g", "AppleLocale"], timeout: 3, isCancelled: isCancelled)
        let appleLocale = localeOut.status == 0
            ? localeOut.output.trimmingCharacters(in: .whitespacesAndNewlines)
            : Locale.current.identifier

        let sysLangOut = Command.run("/usr/bin/defaults", ["read", "-g", "AppleLanguages"], timeout: 3, isCancelled: isCancelled)
        let sysLangs = sysLangOut.status == 0 ? parseDefaultsStringArray(sysLangOut.output) : Locale.preferredLanguages

        let desktopLangOut = Command.run("/usr/bin/defaults", ["read", InstallationDiscovery.desktopBundleIdentifier, "AppleLanguages"], timeout: 3, isCancelled: isCancelled)
        let desktopLangs = desktopLangOut.status == 0 ? parseDefaultsStringArray(desktopLangOut.output) : []

        return HostLocaleObservation(
            appleLocale: appleLocale.isEmpty ? nil : appleLocale,
            systemLanguages: sysLangs,
            desktopLanguages: desktopLangs
        )
    }

    public static func parseDefaultsStringArray(_ output: String) -> [String] {
        var result: [String] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: " \t(),\""))
            if !trimmed.isEmpty { result.append(trimmed) }
        }
        return result
    }

    // MARK: - 4. Host Device (Fonts / VM / GPU)

    public static func inspectHostDevice(fontDirectories: [URL]? = nil) -> HostDeviceObservation {
        inspectHostDevice(fontDirectories: fontDirectories, isCancelled: { Task.isCancelled })
    }

    static func inspectHostDevice(
        fontDirectories: [URL]? = nil,
        isCancelled: @escaping @Sendable () -> Bool
    ) -> HostDeviceObservation {
        inspectHostDeviceInternal(
            fontDirectories: fontDirectories,
            isCancelled: isCancelled,
            readVMPresent: {
                var vmm: Int32 = 0
                var size = MemoryLayout<Int32>.size
                return (sysctlbyname("kern.hv_vmm_present", &vmm, &size, nil, 0) == 0) ? (vmm == 1) : nil
            },
            runCommand: { exe, args, timeout in
                Command.run(exe, args, timeout: timeout, isCancelled: isCancelled)
            }
        )
    }

    static func inspectHostDeviceInternal(
        fontDirectories: [URL]? = nil,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        readVMPresent: () -> Bool?,
        runCommand: (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) -> CommandResult
    ) -> HostDeviceObservation {
        guard !isCancelled() else {
            return HostDeviceObservation(inspectionError: "宿主机设备体检已取消。")
        }
        let dirs = fontDirectories ?? [
            URL(fileURLWithPath: "/Library/Fonts", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Fonts", isDirectory: true),
        ]
        var matchedFonts: [String] = []
        var fontSeen: Set<String> = []
        for dir in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                let ext = item.pathExtension.lowercased()
                guard ["ttf", "ttc", "otf"].contains(ext) else { continue }
                let lower = item.lastPathComponent.lowercased()
                if chineseOfficeFontPatterns.contains(where: { lower.contains($0) }),
                   fontSeen.insert(item.lastPathComponent).inserted {
                    matchedFonts.append(item.lastPathComponent)
                }
            }
        }
        matchedFonts.sort()

        let vmPresent = readVMPresent()

        guard !isCancelled() else {
            return HostDeviceObservation(
                matchedChineseFonts: matchedFonts,
                vmPresent: vmPresent,
                inspectionError: "宿主机设备体检已取消。"
            )
        }
        let gpuRes = runCommand("/usr/sbin/system_profiler", ["SPDisplaysDataType"], 5)
        let gpuReadFailed = gpuRes.status != 0
        let (gpuModel, resolution) = gpuReadFailed ? ("", "") : parseDisplayProfile(gpuRes.output)
        let virtualGPU = isVirtualGPU(gpuModel)

        var errors: [String] = []
        if vmPresent == nil {
            errors.append("无法读取虚拟化标记（sysctl kern.hv_vmm_present 失败）")
        }
        if gpuReadFailed {
            errors.append("无法读取显卡信息（system_profiler 失败或超时）")
        }

        return HostDeviceObservation(
            matchedChineseFonts: matchedFonts,
            vmPresent: vmPresent,
            gpuModel: gpuModel,
            resolution: resolution,
            virtualGPUDetected: virtualGPU,
            inspectionError: errors.isEmpty ? nil : errors.joined(separator: "；")
        )
    }

    public static func parseDisplayProfile(_ output: String) -> (gpu: String, resolution: String) {
        var gpu = ""
        var res = ""
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if gpu.isEmpty && line.hasPrefix("Chipset Model:") {
                gpu = String(line.dropFirst("Chipset Model:".count)).trimmingCharacters(in: .whitespaces)
            } else if res.isEmpty && line.hasPrefix("Resolution:") {
                res = String(line.dropFirst("Resolution:".count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return (gpu, res)
    }

    public static func isVirtualGPU(_ model: String) -> Bool {
        let lower = model.lowercased()
        return virtualGPUPatterns.contains(where: { lower.contains($0) })
    }

    // MARK: - 5. CLI Multi-Installation & Auth Env Hygiene (gate.cli_env)

    public static func inspectCLIEnv(settings: MoriSettings = MoriSettings(),
                                     installations: ClaudeInstallations? = nil,
                                     environment: [String: String] = ProcessInfo.processInfo.environment) -> HostCLIEnvObservation {
        let installs = installations ?? InstallationDiscovery.discover(settings: settings, environment: environment)
        let paths = Array(Set(installs.cliCommands.map { InstallationDiscovery.canonical($0.path) })).sorted()
        let detectedKeys = detectAuthOverrideKeys(in: environment)
        return HostCLIEnvObservation(cliInstallationPaths: paths, detectedAuthEnvKeys: detectedKeys)
    }

    /// Scans ONLY for key presence with non-empty values; NEVER stores or returns values.
    public static func detectAuthOverrideKeys(in environment: [String: String]) -> [String] {
        authOverrideEnvKeys.filter { key in
            guard let val = environment[key] else { return false }
            return !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
