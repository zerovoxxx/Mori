import Foundation
import Darwin
import SystemConfiguration

/// Bounded single-shot commands. No helper, controller, process arguments or private IPC.
enum VPNPageCollector {
    typealias Runner = (String, [String]) async -> CommandResult
    static func run(_ path: String, _ arguments: [String]) async -> CommandResult {
        await Command.runAsync(path, arguments, timeout: 3, maximumOutputBytes: 1_048_576)
    }

    static func configuration(run: Runner = run) async -> NoLockSnapshot {
        var local = NoLockSnapshot()
        let config = await run("/usr/bin/defaults", ["read", "com.noapp", "flutter.config"])
        if config.status == 0 { local.configuration = NoLockInspector.configuration(from: config.output) }
        if local.configuration == nil { local.configurationError = "NoLock 配置不可读或格式无效" }
        let services = await run("/usr/sbin/networksetup", ["-listnetworkserviceorder"])
        if services.status == 0 {
            local.services = NoLockInspector.physicalServices(from: services.output)
            for service in (local.services ?? []).prefix(32) {
                if Task.isCancelled { break }
                let result = await run("/usr/sbin/networksetup", ["-getdnsservers", service.name])
                local.serviceDNS.updateValue(result.status == 0 ? NoLockInspector.dnsServers(from: result.output) : nil,
                                             forKey: service.name)
            }
        }
        return local
    }

    static func sample() async -> VPNPageSample {
        var local = NoLockSnapshot()
        guard !Task.isCancelled else {
            return VPNPageSample(local: local, identity: VPNPageIdentity(enumerationComplete: false))
        }
        if let values = SCDynamicStoreCopyProxies(nil) as? [String: Any] {
            let proxy = SystemProxyParser.parse(values)
            if case .unsupported = proxy { local.proxy = .unsupported("PAC 或其他未确认模式") }
            else { local.proxy = proxy }
        }
        let interfaces = await run("/sbin/ifconfig", ["-l"])
        if interfaces.status == 0 {
            local.interfaces = Set(interfaces.output.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        }
        for address in ["1.1.1.1", "8.8.8.8"] {
            let route = await run("/sbin/route", ["-n", "get", address])
            local.routes.append(route.status == 0 ? LocalInspector.routeInterface(from: route.output) : nil)
        }
        let endpoint: ProxyEndpoint
        if case .https(let actual)? = local.proxy, VPNPageInspector.isFixedEndpoint(actual) { endpoint = actual }
        else { endpoint = ProxyEndpoint(host: "127.0.0.1", port: 7892)! }
        let hosts = endpoint.host == "localhost" ? ["127.0.0.1", "::1"] : [endpoint.host]
        let connection = Task.detached {
            hosts.map { LocalInspector.checkEndpoint(ProxyEndpoint(host: $0, port: endpoint.port)!) }
        }
        let checks = await withTaskCancellationHandler(operation: { await connection.value }, onCancel: { connection.cancel() })
        let reachable = zip(hosts, checks).compactMap { $1 == .reachable ? $0 : nil }
        local.endpointReachability = !reachable.isEmpty ? .reachable : (checks.allSatisfy { $0 == .refused } ? .refused : .unavailable)
        var evidence = await identity(reachability: local.endpointReachability, hosts: Set(reachable.isEmpty ? hosts : reachable))
        evidence.selectedHost = reachable.first
        if checks.contains(.unavailable) { evidence.ownershipKnown = false }
        return VPNPageSample(local: local, identity: evidence)
    }

    struct ProcessRow { let pid: Int32; let executable: String }

    static func processRows(_ result: CommandResult) -> [ProcessRow]? {
        guard result.status == 0, result.output.hasSuffix("\n"), !result.output.isEmpty else { return nil }
        var rows: [ProcessRow] = []
        for line in result.output.split(separator: "\n") {
            let pid = line.split(whereSeparator: { $0.isWhitespace }).first.flatMap { Int32($0) }
            if pid == 0 || pid == 1 { continue }
            let fields = line.split(maxSplits: 7, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard fields.count == 8, let pid, pid > 1, Int64(fields[1]) != nil else { return nil }
            rows.append(ProcessRow(pid: pid, executable: String(fields[7]).trimmingCharacters(in: .whitespaces)))
        }
        return rows.isEmpty ? nil : rows
    }

    static func actual(pid: Int32) -> (path: String, started: UInt64)? {
        // PROC_PIDTBSDINFO can deny a root core while proc_pidpath remains readable.
        // KERN_PROC_PID supplies only kernel process metadata, never KERN_PROCARGS/credentials.
        var info = kinfo_proc()
        var request: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&request, u_int(request.count), &info, &size, nil, 0) == 0,
              size == MemoryLayout<kinfo_proc>.size, info.kp_proc.p_pid == pid,
              info.kp_proc.p_stat != Int8(SZOMB) else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        guard start.tv_sec > 0, start.tv_usec >= 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let count = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard count > 0 else { return nil } // Deliberately no KERN_PROCARGS fallback.
        let path = String(cString: buffer)
        guard path.hasPrefix("/") else { return nil }
        return (URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
                UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec))
    }

    static let candidateNames: Set<String> = ["Nolock", "NolockCore", "clash-verge", "verge-mihomo", "verge-mihomo-alpha"]

    static func classify(path: String, metadata: [String: Any]?) -> (VPNPageClient, VPNPageRole) {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        let role: VPNPageRole = ["NolockCore", "verge-mihomo", "verge-mihomo-alpha"].contains(name) ? .core
            : (["Nolock", "clash-verge"].contains(name) ? .gui : .other)
        guard candidateNames.contains(name) else { return (.other, role) }
        guard path.contains(".app/Contents/MacOS/"),
              url.deletingLastPathComponent().lastPathComponent == "MacOS" else { return (.other, role) }
        guard let metadata else { return (.unknown, role) }
        let executable = metadata["CFBundleExecutable"] as? String
        let product = (metadata["CFBundleDisplayName"] as? String) ?? (metadata["CFBundleName"] as? String)
        if metadata["CFBundleIdentifier"] as? String == "com.noapp", executable == "Nolock",
           product?.lowercased() == "nolock", ["Nolock", "NolockCore"].contains(name) { return (.noLock, role) }
        if product == "AKClash", executable == "clash-verge",
           ["clash-verge", "verge-mihomo", "verge-mihomo-alpha"].contains(name) { return (.akClash, role) }
        return (.other, role)
    }

    static func instance(pid: Int32) -> VPNPageInstance? {
        guard let value = actual(pid: pid) else { return nil }
        let root = URL(fileURLWithPath: value.path).deletingLastPathComponent().deletingLastPathComponent()
        let info = root.appendingPathComponent("Info.plist")
        var metadata: [String: Any]?
        if let size = try? info.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 262_144,
           let data = try? Data(contentsOf: info) {
            metadata = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
        let (client, role) = classify(path: value.path, metadata: metadata)
        return VPNPageInstance(pid: pid, started: value.started, path: value.path, client: client, role: role)
    }

    struct Listeners: Equatable {
        var hosts: Set<String> = []
        var endpoint: Bool { !hosts.isEmpty }
        var tunnels: Set<String> = []
    }

    private static func loopback(_ address: String, family: String?) -> String? {
        switch address {
        case "127.0.0.1:7892", "127.0.0.1.7892", "0.0.0.0:7892": return family != "IPv6" ? "127.0.0.1" : nil
        case "[::1]:7892", "::1.7892", "::1:7892", "[::]:7892", "::.7892": return family != "IPv4" ? "::1" : nil
        case "*:7892", "*.7892": return family == "IPv4" ? "127.0.0.1" : (family == "IPv6" ? "::1" : nil)
        default: return nil
        }
    }

    /// Only local TCP Listen rows survive; Established remote connections are discarded.
    static func nettop(_ result: CommandResult, pid: Int32) -> Listeners? {
        guard result.status == 0, result.output.hasSuffix("\n") else { return nil }
        let rows = result.output.split(separator: "\n").map {
            var fields = $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            // Native nettop CSV terminates each record with a delimiter on current macOS.
            if fields.count == 4 && fields.last == "" { fields.removeLast() }
            return fields
        }
        guard rows.first == ["", "interface", "state"],
              rows.contains(where: { $0.count == 3 && $0[0].hasSuffix(".\(pid)") }) else { return nil }
        var value = Listeners()
        var foundTarget = false
        for fields in rows.dropFirst() {
            guard fields.count == 3 else { return nil }
            if fields[1].isEmpty && fields[2].isEmpty && !fields[0].contains(" ") {
                guard !foundTarget, fields[0].hasSuffix(".\(pid)") else { return nil }
                foundTarget = true
                continue
            }
            guard foundTarget, ["tcp4 ", "tcp6 ", "udp4 ", "udp6 "].contains(where: fields[0].hasPrefix) else { return nil }
            guard fields[2] == "Listen", fields[0].hasPrefix("tcp"),
                  let end = fields[0].range(of: "<->"), let start = fields[0].firstIndex(of: " ") else { continue }
            guard ["*:*", "*.*"].contains(String(fields[0][end.upperBound...])) else { return nil }
            let address = String(fields[0][fields[0].index(after: start)..<end.lowerBound])
            if (fields[1].isEmpty || fields[1] == "lo0"),
               let host = loopback(address, family: fields[0].hasPrefix("tcp4 ") ? "IPv4" : "IPv6") { value.hosts.insert(host) }
            if fields[1].range(of: "^(utun|tun|tap|ppp)[0-9]+$", options: .regularExpression) != nil { value.tunnels.insert(fields[1]) }
        }
        return value
    }

    static func lsof(_ result: CommandResult) -> [String: Set<Int32>]? {
        guard result.status == 0, result.output.hasSuffix("\n"), !result.output.isEmpty else { return nil }
        var pids: [String: Set<Int32>] = [:]
        var family: String?
        var current: Int32?
        var hasName = false
        for line in result.output.split(separator: "\n") {
            if line.hasPrefix("p"), let pid = Int32(line.dropFirst()), pid > 1 {
                if current != nil && !hasName { return nil }
                current = pid
                family = nil
                hasName = false
            } else if line == "tIPv4" || line == "tIPv6" {
                family = String(line.dropFirst())
            } else if line.hasPrefix("n"), line.hasSuffix(":7892"), let pid = current {
                hasName = true
                let address = String(line.dropFirst())
                if let host = loopback(address, family: family) { pids[host, default: []].insert(pid) }
                else if address == "*:7892" && family == nil { pids["*", default: []].insert(pid) }
                family = nil
            } else { return nil }
        }
        guard hasName else { return nil }
        return pids.isEmpty ? nil : pids
    }

    static func identity(reachability: ProxyReachability, hosts: Set<String> = ["127.0.0.1"], run: Runner = run,
                         resolve: (Int32) -> VPNPageInstance? = instance) async -> VPNPageIdentity {
        var identity = VPNPageIdentity()
        let processes = await run("/bin/ps", ["-axo", "pid=,uid=,lstart=,comm="])
        guard let rows = processRows(processes) else { identity.enumerationComplete = false; return identity }
        for row in rows where candidateNames.contains(URL(fileURLWithPath: row.executable).lastPathComponent) {
            if let value = resolve(row.pid) { identity.instances.append(value) }
            else { identity.enumerationComplete = false }
        }
        let port = await run("/usr/sbin/lsof", ["-nP", "-iTCP:7892", "-sTCP:LISTEN", "-Fptn"])
        var bindings = lsof(port) ?? [:]
        let cores = identity.instances.filter { $0.role == .core }
        if cores.count > 8 { identity.enumerationComplete = false }
        for core in cores.prefix(8) {
            if Task.isCancelled { identity.enumerationComplete = false; break }
            let result = await run("/usr/bin/nettop", ["-n", "-L", "1", "-p", String(core.pid), "-J", "interface,state"])
            if let listeners = nettop(result, pid: core.pid) {
                for host in listeners.hosts { bindings[host, default: []].insert(core.pid) }
                identity.tunnelListeners[core.pid] = listeners.tunnels
            }
        }
        let ownerPIDs = Set(hosts.flatMap { bindings[$0] ?? [] })
        for pid in ownerPIDs.sorted() {
            if let value = resolve(pid) {
                identity.owners.append(value)
                if [.noLock, .akClash].contains(value.client) && !identity.instances.contains(value) {
                    identity.enumerationComplete = false
                }
            } else { identity.enumerationComplete = false }
        }
        // Root-invisible lsof emptiness alone never proves absence of listeners.
        identity.ownershipKnown = bindings["*"] == nil && ((!identity.owners.isEmpty && hosts.allSatisfy { bindings[$0]?.isEmpty == false })
            || (reachability == .refused && ownerPIDs.isEmpty))
        var invalidPIDs: Set<Int32> = []
        for value in identity.instances + identity.owners {
            if resolve(value.pid) != value {
                identity.enumerationComplete = false
                invalidPIDs.insert(value.pid)
            }
        }
        if !invalidPIDs.isEmpty {
            // A PID that vanished/restarted cannot retain an old core, listener or TUN claim.
            // Incompleteness stays explicit: removing stale evidence does not prove absence.
            if identity.owners.contains(where: { invalidPIDs.contains($0.pid) }) { identity.ownershipKnown = false }
            identity.instances.removeAll { invalidPIDs.contains($0.pid) }
            identity.owners.removeAll { invalidPIDs.contains($0.pid) }
            identity.tunnelListeners = identity.tunnelListeners.filter { !invalidPIDs.contains($0.key) }
        }
        identity.instances.sort { $0.pid < $1.pid }
        return identity
    }
}
