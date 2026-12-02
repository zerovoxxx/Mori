import Darwin
import Foundation

/// Pure-Swift BSD UDP Socket RFC 5389 STUN probe across 4 servers (domestic + international).
/// Respects `.systemHTTPS` no-blind-UDP default and strictly bounds per-server (2s) & total (4s) timeouts.
public enum STUNProbe {
    public struct Server: Equatable, Sendable {
        public let host: String
        public let port: UInt16

        public init(host: String, port: UInt16) {
            self.host = host
            self.port = port
        }
    }

    public static let defaultServers: [Server] = [
        Server(host: "stun.miwifi.com", port: 3478),
        Server(host: "stun.chat.bilibili.com", port: 3478),
        Server(host: "stun.l.google.com", port: 19302),
        Server(host: "stun.cloudflare.com", port: 3478),
    ]

    public static let magicCookie: UInt32 = 0x2112_A442
    private static let bindingRequestType: UInt16 = 0x0001
    private static let bindingSuccessType: UInt16 = 0x0101
    private static let attrMappedAddress: UInt16 = 0x0001
    private static let attrXorMappedAddress: UInt16 = 0x0020

    public static func randomTransactionID() -> Data {
        var bytes = [UInt8](repeating: 0, count: 12)
        arc4random_buf(&bytes, bytes.count)
        return Data(bytes)
    }

    public static func buildBindingRequest(transactionID: Data = randomTransactionID()) -> Data {
        var txn = transactionID
        if txn.count != 12 {
            txn = Data(repeating: 0, count: 12)
        }
        var packet = Data(capacity: 20)
        var typeBE = bindingRequestType.bigEndian
        var lengthBE = UInt16(0).bigEndian
        var cookieBE = magicCookie.bigEndian
        withUnsafeBytes(of: &typeBE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &lengthBE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &cookieBE) { packet.append(contentsOf: $0) }
        packet.append(txn)
        return packet
    }

    /// Parses an RFC 5389 Binding Success Response and returns the mapped IPv4/IPv6 string.
    public static func parseBindingResponse(_ data: Data, expectedTransactionID: Data) -> String? {
        guard data.count >= 20, expectedTransactionID.count == 12 else { return nil }
        let bytes = [UInt8](data)
        let msgType = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
        let msgLen = Int((UInt16(bytes[2]) << 8) | UInt16(bytes[3]))
        let cookie = (UInt32(bytes[4]) << 24) | (UInt32(bytes[5]) << 16) | (UInt32(bytes[6]) << 8) | UInt32(bytes[7])
        guard msgType == bindingSuccessType,
              cookie == magicCookie,
              20 + msgLen <= bytes.count,
              Data(bytes[8..<20]) == expectedTransactionID else { return nil }

        let limit = 20 + msgLen
        var pos = 20
        var fallbackMapped: String?
        while pos + 4 <= limit {
            let attrType = (UInt16(bytes[pos]) << 8) | UInt16(bytes[pos + 1])
            let attrLen = Int((UInt16(bytes[pos + 2]) << 8) | UInt16(bytes[pos + 3]))
            pos += 4
            guard pos + attrLen <= limit else { break }
            let val = Array(bytes[pos..<(pos + attrLen)])
            if attrType == attrXorMappedAddress {
                if let ip = decodeAddressAttribute(val, xor: true, transactionID: expectedTransactionID) {
                    return ip
                }
            } else if attrType == attrMappedAddress, fallbackMapped == nil {
                fallbackMapped = decodeAddressAttribute(val, xor: false, transactionID: expectedTransactionID)
            }
            let padded = (attrLen + 3) & ~3
            pos += padded
        }
        return fallbackMapped
    }

    private static func decodeAddressAttribute(_ val: [UInt8], xor: Bool, transactionID: Data) -> String? {
        guard val.count >= 4 else { return nil }
        let family = val[1]
        if family == 0x01 {
            guard val.count >= 8 else { return nil }
            var addrBytes = Array(val[4..<8])
            if xor {
                let cookieBytes: [UInt8] = [0x21, 0x12, 0xa4, 0x42]
                for i in 0..<4 { addrBytes[i] ^= cookieBytes[i] }
            }
            var addr = in_addr()
            addrBytes.withUnsafeBytes { raw in
                withUnsafeMutableBytes(of: &addr.s_addr) { dst in
                    dst.copyMemory(from: raw)
                }
            }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        } else if family == 0x02 {
            guard val.count >= 20 else { return nil }
            var addrBytes = Array(val[4..<20])
            if xor {
                let mask: [UInt8] = [0x21, 0x12, 0xa4, 0x42] + [UInt8](transactionID)
                for i in 0..<16 { addrBytes[i] ^= mask[i] }
            }
            var addr6 = in6_addr()
            addrBytes.withUnsafeBytes { raw in
                withUnsafeMutableBytes(of: &addr6) { dst in
                    dst.copyMemory(from: raw)
                }
            }
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &addr6, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        }
        return nil
    }

    /// Transport-aware entry point: skips blind UDP packets when transport is unconfirmed or `.systemHTTPS` unless `force == true`.
    public static func inspect(transport: NetworkTransport?,
                               force: Bool = false,
                               servers: [Server] = defaultServers,
                               perServerTimeout: TimeInterval = 2.0,
                               overallTimeout: TimeInterval = 4.0) async -> STUNObservation {
        guard let transport else {
            guard force else {
                return STUNObservation(mode: .skippedNoTransport, error: "网络路径未确认，未发送直连 UDP STUN 包")
            }
            return await queryServers(servers, mode: .forcedSystemHTTPS, perServerTimeout: perServerTimeout, overallTimeout: overallTimeout)
        }
        if case .systemHTTPS = transport, !force {
            return STUNObservation(mode: .skippedSystemHTTPS)
        }
        let mode: STUNExecutionMode = {
            if case .systemHTTPS = transport { return .forcedSystemHTTPS }
            return .autoTunnel
        }()
        return await queryServers(servers, mode: mode, perServerTimeout: perServerTimeout, overallTimeout: overallTimeout)
    }

    /// Runs 4-source UDP STUN queries bounded strictly by `overallTimeout` even if blocking C `getaddrinfo` stalls.
    public static func queryServers(_ servers: [Server],
                                    mode: STUNExecutionMode,
                                    perServerTimeout: TimeInterval = 2.0,
                                    overallTimeout: TimeInterval = 4.0) async -> STUNObservation {
        guard !servers.isEmpty else {
            return STUNObservation(mode: mode, mappedIPs: [], respondedServers: [])
        }
        let clampedOverall = max(0.2, overallTimeout)
        let deadlineNs = DispatchTime.now().uptimeNanoseconds + UInt64(clampedOverall * 1_000_000_000)
        let cancelFlag = STUNCancellation()
        let collector = STUNBatchCollector(total: servers.count, mode: mode)

        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                collector.attach(continuation: continuation)
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + clampedOverall)
                timer.setEventHandler {
                    cancelFlag.cancel()
                    collector.finishEarly()
                    timer.cancel()
                }
                timer.resume()
                collector.attach(timer: timer)

                for server in servers {
                    DispatchQueue.global(qos: .utility).async {
                        let ip = querySingleServerSync(
                            server,
                            perServerTimeout: perServerTimeout,
                            deadlineNs: deadlineNs,
                            isCancelled: { cancelFlag.isCancelled }
                        )
                        collector.record(label: "\(server.host):\(server.port)", ip: ip)
                    }
                }
            }
        }, onCancel: {
            cancelFlag.cancel()
            collector.finishEarly()
        })
    }

    /// Blocking single-server UDP STUN query with strict deadline and guaranteed FD closure.
    public static func querySingleServerSync(_ server: Server,
                                             perServerTimeout: TimeInterval = 2.0,
                                             deadlineNs: UInt64? = nil,
                                             isCancelled: () -> Bool = { false }) -> String? {
        guard !isCancelled() else { return nil }
        let now = DispatchTime.now().uptimeNanoseconds
        let localDeadline = now + UInt64(max(0.1, perServerTimeout) * 1_000_000_000)
        let endNs = deadlineNs.map { min(localDeadline, $0) } ?? localDeadline
        guard endNs > now else { return nil }

        var hints = addrinfo()
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_family = AF_UNSPEC
        if IPAddress.normalized(server.host) != nil {
            hints.ai_flags = AI_NUMERICHOST
        }
        var resultList: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(server.host, String(server.port), &hints, &resultList) == 0,
              let head = resultList else { return nil }
        defer { freeaddrinfo(head) }

        // Prefer IPv4 address first, fallback to first AF_INET6.
        var chosen: UnsafeMutablePointer<addrinfo>? = nil
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let current = cursor {
            if current.pointee.ai_family == AF_INET {
                chosen = current
                break
            } else if current.pointee.ai_family == AF_INET6 && chosen == nil {
                chosen = current
            }
            cursor = current.pointee.ai_next
        }
        guard let target = chosen, let addr = target.pointee.ai_addr else { return nil }
        guard !isCancelled(), DispatchTime.now().uptimeNanoseconds < endNs else { return nil }

        let fd = Darwin.socket(target.pointee.ai_family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return nil }

        let txnID = randomTransactionID()
        let request = buildBindingRequest(transactionID: txnID)
        let sent = request.withUnsafeBytes { raw in
            Darwin.sendto(fd, raw.baseAddress, raw.count, 0, addr, target.pointee.ai_addrlen)
        }
        guard sent == request.count else { return nil }

        var buffer = [UInt8](repeating: 0, count: 1024)
        while !isCancelled() {
            let currentNs = DispatchTime.now().uptimeNanoseconds
            if currentNs >= endNs { return nil }
            let remainingMs = Int32(min(50, max(1, (endNs - currentNs) / 1_000_000)))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, remainingMs)
            if ready < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if ready == 0 { continue }
            if pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { return nil }
            if pfd.revents & Int16(POLLIN) != 0 {
                let n = Darwin.recv(fd, &buffer, buffer.count, 0)
                if n > 0 {
                    if let mapped = parseBindingResponse(Data(buffer.prefix(n)), expectedTransactionID: txnID) {
                        return mapped
                    }
                } else if n < 0 && (errno == EAGAIN || errno == EINTR) {
                    continue
                } else {
                    return nil
                }
            }
        }
        return nil
    }
}

private final class STUNCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

private final class STUNBatchCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int
    private let mode: STUNExecutionMode
    private var remaining: Int
    private var ips: [String] = []
    private var seen: Set<String> = []
    private var responded: [String] = []
    private var finished = false
    private var continuation: CheckedContinuation<STUNObservation, Never>?
    private var timer: DispatchSourceTimer?

    init(total: Int, mode: STUNExecutionMode) {
        self.total = total
        self.remaining = total
        self.mode = mode
    }

    func attach(continuation: CheckedContinuation<STUNObservation, Never>) {
        let immediate: STUNObservation? = lock.withLock {
            if finished {
                return STUNObservation(mode: mode, mappedIPs: ips, respondedServers: responded.sorted())
            }
            self.continuation = continuation
            return nil
        }
        if let immediate { continuation.resume(returning: immediate) }
    }

    func attach(timer: DispatchSourceTimer) {
        let cancelNow: Bool = lock.withLock {
            if finished { return true }
            self.timer = timer
            return false
        }
        if cancelNow { timer.cancel() }
    }

    func record(label: String, ip: String?) {
        let resumePair: (CheckedContinuation<STUNObservation, Never>?, STUNObservation?, DispatchSourceTimer?) = lock.withLock {
            guard !finished else { return (nil, nil, nil) }
            if let ip, let norm = IPAddress.normalized(ip) {
                responded.append(label)
                if seen.insert(norm).inserted { ips.append(norm) }
            }
            remaining -= 1
            guard remaining <= 0 else { return (nil, nil, nil) }
            finished = true
            let obs = STUNObservation(mode: mode, mappedIPs: ips, respondedServers: responded.sorted())
            let cont = continuation
            let t = timer
            continuation = nil
            timer = nil
            return (cont, obs, t)
        }
        resumePair.2?.cancel()
        if let cont = resumePair.0, let obs = resumePair.1 {
            cont.resume(returning: obs)
        }
    }

    func finishEarly() {
        let resumePair: (CheckedContinuation<STUNObservation, Never>?, STUNObservation?, DispatchSourceTimer?) = lock.withLock {
            guard !finished else { return (nil, nil, nil) }
            finished = true
            let obs = STUNObservation(mode: mode, mappedIPs: ips, respondedServers: responded.sorted())
            let cont = continuation
            let t = timer
            continuation = nil
            timer = nil
            return (cont, obs, t)
        }
        resumePair.2?.cancel()
        if let cont = resumePair.0, let obs = resumePair.1 {
            cont.resume(returning: obs)
        }
    }
}
