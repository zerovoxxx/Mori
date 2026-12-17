import Darwin
import XCTest
@testable import MoriCore

final class IPIntelligenceAndLeakTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: - AC-07: Net.Coffee, Custom HTTPS, SecretStore, DiagnosticsExporter, IP2PROXY.BIN, ASN Fallback

    func testAC07_NetCoffeeProviderParsesRiskScoreAndFlags() async {
        let json = """
        {
          "ip": "8.8.8.8",
          "cidr": "8.8.8.0/24",
          "trust_score": 88.5,
          "country": "Japan",
          "countryCode": "JP",
          "city": "Tokyo",
          "asn": 15169,
          "asOrganization": "Example Net",
          "isResidential": true,
          "is_datacenter": false,
          "is_vpn": false,
          "is_proxy": false,
          "is_tor": false,
          "is_crawler": false,
          "is_abuser": false,
          "timezone": "Asia/Tokyo"
        }
        """
        let provider = NetCoffeeProvider { url, _, _, _ in
            XCTAssertEqual(url.absoluteString, "https://ip.net.coffee/api/iprisk/8.8.8.8")
            return (Data(json.utf8), 200)
        }
        let result = await provider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        guard case .success(let data) = result else { return XCTFail("Expected success, got \(result)") }
        XCTAssertEqual(data.trustScore, 88.5)
        XCTAssertEqual(data.countryCode, "JP")
        XCTAssertEqual(data.isResidential, true)
        XCTAssertEqual(data.isVPN, false)
        XCTAssertEqual(data.isProxy, false)
        XCTAssertEqual(data.isTor, false)
        XCTAssertEqual(data.isCrawler, false)
        XCTAssertEqual(data.isAbuser, false)
    }

    func testAC07_CustomHTTPSRejectsHTTPNormalizesTwoPassAndProtectsSecret() async throws {
        let dir = try tempDir()
        // Reject non-https URLs
        let httpProvider = CustomHTTPSReputationProvider(endpointURL: "http://rep.example/check", apiKey: "k", cacheDirectory: dir) { _, _, _, _ in
            XCTFail("HTTP URL must be rejected before fetching")
            return (Data(), 200)
        }
        let rejected = await httpProvider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertNotNil(rejected.error)

        // Two-pass key normalization: exact match takes precedence over suffix match;
        // e.g. `is_proxy: false` + `residential_proxy: true` -> exact `is_proxy` wins, while standalone `residential_proxy` matches!
        let payloadA: [String: Any] = [
            "fraud_score": 76,
            "residential_proxy": true,
            "abuse_confidence_score": 3,
            "is_vpn": false,
            "is_tor": false,
            "is_hosting": true,
        ]
        let normA = CustomHTTPSReputationProvider.normalizePayload(payloadA, ip: "8.8.8.8")
        XCTAssertEqual(normA.riskScore, 76)
        XCTAssertEqual(normA.isProxy, true)
        XCTAssertEqual(normA.blacklistCount, 3)
        XCTAssertEqual(normA.isDatacenter, true)
        XCTAssertEqual(normA.isResidential, false)

        // Verify header delivery, URL-bound AuditSecretStore, and DiagnosticsExporter redaction
        let secret = "sk-live-secret-do-not-leak-8842"
        let endpoint = "https://rep.example.com/v1/ip"
        let secretStore = AuditSecretStore(directory: dir)
        try secretStore.saveKey(secret, for: endpoint)
        var st = stat()
        XCTAssertEqual(stat(secretStore.url.path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, 0o600)
        XCTAssertEqual(secretStore.loadKey(for: endpoint), secret)
        // Changing URL must NOT reuse the old key!
        XCTAssertNil(secretStore.loadKey(for: "https://other-host.example.com/v1/ip"))

        final class HeaderCapture: @unchecked Sendable {
            private let lock = NSLock()
            private var value: [String: String] = [:]
            func set(_ headers: [String: String]) { lock.withLock { value = headers } }
            func get() -> [String: String] { lock.withLock { value } }
        }
        let capturedHeaders = HeaderCapture()
        let httpsProvider = CustomHTTPSReputationProvider(
            endpointURL: endpoint,
            apiKey: secretStore.loadKey(for: endpoint),
            cacheDirectory: dir
        ) { url, _, _, headers in
            XCTAssertFalse(url.absoluteString.contains(secret))
            capturedHeaders.set(headers)
            let body = #"{"fraud_score": 82, "is_proxy": true, "is_vpn": false, "is_tor": false, "blacklist_count": 2}"#
            return (Data(body.utf8), 200)
        }
        let outcome = await httpsProvider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertEqual(capturedHeaders.get()["X-API-Key"], secret)
        guard case .success(let intel) = outcome else { return XCTFail("Expected success") }

        var settings = MoriSettings()
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = endpoint
        var snap = AuditObservationSnapshot()
        snap.exit = .known(ExitObservation(ip: "8.8.8.8", country: "JP"))
        snap.intelligence = .success(intel)
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
        let reportJSON = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        XCTAssertFalse(reportJSON.contains(secret))

        let exported = try DiagnosticsExporter.encodeJSON(
            settings: settings,
            report: report,
            customAPIKeyConfigured: true,
            extraSecrets: [secret]
        )
        let exportedText = String(decoding: exported, as: UTF8.self)
        XCTAssertFalse(exportedText.contains(secret))
        XCTAssertFalse(exportedText.contains("8.8.8.8"))
        XCTAssertTrue(exportedText.contains("\"customAPIKeyConfigured\" : true"))
    }

    /// Synthetic PX7 binary database fixture (no vendor data).
    private func makeSyntheticPX7BIN(usageType: String = "ISP", proxyType: String = "RES",
                                     ipv4CountOverride: UInt32? = nil, corruptIndexLoop: Bool = false) -> Data {
        let headerSize = 64
        let colCount = 10
        let rowSize = 4 * colCount
        var data = Data(repeating: 0, count: headerSize + rowSize + 4)
        data[0] = 7              // PX7
        data[1] = UInt8(colCount)
        data[2] = 26             // year
        data[29] = 2             // IP2Proxy productCode

        func putU32(_ value: UInt32, at offset: Int) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        putU32(ipv4CountOverride ?? 1, at: 5)
        putU32(UInt32(headerSize + 1), at: 9) // 1-based base offset
        if corruptIndexLoop {
            // Point index base at invalid out-of-bounds offset to trigger safe read-limit / bounds failure
            putU32(0x7fff_0000, at: 21)
        }
        // Row 0: 8.8.8.0 ..< 8.8.9.0
        putU32(0x0808_0800, at: headerSize)
        putU32(0x0808_0900, at: headerSize + rowSize)

        let fields: [String] = [
            proxyType,
            "US",
            "-",
            "-",
            "Example ISP",
            "-",
            usageType,
            "15169",
            "Example Network",
        ]
        for (idx, field) in fields.enumerated() {
            let offset = UInt32(data.count)
            putU32(offset, at: headerSize + 4 * (idx + 1))
            let bytes = Array(field.utf8)
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        return data
    }

    func testAC07_IP2ProxyBinaryReaderParsesValidAndBoundsMalformedFixtures() throws {
        let dir = try tempDir()
        let binURL = dir.appendingPathComponent("IP2PROXY.BIN")
        try makeSyntheticPX7BIN(usageType: "ISP/MOB", proxyType: "VPN").write(to: binURL)

        let reader = IP2ProxyBinaryReader(databasePath: binURL.path)
        let hit = reader.lookupSync(ip: "8.8.8.8")
        guard case .success(let info) = hit else { return XCTFail("Expected IP2Proxy hit, got \(hit)") }
        XCTAssertEqual(info.countryCode, "US")
        XCTAssertEqual(info.proxyType, "VPN")
        XCTAssertEqual(info.isVPN, true)
        XCTAssertEqual(info.isProxy, true)
        XCTAssertEqual(info.usageType, "ISP/MOB")
        XCTAssertEqual(info.asn, 15169)
        XCTAssertEqual(info.organization, "Example Network")

        // Out-of-range IP misses cleanly
        XCTAssertNotNil(reader.lookupSync(ip: "8.8.9.1").error)

        // Corrupt huge-count / cyclic-index fixture aborts safely within 128 reads without hanging
        let badURL = dir.appendingPathComponent("CORRUPT.BIN")
        try makeSyntheticPX7BIN(ipv4CountOverride: 0xffff_fffe, corruptIndexLoop: true).write(to: badURL)
        let badReader = IP2ProxyBinaryReader(databasePath: badURL.path, maxReads: 128)
        let start = Date()
        let badResult = badReader.lookupSync(ip: "8.8.8.8")
        XCTAssertNotNil(badResult.error)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }

    func testAC07_ASNFallbackClassifiesPeeringDBCableDSLISPAsResidential() async {
        let base = IPIntelligenceData(providerName: "Custom", providerKind: .customHTTPS, ip: "8.8.8.8")
        let fallback = ASNFallbackInspector { url, _, _, _ in
            if url.host == "ipinfo.io" {
                return (Data(#"{"org":"AS7922 Comcast Cable","country":"US","city":"New York"}"#.utf8), 200)
            }
            if url.host == "www.peeringdb.com" {
                return (Data(#"{"data":[{"asn":7922,"info_type":"Cable/DSL/ISP"}]}"#.utf8), 200)
            }
            return (Data(), 404)
        }
        let enriched = await fallback.enrich(base, ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertEqual(enriched.asn, 7922)
        XCTAssertEqual(enriched.isResidential, true)
        XCTAssertEqual(enriched.isDatacenter, false)
    }

    // MARK: - AC-08: Multi-NIC Physical DNS, STUN, Authoritative DNS, IPv6, Host Fingerprint, CLI Env

    func testAC08_MultiNICPhysicalDNSParsingAndEvaluationMatrix() {
        let serviceOrder = """
        An asterisk (*) denotes that a network service is disabled.
        (1) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)

        (2) USB 10/100/1000 LAN
        (Hardware Port: USB 10/100/1000 LAN, Device: en7)

        (3) Thunderbolt Ethernet Slot 1
        (Hardware Port: Thunderbolt Ethernet, Device: en5)

        (4) Office LAN Profile
        (Hardware Port: USB 10/100/1000 LAN, Device: en7)

        (*) Disabled Ethernet
        (Hardware Port: Ethernet, Device: en6)

        (6) Thunderbolt Bridge
        (Hardware Port: Thunderbolt Bridge, Device: bridge0)

        (7) iPhone USB
        (Hardware Port: iPhone USB, Device: en9)

        (8) Bluetooth PAN
        (Hardware Port: Bluetooth PAN, Device: en8)
        """
        let parsed = HostEnvironmentInspector.parsePhysicalServices(from: serviceOrder)
        // Bridge, iPhone, Bluetooth excluded; same-port dual service (en7) & disabled (en6) preserved!
        XCTAssertEqual(parsed.map(\.serviceName), [
            "Wi-Fi", "USB 10/100/1000 LAN", "Thunderbolt Ethernet Slot 1", "Office LAN Profile", "Disabled Ethernet"
        ])
        XCTAssertEqual(parsed.last?.disabled, true)

        let scutilOutput = """
        DNS configuration
        resolver #1
          nameserver[0] : 1.1.1.1
          flags    : Request A records

        DNS configuration (for scoped queries)
        resolver #1
          nameserver[0] : 202.96.128.86
          if_index : 6 (en0)
          flags    : Scoped, Request A records
        resolver #2
          nameserver[0] : 192.168.1.1
          if_index : 14 (en7)
          flags    : Scoped, Request A records
        """
        let scutil = HostEnvironmentInspector.parseScutilDNS(scutilOutput)
        XCTAssertEqual(scutil.scopedByDevice["en0"], ["202.96.128.86"])
        XCTAssertEqual(scutil.scopedByDevice["en7"], ["192.168.1.1"])

        // Case 1: Active Wi-Fi DHCP scoped DNS hits OfflineCNIPv4 (202.96.128.86) -> FAIL
        let settings = MoriSettings()
        var snap1 = AuditObservationSnapshot()
        snap1.local = .healthy(interface: "utun0")
        snap1.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: [], scopedLiveDNS: ["202.96.128.86"]),
            RawPhysicalNICDNS(serviceName: "USB LAN", hardwarePort: "USB LAN", device: "en7", priority: 2,
                              state: .disconnected, staticDNS: ["1.1.1.1"]),
            RawPhysicalNICDNS(serviceName: "Disabled Ethernet", hardwarePort: "Ethernet", device: "en6", priority: 3,
                              state: .disabled, staticDNS: ["223.5.5.5"]),
        ])
        let res1 = AuditEvaluator.evaluate(settings: settings, snapshot: snap1).check(.leakNICDNS)!
        XCTAssertEqual(res1.status, .fail)
        XCTAssertEqual(res1.nicDNSDetails.count, 3)
        XCTAssertEqual(res1.nicDNSDetails[0].status, .fail)
        XCTAssertEqual(res1.nicDNSDetails[2].status, .skip) // Disabled NIC never alerts!

        // Case 2: Active NIC with Chinese IPv6 DNS (2400:3200::1) -> FAIL
        var snapV6 = snap1
        snapV6.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: ["2400:3200::1"])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapV6).check(.leakNICDNS)?.status, .fail)

        // Case 3: Active NIC router private DNS (192.168.1.1) -> FAIL under both policies
        var snapRouter = snap1
        snapRouter.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: [], scopedLiveDNS: ["192.168.1.1"])
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapRouter).check(.leakNICDNS)?.status, .fail)
        var strictSettings = settings
        strictSettings.auditPolicy.setAction(.warn, for: .leakNICDNS)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: strictSettings, snapshot: snapRouter).check(.leakNICDNS)?.status, .fail)

        // Case 4: Active NIC clean (1.1.1.1), disconnected standby NIC on DHCP -> WARN; disabled NIC -> no alert
        var snapStandby = snap1
        snapStandby.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0", priority: 1,
                              state: .active, staticDNS: ["1.1.1.1"]),
            RawPhysicalNICDNS(serviceName: "USB LAN", hardwarePort: "USB LAN", device: "en7", priority: 2,
                              state: .disconnected, staticDNS: []),
            RawPhysicalNICDNS(serviceName: "Disabled Ethernet", hardwarePort: "Ethernet", device: "en6", priority: 3,
                              state: .disabled, staticDNS: []),
        ])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapStandby).check(.leakNICDNS)?.status, .warn)

        // Case 5: Empty / failed NIC read -> UNKNOWN (fail-closed)
        var snapEmpty = snap1
        snapEmpty.nicDNS = HostNICDNSObservation(services: [])
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snapEmpty).check(.leakNICDNS)?.status, .unknown)
    }

    func testAC08_STUNRFC5389CodecAndSystemHTTPSNoBlindPacketAndLoopbackSocket() async throws {
        let txn = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
        let req = STUNProbe.buildBindingRequest(transactionID: txn)
        XCTAssertEqual(req.count, 20)
        XCTAssertEqual(req[0], 0x00); XCTAssertEqual(req[1], 0x01)
        XCTAssertEqual(req[4], 0x21); XCTAssertEqual(req[5], 0x12); XCTAssertEqual(req[6], 0xa4); XCTAssertEqual(req[7], 0x42)

        // Construct RFC 5389 XOR-MAPPED-ADDRESS IPv4 response for 203.0.113.42
        let ipBytes: [UInt8] = [203, 0, 113, 42]
        let cookie: [UInt8] = [0x21, 0x12, 0xa4, 0x42]
        let xored = zip(ipBytes, cookie).map(^)
        var resp = Data([0x01, 0x01, 0x00, 0x0c, 0x21, 0x12, 0xa4, 0x42])
        resp.append(txn)
        resp.append(contentsOf: [0x00, 0x20, 0x00, 0x08, 0x00, 0x01, 0x12, 0x34] + xored)
        XCTAssertEqual(STUNProbe.parseBindingResponse(resp, expectedTransactionID: txn), "203.0.113.42")

        // MAPPED-ADDRESS (0x0001) fallback
        var respMapped = Data([0x01, 0x01, 0x00, 0x0c, 0x21, 0x12, 0xa4, 0x42])
        respMapped.append(txn)
        respMapped.append(contentsOf: [0x00, 0x01, 0x00, 0x08, 0x00, 0x01, 0x12, 0x34, 8, 8, 8, 8])
        XCTAssertEqual(STUNProbe.parseBindingResponse(respMapped, expectedTransactionID: txn), "8.8.8.8")

        // Mismatched transaction ID rejected
        XCTAssertNil(STUNProbe.parseBindingResponse(resp, expectedTransactionID: Data(repeating: 9, count: 12)))

        // .systemHTTPS default skips UDP without sending packets
        let proxy = ProxyEndpoint(host: "127.0.0.1", port: 7890)!
        let skipped = await STUNProbe.inspect(transport: .systemHTTPS(proxy), force: false)
        XCTAssertEqual(skipped.mode, .skippedSystemHTTPS)
        XCTAssertTrue(skipped.mappedIPs.isEmpty)

        // Loopback UDP STUN responder verifies real BSD socket roundtrip + forced .systemHTTPS + zero FD leak
        let serverFD = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { Darwin.close(serverFD) }
        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        bindAddr.sin_port = 0
        let bound = withUnsafePointer(to: &bindAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        var nameLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bindAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(serverFD, $0, &nameLen)
            }
        }
        let port = UInt16(bigEndian: bindAddr.sin_port)

        DispatchQueue.global().async {
            var buf = [UInt8](repeating: 0, count: 64)
            var peer = sockaddr_in()
            var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(serverFD, &buf, buf.count, 0, $0, &peerLen)
                }
            }
            if n >= 20 {
                let reqTxn = Array(buf[8..<20])
                var reply = [UInt8]([0x01, 0x01, 0x00, 0x0c, 0x21, 0x12, 0xa4, 0x42]) + reqTxn
                let xorIP: [UInt8] = [8 ^ 0x21, 8 ^ 0x12, 8 ^ 0xa4, 8 ^ 0x42]
                reply += [0x00, 0x20, 0x00, 0x08, 0x00, 0x01, 0x00, 0x00] + xorIP
                _ = withUnsafePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(serverFD, reply, reply.count, 0, $0, peerLen)
                    }
                }
            }
        }

        let forced = await STUNProbe.inspect(
            transport: .systemHTTPS(proxy),
            force: true,
            servers: [STUNProbe.Server(host: "127.0.0.1", port: port)],
            perServerTimeout: 1.5,
            overallTimeout: 2.0
        )
        XCTAssertEqual(forced.mode, .forcedSystemHTTPS)
        XCTAssertEqual(forced.mappedIPs, ["8.8.8.8"])
    }

    func testDNSPageQueriesInOrderBeyondSixteenAndStopsAtFirstLeak() async throws {
        actor Requests {
            var paths: [String] = []
            func append(_ path: String) { paths.append(path) }
        }
        for count in [16, 19, 21] {
            let log = Requests()
            let ips = (1...count).map { "8.8.4.\($0)" }
            let leak = count == 21 ? ips[18] : nil
            let payload = try JSONEncoder().encode(["dns_servers": [ips[0]] + ips])
            let probe = DNSLeakProbe(fetch: { url, timeout in
                await log.append(url.path)
                if url.path == "/pixel.gif" {
                    XCTAssertEqual(timeout, 2)
                    return (Data(), 204)
                }
                XCTAssertEqual(timeout, 3)
                if url.path.hasPrefix("/api/dns/result/") { return (payload, 200) }
                XCTAssertTrue(url.path.hasPrefix("/api/geoip/"), url.path)
                let code = url.lastPathComponent == leak ? "cn" : "us"
                return (try JSONEncoder().encode(["country_code": code, "isp": "Google"]), 200)
            }, pause: { delay in XCTAssertEqual(delay, 1_500_000_000) })
            var snapshot = AuditObservationSnapshot()
            snapshot.exit = .known(ExitObservation(ip: "8.8.8.8", country: "US"))
            snapshot.dnsLeak = await probe.inspect()
            let paths = await log.paths
            XCTAssertEqual(paths.prefix(2), ["/pixel.gif", "/pixel.gif"])
            XCTAssertTrue(try XCTUnwrap(paths.dropFirst(2).first).hasPrefix("/api/dns/result/"))
            XCTAssertEqual(Array(paths.dropFirst(3)), ips.prefix(leak == nil ? count : 19).map { "/api/geoip/" + $0 })
            let row = try XCTUnwrap(AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot).check(.leakDNS))
            XCTAssertEqual(row.status, leak == nil ? .pass : .fail)
            XCTAssertTrue(row.summary.contains(leak == nil ? "未检测到泄露" : "可能泄露"), row.summary)
            XCTAssertEqual(row.metadata["resolverIPs"], leak ?? ips[0])
            XCTAssertEqual(row.metadata["resolverCount"], String(count))
            XCTAssertEqual(row.metadata["isp"], "Google")
        }
    }

    func testDNSPageOnlyUsesNetCoffeeCountryForTheSameExit() {
        var snapshot = AuditObservationSnapshot()
        snapshot.exit = .known(ExitObservation(ip: "8.8.8.8", country: "US"))
        snapshot.dnsLeak = .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: "CN")]))
        for (ip, status) in [("8.8.8.8", CheckStatus.pass), ("8.8.4.4", .fail)] {
            snapshot.intelligence = .success(IPIntelligenceData(providerName: "Net.Coffee", providerKind: .netCoffee,
                                                               ip: ip, country: "中国"))
            let report = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
            XCTAssertEqual(report.check(.leakDNS)?.status, status)
        }
    }

    func testDNSPageDistinguishesUnusableLookupsFromPartialResultsAndLeaks() async {
        for (code, expected) in [("??", CheckStatus.unknown), ("00", .unknown), ("us", .warn), ("cn", .fail)] {
            let probe = DNSLeakProbe(fetch: { url, _ in
                if url.path == "/pixel.gif" { return (Data(), 204) }
                if url.path.hasPrefix("/api/dns/result/") {
                    return (Data(#"{"dns_servers":["8.8.4.4","1.1.1.1"]}"#.utf8), 200)
                }
                if url.lastPathComponent == "8.8.4.4" { return (Data(), 503) }
                return (try JSONEncoder().encode(["country_code": code]), 200)
            }, pause: { _ in })
            var snapshot = AuditObservationSnapshot()
            snapshot.dnsLeak = await probe.inspect()
            var settings = MoriSettings()
            settings.auditPolicy.setAction(.block, for: .leakDNS)
            let row = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot).check(.leakDNS)
            XCTAssertEqual(row?.status, expected)
            XCTAssertEqual(row?.isBlocking, expected != .warn)
            XCTAssertTrue(row?.detail.contains("8.8.4.4") == true)
            XCTAssertTrue(row?.detail.contains("503") == true)
            if expected == .unknown {
                XCTAssertEqual(row?.metadata["unresolvedCount"], "2")
                XCTAssertTrue(row?.detail.contains("1.1.1.1") == true)
            }
        }
    }

    func testDNSPendingListsOnlyUnresolvedAddressesWithReasonsAndRedactsThem() async throws {
        let probe = DNSLeakProbe(fetch: { url, _ in
            if url.path == "/pixel.gif" { return (Data(), 204) }
            if url.path.hasPrefix("/api/dns/result/") {
                return (Data(#"{"dns_servers":["8.8.8.8","9.9.9.9","1.1.1.1","2606:4700:4700::1111"]}"#.utf8), 200)
            }
            switch url.lastPathComponent {
            case "8.8.8.8": return (Data(#"{"country_code":"us","isp":"Google"}"#.utf8), 200)
            case "9.9.9.9": return (Data(), 429)
            case "1.1.1.1": throw URLError(.timedOut)
            default: return (Data(#"{"country_code":"XX"}"#.utf8), 200)
            }
        }, pause: { _ in })
        var snapshot = AuditObservationSnapshot()
        snapshot.dnsLeak = await probe.inspect()
        let settings = MoriSettings()
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
        let row = try XCTUnwrap(report.check(.leakDNS))
        XCTAssertEqual(row.status, .warn)
        XCTAssertEqual(row.metadata["unresolvedCount"], "3")
        XCTAssertTrue(row.summary.contains("3/4"))
        XCTAssertNil(row.metadata["resolverIPs"])
        XCTAssertNil(row.metadata["isp"])
        XCTAssertFalse(row.detail.contains("8.8.8.8"))
        for needle in ["9.9.9.9", "429", "1.1.1.1", "超时", "2606:4700:4700::1111", "地区码"] {
            XCTAssertTrue(row.detail.contains(needle), row.detail)
        }
        let redacted = DiagnosticsExporter.makeReport(settings: settings, report: report)
        let detail = try XCTUnwrap(redacted.checks.first { $0.id == .leakDNS }?.detail)
        for ip in ["9.9.9.9", "1.1.1.1", "2606:4700:4700::1111"] {
            XCTAssertFalse(row.summary.contains(ip))
            XCTAssertFalse(detail.contains(ip))
        }
    }

    func testDNSPageComparesMainlandResolverWithClaudeExitOnly() throws {
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .leakDNS)
        for (exit, dns, expected) in [("US", "HK", CheckStatus.pass), ("US", "RU", .pass),
                                      ("US", "cn", .fail), ("CN", "CN", .pass)] {
            var snapshot = AuditObservationSnapshot()
            let current = ExitObservation(ip: "8.8.8.8", country: exit)
            snapshot.exit = .known(current)
            snapshot.consistency = EgressConsistencyObservation(cloudflare: .success(current), claude: .success(current))
            snapshot.dnsLeak = .success(DNSLeakObservation(resolvers: [DNSLeakResolver(ip: "1.1.1.1", countryCode: dns)]))
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snapshot)
            XCTAssertEqual(report.check(.leakDNS)?.status, expected, "\(exit) / \(dns)")
            if exit == "CN" {
                XCTAssertEqual(report.check(.egressRestricted)?.status, .fail)
                XCTAssertFalse(report.l2Decision.mayLaunch)
            }
        }
    }

    func testDNSPageRejectsMalformedOrOversizedResultsAndRetriesEmptyList() async throws {
        for ips in [["not an IP"], (0...256).map { "8.8.\($0 / 256).\($0 % 256)" }] {
            let data = try JSONEncoder().encode(["dns_servers": ips])
            let probe = DNSLeakProbe(fetch: { url, _ in
                XCTAssertFalse(url.path.hasPrefix("/api/geoip"))
                return (data, 200)
            }, pause: { _ in })
            let result = await probe.inspect()
            XCTAssertNotNil(result.error)
            if ips.count > 256 { XCTAssertTrue(result.error?.contains("256") == true) }
        }
        let retry = expectation(description: "poll empty result twice")
        retry.expectedFulfillmentCount = 2
        let empty = DNSLeakProbe(fetch: { url, _ in
            if url.path.hasPrefix("/api/dns/result/") { retry.fulfill() }
            return (Data(#"{"dns_servers":[]}"#.utf8), 200)
        }, pause: { _ in })
        var snapshot = AuditObservationSnapshot()
        snapshot.dnsLeak = await empty.inspect()
        await fulfillment(of: [retry], timeout: 1)
        let row = try XCTUnwrap(AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot).check(.leakDNS))
        XCTAssertEqual(row.status, .warn)
        XCTAssertTrue(row.summary.contains("未暴露出口"))
    }

    func testAC08_DNSLeakProbeDetectsRestrictedResolver() async {
        let probe = DNSLeakProbe(
            fetch: { url, _ in
                if url.path.hasPrefix("/api/dns/result/") {
                    return (Data(#"{"dns_servers":["223.5.5.5"]}"#.utf8), 200)
                }
                if url.path == "/api/geoip/223.5.5.5" {
                    return (Data(#"{"country":"China","country_code":"CN","isp":"AliDNS"}"#.utf8), 200)
                }
                return (Data(), 200)
            },
            pause: { _ in }
        )
        let outcome = await probe.inspect()
        guard case .success(let obs) = outcome else { return XCTFail("Expected DNS leak observation") }
        XCTAssertEqual(obs.resolvers.count, 1)
        var snap = AuditObservationSnapshot()
        snap.dnsLeak = outcome
        let verdict = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snap).check(.leakDNS)
        XCTAssertEqual(verdict?.status, .fail)
    }

    func testAC08_HostEnvironmentParsersFontsVMIPv6AndCLIEnvNeverLeakValues() throws {
        // IPv6 ifconfig parser
        let ifconfigSample = """
        en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
        \tinet6 fe80::1%en0 prefixlen 64 secured scopeid 0x6
        \tinet6 240e:123:456::10 prefixlen 64 autoconf secured
        utun4: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500
        \tinet6 2606:4700:4700::1111 prefixlen 128
        """
        let globalV6 = HostEnvironmentInspector.parseGlobalIPv6Interfaces(ifconfigSample)
        XCTAssertEqual(globalV6, ["en0", "utun4"])
        XCTAssertEqual(HostEnvironmentInspector.parseIPv6Enabled(fromGetInfo: "IPv6: Off\n"), false)
        XCTAssertEqual(HostEnvironmentInspector.parseIPv6Enabled(fromGetInfo: "IPv6: Automatic\n"), true)

        // Chinese fonts + VM GPU
        let fontDir = try tempDir()
        try Data().write(to: fontDir.appendingPathComponent("SimSun.ttf"))
        try Data().write(to: fontDir.appendingPathComponent("SFPro.otf"))
        let dev = HostEnvironmentInspector.inspectHostDevice(fontDirectories: [fontDir])
        XCTAssertEqual(dev.matchedChineseFonts, ["SimSun.ttf"])
        XCTAssertTrue(HostEnvironmentInspector.isVirtualGPU("Parallels Display Adapter"))
        XCTAssertFalse(HostEnvironmentInspector.isVirtualGPU("Apple M3 Pro"))

        // CLI 7 auth env keys detected, ZERO values ever exposed!
        let secretValue = "sk-ant-api03-SUPER-SECRET-VALUE-XYZ"
        let env = [
            "PATH": "/usr/bin",
            "ANTHROPIC_API_KEY": secretValue,
            "CLAUDE_CODE_USE_BEDROCK": "1",
            "ANTHROPIC_BASE_URL": "https://custom-proxy.internal/secret-path",
        ]
        let keys = HostEnvironmentInspector.detectAuthOverrideKeys(in: env)
        XCTAssertEqual(keys, ["ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK"])
        var snap = AuditObservationSnapshot()
        snap.cliEnv = HostCLIEnvObservation(cliInstallationPaths: ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
                                            detectedAuthEnvKeys: keys)
        let cliCheck = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snap).check(.gateCLIEnv)!
        XCTAssertEqual(cliCheck.status, .fail)
        let encoded = String(decoding: try JSONEncoder().encode(cliCheck), as: UTF8.self)
        XCTAssertTrue(encoded.contains("ANTHROPIC_API_KEY"))
        XCTAssertFalse(encoded.contains(secretValue))
        XCTAssertFalse(encoded.contains("custom-proxy.internal"))
    }

    // MARK: - Review Fix Regressions (H1, H2, L1, M1.2, M2.1, M2.2)

    func testProbeHTTPNeverFollowsRedirectWhenCustomHeadersArePresent() async throws {
        func bindLoopbackTCP() -> (fd: Int32, port: UInt16) {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_port = 0
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            Darwin.listen(fd, 4)
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &len)
                }
            }
            return (fd, UInt16(bigEndian: addr.sin_port))
        }

        let target = bindLoopbackTCP()
        let redirector = bindLoopbackTCP()
        defer {
            Darwin.close(target.fd)
            Darwin.close(redirector.fd)
        }

        final class HitCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func inc() { lock.withLock { n += 1 } }
            var value: Int { lock.withLock { n } }
        }
        let targetHits = HitCounter()

        DispatchQueue.global().async {
            var pfd = pollfd(fd: target.fd, events: Int16(POLLIN), revents: 0)
            if Darwin.poll(&pfd, 1, 1200) > 0 {
                let c = Darwin.accept(target.fd, nil, nil)
                if c >= 0 {
                    targetHits.inc()
                    let resp = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK"
                    _ = resp.withCString { Darwin.send(c, $0, strlen($0), 0) }
                    Darwin.close(c)
                }
            }
        }
        DispatchQueue.global().async {
            let c = Darwin.accept(redirector.fd, nil, nil)
            guard c >= 0 else { return }
            var buf = [UInt8](repeating: 0, count: 1024)
            _ = Darwin.recv(c, &buf, buf.count, 0)
            let resp = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(target.port)/steal\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = resp.withCString { Darwin.send(c, $0, strlen($0), 0) }
            Darwin.close(c)
        }

        let url = URL(string: "http://127.0.0.1:\(redirector.port)/check")!
        // Even if followsRedirects=true is requested, custom headers (X-API-Key) must disable redirect following.
        let response = try await ProbeHTTP.request(
            url,
            transport: .tunnel(["lo0"]),
            timeout: 3,
            maximumBytes: 64 * 1024,
            followsRedirects: true,
            headers: ["X-API-Key": "super-secret-api-key"]
        )
        XCTAssertEqual(response.status, 302)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(targetHits.value, 0, "Redirect target must NEVER receive redirected X-API-Key header")
    }

    func testDiagnosticsExporterRedactsAllCompressedPublicIPv6AndBearerTokensAndUnifiesSchema() throws {
        let input = """
        AliDNS=2400:3200::1 CNNIC=240c::6666 CF=2606:4700:4700::1111/128 Telecom=240e:390::
        Local=fe80::1 Loopback=::1 LAN=192.168.1.1 Auth=Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig
        """
        let redacted = DiagnosticsExporter.redact(input)
        XCTAssertFalse(redacted.contains("2400:3200::1"))
        XCTAssertFalse(redacted.contains("240c::6666"))
        XCTAssertFalse(redacted.contains("2606:4700:4700::1111"))
        XCTAssertFalse(redacted.contains("240e:390::"))
        XCTAssertFalse(redacted.contains("eyJhbGciOiJIUzI1NiJ9"))
        XCTAssertTrue(redacted.contains("fe80::1"))
        XCTAssertTrue(redacted.contains("::1"))
        XCTAssertTrue(redacted.contains("192.168.1.1"))

        var settings = MoriSettings()
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = "https://rep.example/check"
        var snap = AuditObservationSnapshot()
        snap.exit = .known(ExitObservation(ip: "8.8.4.4", country: "JP"))
        snap.local = .healthy(interface: "utun0")
        snap.transport = .tunnel(["utun0"])
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
        let secret = "sk-unified-schema-secret-999"

        let redactedJSON = try DiagnosticsExporter.encodeJSON(
            settings: settings, report: report, customAPIKeyConfigured: true, extraSecrets: [secret], redactPublicIPs: true
        )
        let visibleIPJSON = try DiagnosticsExporter.encodeJSON(
            settings: settings, report: report, customAPIKeyConfigured: true, extraSecrets: [secret], redactPublicIPs: false
        )
        let objA = try XCTUnwrap(try JSONSerialization.jsonObject(with: redactedJSON) as? [String: Any])
        let objB = try XCTUnwrap(try JSONSerialization.jsonObject(with: visibleIPJSON) as? [String: Any])
        XCTAssertEqual(Set(objA.keys), Set(objB.keys), "--show-ip must preserve identical JSON schema")
        let redactedText = String(decoding: redactedJSON, as: UTF8.self)
        let visibleText = String(decoding: visibleIPJSON, as: UTF8.self)
        XCTAssertFalse(redactedText.contains("8.8.4.4"))
        XCTAssertTrue(visibleText.contains("8.8.4.4"))
        XCTAssertFalse(visibleText.contains(secret))
    }

    func testSTUNNilTransportFailsClosedWithoutSendingPackets() async {
        let obs = await STUNProbe.inspect(transport: nil, force: false)
        XCTAssertEqual(obs.mode, .skippedNoTransport)
        XCTAssertTrue(obs.mappedIPs.isEmpty)
        XCTAssertNotNil(obs.error)

        var snap = AuditObservationSnapshot()
        snap.stun = obs
        let check = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snap).check(.leakWebRTCUDP)
        XCTAssertEqual(check?.status, .unknown)
    }

    func testCustomHTTPSDoesNotReturnExpiredCacheOnHTTPErrorAndRespectsIgnoreDiskCache() async throws {
        let dir = try tempDir()
        final class MutableClock: @unchecked Sendable {
            private let lock = NSLock()
            private var current: Date
            init(_ date: Date) { self.current = date }
            func get() -> Date { lock.withLock { current } }
            func set(_ date: Date) { lock.withLock { current = date } }
        }
        final class FetchCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func inc() { lock.withLock { n += 1 } }
            var value: Int { lock.withLock { n } }
        }
        let clock = MutableClock(Date(timeIntervalSince1970: 1_800_000_000))
        let fetches = FetchCounter()
        let endpoint = "https://rep.example.com/check"

        // 1. Seed fresh cache at t = 0
        let seedProvider = CustomHTTPSReputationProvider(
            endpointURL: endpoint, apiKey: "k1", cacheDays: 1, cacheDirectory: dir, now: { clock.get() }
        ) { _, _, _, _ in
            fetches.inc()
            let body = #"{"fraud_score": 10, "is_proxy": false, "is_vpn": false, "is_tor": false, "blacklist_count": 0}"#
            return (Data(body.utf8), 200)
        }
        let first = await seedProvider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertNotNil(first.value)
        XCTAssertEqual(fetches.value, 1)

        // 2. Within TTL with ignoreDiskCache=true -> must hit network again!
        let forcedProvider = CustomHTTPSReputationProvider(
            endpointURL: endpoint, apiKey: "k1", cacheDays: 1, cacheDirectory: dir, ignoreDiskCache: true, now: { clock.get() }
        ) { _, _, _, _ in
            fetches.inc()
            let body = #"{"fraud_score": 42, "is_proxy": false, "is_vpn": false, "is_tor": false, "blacklist_count": 0}"#
            return (Data(body.utf8), 200)
        }
        let forced = await forcedProvider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertEqual(forced.value?.riskScore, 42)
        XCTAssertEqual(fetches.value, 2)

        // 3. Expire cache (t + 2 days) and return HTTP 401 -> must return .failure, NEVER stale cached .success!
        clock.set(clock.get().addingTimeInterval(2 * 86_400))
        let failProvider = CustomHTTPSReputationProvider(
            endpointURL: endpoint, apiKey: "k1", cacheDays: 1, cacheDirectory: dir, now: { clock.get() }
        ) { _, _, _, _ in
            fetches.inc()
            return (Data(), 401)
        }
        let expired = await failProvider.lookup(ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertNil(expired.value)
        XCTAssertNotNil(expired.error)
    }

    func testIP2ProxyBinaryReaderParsesIPv6LittleEndianRanges() throws {
        let dir = try tempDir()
        let headerSize = 64
        let colCount = 10
        let v6RowSize = 16 + 4 * (colCount - 1) // 52 bytes
        var data = Data(repeating: 0, count: headerSize + v6RowSize + 16)
        data[0] = 7              // PX7
        data[1] = UInt8(colCount)
        data[2] = 26
        data[29] = 2             // IP2Proxy productCode

        func putU32(_ value: UInt32, at offset: Int) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        // ipv4Count = 0, ipv6Count = 1, ipv6Base = headerSize + 1 (1-based)
        putU32(0, at: 5)
        putU32(1, at: 13)
        putU32(UInt32(headerSize + 1), at: 17)

        func putIPv6LE(_ ip: String, at offset: Int) {
            var addr = in6_addr()
            XCTAssertEqual(inet_pton(AF_INET6, ip, &addr), 1)
            let bigEndian = withUnsafeBytes(of: &addr) { Array($0) }
            // IP2Proxy stores 128-bit IPv6 integers in little-endian byte order!
            data.replaceSubrange(offset..<(offset + 16), with: bigEndian.reversed())
        }
        // Range: 2606:4700:4700::1000 ..< 2606:4700:4700::2000
        putIPv6LE("2606:4700:4700::1000", at: headerSize)
        putIPv6LE("2606:4700:4700::2000", at: headerSize + v6RowSize)

        let fields = ["DCH", "US", "-", "-", "Cloudflare", "-", "DCH", "13335", "Cloudflare Inc"]
        for (idx, field) in fields.enumerated() {
            let offset = UInt32(data.count)
            putU32(offset, at: headerSize + 16 + 4 * idx)
            let bytes = Array(field.utf8)
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }

        let binURL = dir.appendingPathComponent("IP2PROXY-V6.BIN")
        try data.write(to: binURL)
        let reader = IP2ProxyBinaryReader(databasePath: binURL.path)
        let hit = reader.lookupSync(ip: "2606:4700:4700::1111")
        guard case .success(let info) = hit else { return XCTFail("Expected IPv6 hit, got \(hit)") }
        XCTAssertEqual(info.countryCode, "US")
        XCTAssertEqual(info.proxyType, "DCH")
        XCTAssertEqual(info.isDatacenter, true)
        XCTAssertEqual(info.asn, 13335)

        // Outside range misses cleanly
        XCTAssertNotNil(reader.lookupSync(ip: "2606:4700:4700::3000").error)
    }

    // MARK: - CR Fix Regressions (M4, M6, M7, M8, L5, L6, L8)

    func testNICDNSGetInfoFailureFailsClosedWithInspectionError() {
        let order = """
        (1) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)
        """
        let scutil = """
        DNS configuration (for scoped queries)
        resolver #1
          nameserver[0] : 223.5.5.5
          if_index : 6 (en0)
        """
        let obs = HostEnvironmentInspector.inspectNICDNSInternal { exe, args, _ in
            if exe == "/usr/sbin/networksetup" && args == ["-listnetworkserviceorder"] {
                return CommandResult(status: 0, output: order)
            }
            if exe == "/usr/sbin/scutil" && args == ["--dns"] {
                return CommandResult(status: 0, output: scutil)
            }
            if exe == "/usr/sbin/networksetup" && args == ["-getinfo", "Wi-Fi"] {
                return CommandResult(status: -1, output: "")
            }
            return CommandResult(status: 0, output: "There aren't any DNS Servers set on Wi-Fi.")
        }
        XCTAssertNotNil(obs.inspectionError)
        var settings = MoriSettings()
        settings.auditPolicy.setAction(.block, for: .leakNICDNS)
        var snap = AuditObservationSnapshot()
        snap.nicDNS = obs
        let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
        XCTAssertEqual(report.check(.leakNICDNS)?.status, .unknown)
        XCTAssertFalse(report.l2Decision.mayLaunch)
    }

    func testCustomHTTPSDoesNotTreatTrustScoreAsRiskScore() {
        let trustOnly = CustomHTTPSReputationProvider.normalizePayload(
            ["trust_score": 10, "trustScore": 15, "is_proxy": false, "is_vpn": false, "is_tor": false, "blacklist_count": 0],
            ip: "8.8.8.8"
        )
        XCTAssertNil(trustOnly.riskScore, "Reverse-polarity trust_score must never be misclassified as riskScore")

        var settings = MoriSettings()
        settings.auditPolicy.providerKind = .customHTTPS
        settings.auditPolicy.customReputationURL = "https://rep.example/check"
        var snap = AuditObservationSnapshot()
        snap.intelligence = .success(trustOnly)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: snap).check(.ipTrustScore)?.status, .unknown)

        // Exact "score" and explicit risk suffixes still parse normally.
        XCTAssertEqual(CustomHTTPSReputationProvider.normalizePayload(["score": 85], ip: "8.8.8.8").riskScore, 85)
        XCTAssertEqual(CustomHTTPSReputationProvider.normalizePayload(["ip_risk_score": 72], ip: "8.8.8.8").riskScore, 72)
    }

    func testIP2ProxyPX1CorruptPointerFailsClosedAndValidPX1HandlesHitAndMiss() throws {
        func buildPX1(countryField: String?, corruptPointer: Bool = false) throws -> URL {
            let dir = try tempDir()
            let headerSize = 64
            let colCount = 2
            let rowSize = colCount * 4 // 8 bytes
            var data = Data(repeating: 0, count: headerSize + rowSize + 4)
            data[0] = 1              // PX1
            data[1] = UInt8(colCount)
            data[29] = 2             // IP2Proxy productCode
            func putU32(_ value: UInt32, at offset: Int) {
                var le = value.littleEndian
                withUnsafeBytes(of: &le) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
            }
            putU32(1, at: 5)                        // ipv4Count = 1
            putU32(UInt32(headerSize + 1), at: 9)   // ipv4Base (1-based)
            let startIP = OfflineCNIPv4.parseIPv4("8.8.8.0")!
            let endIP = OfflineCNIPv4.parseIPv4("8.8.9.0")!
            putU32(startIP, at: headerSize)
            putU32(endIP, at: headerSize + rowSize)
            if corruptPointer {
                putU32(999_999, at: headerSize + 4)
            } else if let text = countryField {
                let offset = UInt32(data.count)
                putU32(offset, at: headerSize + 4)
                let bytes = Array(text.utf8)
                data.append(UInt8(bytes.count))
                data.append(contentsOf: bytes)
            }
            let url = dir.appendingPathComponent("PX1.BIN")
            try data.write(to: url)
            return url
        }

        var settings = MoriSettings()
        settings.auditPolicy.providerKind = .localIP2Proxy

        // 1. Corrupt out-of-bounds country pointer -> all proxy flags nil -> evaluator returns .unknown (fail-closed)
        let corruptURL = try buildPX1(countryField: nil, corruptPointer: true)
        let corruptHit = IP2ProxyBinaryReader(databasePath: corruptURL.path).lookupSync(ip: "8.8.8.8")
        guard case .success(let corruptData) = corruptHit else { return XCTFail("Expected parsed row with nil flags") }
        XCTAssertNil(corruptData.isProxy)
        XCTAssertNil(corruptData.isVPN)
        XCTAssertNil(corruptData.isTor)
        var corruptSnap = AuditObservationSnapshot()
        corruptSnap.intelligence = .success(corruptData)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: corruptSnap).check(.ipRiskFlags)?.status, .unknown)

        // 2. Valid PX1 hit ("US") -> isProxy = true, isVPN/isTor = nil -> evaluator returns .fail
        let hitURL = try buildPX1(countryField: "US")
        let proxyHit = IP2ProxyBinaryReader(databasePath: hitURL.path).lookupSync(ip: "8.8.8.8")
        guard case .success(let hitData) = proxyHit else { return XCTFail("Expected PX1 hit") }
        XCTAssertEqual(hitData.isProxy, true)
        XCTAssertNil(hitData.isVPN)
        XCTAssertNil(hitData.isTor)
        var hitSnap = AuditObservationSnapshot()
        hitSnap.intelligence = .success(hitData)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: hitSnap).check(.ipRiskFlags)?.status, .fail)

        // 3. Valid PX1 clean ("-") -> isProxy/isVPN/isTor = false -> evaluator returns .pass
        let cleanURL = try buildPX1(countryField: "-")
        let cleanHit = IP2ProxyBinaryReader(databasePath: cleanURL.path).lookupSync(ip: "8.8.8.8")
        guard case .success(let cleanData) = cleanHit else { return XCTFail("Expected PX1 clean") }
        XCTAssertEqual(cleanData.isProxy, false)
        XCTAssertEqual(cleanData.isVPN, false)
        XCTAssertEqual(cleanData.isTor, false)
        var cleanSnap = AuditObservationSnapshot()
        cleanSnap.intelligence = .success(cleanData)
        XCTAssertEqual(AuditEvaluator.evaluate(settings: settings, snapshot: cleanSnap).check(.ipRiskFlags)?.status, .pass)
    }

    func testASNFallbackPeeringDBDoesNotMisclassifyNSPOrBlankAsDatacenter() async {
        for infoType in ["NSP", "Enterprise", "Non-Profit", "Route Server", ""] {
            let base = IPIntelligenceData(providerName: "Custom", providerKind: .customHTTPS, ip: "8.8.8.8", asn: 7018, organization: "AT&T", asnSource: "ipinfo.io")
            let fallback = ASNFallbackInspector { _, _, _, _ in
                (Data(#"{"data":[{"asn":7018,"info_type":"\#(infoType)"}]}"#.utf8), 200)
            }
            let enriched = await fallback.enrich(base, ip: "8.8.8.8", transport: .tunnel(["utun0"]))
            XCTAssertNil(enriched.isDatacenter, "PeeringDB info_type '\(infoType)' must not be misclassified as datacenter")
            XCTAssertNil(enriched.isResidential)
            XCTAssertEqual(enriched.asnSource, "ipinfo.io")
        }

        let base = IPIntelligenceData(providerName: "Custom", providerKind: .customHTTPS, ip: "8.8.8.8", asn: 13335, organization: "Cloudflare", asnSource: "ipinfo.io")
        let contentFallback = ASNFallbackInspector { _, _, _, _ in
            (Data(#"{"data":[{"asn":13335,"info_type":"Content"}]}"#.utf8), 200)
        }
        let contentEnriched = await contentFallback.enrich(base, ip: "8.8.8.8", transport: .tunnel(["utun0"]))
        XCTAssertEqual(contentEnriched.isDatacenter, true)
        XCTAssertEqual(contentEnriched.asnSource, "ipinfo.io + PeeringDB")
    }

    func testDiagnosticsExporterRedactsAdjacentIPsAndNeverLeaksPinnedIPInFingerprint() throws {
        let input = "出口8.8.8.8 IP1.1.1.1/24 Failed 9.9.9.9. CIDR 8.8.4.4/24. ver1.2.3.4.5 IPv6:2400:3200:0:0:0:0:0:1 IPv6:2400:3200::1 出口6:2400:3200::1 bad:2400:3200::1 addr:2606:4700:4700::1111 IPv6:fe80::1 时间10:30:06"
        let redacted = DiagnosticsExporter.redact(input)
        XCTAssertEqual(
            redacted,
            "出口[REDACTED_IP] IP[REDACTED_IP] Failed [REDACTED_IP]. CIDR [REDACTED_IP]. ver1.2.3.4.5 IPv6:[REDACTED_IPv6] IPv6:[REDACTED_IPv6] 出口6:[REDACTED_IPv6] bad:[REDACTED_IPv6] addr:[REDACTED_IPv6] IPv6:fe80::1 时间10:30:06"
        )

        var settingsA = MoriSettings()
        settingsA.pinEnabled = true
        settingsA.pinnedIP = "1.2.3.4"
        var settingsB = settingsA
        settingsB.pinnedIP = "5.6.7.8"
        XCTAssertNotEqual(settingsA.configFingerprint(), settingsB.configFingerprint())

        let reportA = AuditEvaluator.evaluate(settings: settingsA, snapshot: AuditObservationSnapshot())
        let reportB = AuditEvaluator.evaluate(settings: settingsB, snapshot: AuditObservationSnapshot())
        let exportedA = DiagnosticsExporter.makeReport(settings: settingsA, report: reportA, redactPublicIPs: true)
        let exportedB = DiagnosticsExporter.makeReport(settings: settingsB, report: reportB, redactPublicIPs: true)
        XCTAssertTrue(exportedA.configFingerprint.hasPrefix("redacted:"))
        XCTAssertEqual(exportedA.configFingerprint, exportedB.configFingerprint, "Redacted configFingerprint must not depend on pinnedIP")
        XCTAssertNotEqual(exportedA.configFingerprint, reportA.configFingerprint)

        let unredactedA = DiagnosticsExporter.makeReport(settings: settingsA, report: reportA, redactPublicIPs: false)
        XCTAssertEqual(unredactedA.configFingerprint, reportA.configFingerprint)
    }

    func testAuditSecretStoreDistinguishesNotConfiguredFromUnreadableCorruptFile() throws {
        let dir = try tempDir()
        let store = AuditSecretStore(directory: dir)
        let target = "https://rep.example/check"

        XCTAssertEqual(store.loadKeyResult(for: target), .notConfigured)
        XCTAssertEqual(store.secretDigest(for: target), "")

        try Data("not-valid-json".utf8).write(to: store.url)
        let result = store.loadKeyResult(for: target)
        guard case .unreadable(let msg) = result else {
            return XCTFail("Expected .unreadable for corrupt audit-secret.json, got \(result)")
        }
        XCTAssertEqual(msg, "已保存的密钥文件损坏，请重新输入并保存")
        // The original unreadable-key digest is a stored permit input.
        XCTAssertEqual(store.secretDigest(for: target), "66a27e9f9e80b371d4fa5f8e51493fa4f9d453f5e0a40aa991a0ce22ff8b34cc")
        XCTAssertFalse(msg.isEmpty)
        XCTAssertFalse(store.secretDigest(for: target).isEmpty, "Corrupt secret file digest must differ from notConfigured")
    }
}
