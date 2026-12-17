import XCTest
import Network
@testable import MoriCore

final class NetworkInspectionTests: XCTestCase {
    private let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 7890)!
    private var proxySettings: [String: Any] {
        ["HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7890]
    }

    func testTunnelDetectionUsesRoutesWithoutClientIdentity() {
        for interface in ["utun7", "utun1500", "tun0", "ppp0", "ipsec3", "wg1"] {
            let result = LocalInspector.evaluate(proxy: .none, routes: [interface, interface],
                interfaces: [interface, "en0"], reachability: { _ in XCTFail(); return .unavailable })
            XCTAssertEqual(result.transport, .tunnel([interface]))
            guard case .healthy = result.health else { return XCTFail("Tunnel should be recognized") }
        }
        XCTAssertFalse(LocalInspector.isTunnel("utun7; command"))
    }

    func testUnrelatedTunnelDoesNotHideDirectOrPartialRoutes() {
        for routes in [["en0", "en0"], ["utun7", "en0"]] {
            let result = LocalInspector.evaluate(proxy: .none, routes: routes, interfaces: ["utun7", "en0"],
                reachability: { _ in .reachable })
            guard case .unsafe = result.health else { return XCTFail("Direct route must trip") }
            XCTAssertNil(result.transport)
        }
    }

    func testMissingOrChangingRoutesRemainUnknown() {
        for routes: [String?] in [[nil, nil], ["utun7", nil], ["utun99", "utun99"], []] {
            let result = LocalInspector.evaluate(proxy: .none, routes: routes, interfaces: ["utun7"],
                reachability: { _ in .reachable })
            guard case .unknown = result.health else { return XCTFail("Unavailable routes must wait") }
        }
    }

    func testStaticHTTPSNeedsNoTunnelAndDistinguishesRefusalFromTimeout() {
        let reachable = LocalInspector.evaluate(proxy: .https(endpoint), routes: [], interfaces: nil,
            reachability: { _ in .reachable })
        XCTAssertEqual(reachable.transport, .systemHTTPS(endpoint))
        let refused = LocalInspector.evaluate(proxy: .https(endpoint), routes: [], interfaces: nil,
            reachability: { _ in .refused })
        guard case .unsafe = refused.health else { return XCTFail("Refusal must trip") }
        let timeout = LocalInspector.evaluate(proxy: .https(endpoint), routes: [], interfaces: nil,
            reachability: { _ in .unavailable })
        guard case .unknown = timeout.health else { return XCTFail("Timeout must wait") }
    }

    func testHTTPSAlsoReportsOnlyConfirmedTunnelRoutesWithoutChangingClaudePath() {
        func inspect(_ routes: [String?], _ reachability: ProxyReachability = .reachable) -> NetworkInspection {
            LocalInspector.evaluate(proxy: .https(endpoint), routes: routes, interfaces: ["en0", "utun0", "utun1"],
                                    reachability: { _ in reachability })
        }
        let both = inspect(["utun0", "utun0"])
        XCTAssertEqual(both.transport, .systemHTTPS(endpoint))
        XCTAssertEqual(both.udpTransport, .tunnel(["utun0"]))
        XCTAssertTrue(both.health.summary.contains("HTTPS"))
        XCTAssertTrue(both.health.summary.contains("TUN"))
        XCTAssertTrue(both.health.summary.contains("utun0"))
        for routes: [String?] in [["utun0", "en0"], [nil, "utun0"], ["utun9", "utun9"], ["en0", "en0"]] {
            XCTAssertEqual(inspect(routes).udpTransport, .systemHTTPS(endpoint))
        }
        XCTAssertNil(inspect(["utun0", "utun0"], .refused).transport)
        XCTAssertNil(inspect(["utun0", "utun0"], .refused).udpTransport)
    }

    func testSystemProxyParserAcceptsStaticHTTPSAndRejectsAmbiguousModes() {
        XCTAssertEqual(SystemProxyParser.parse([:]), .none)
        XCTAssertEqual(SystemProxyParser.parse(proxySettings), .https(endpoint))
        for settings: [String: Any] in [["ProxyAutoConfigEnable": 1], ["ProxyAutoDiscoveryEnable": 1],
            ["SOCKSEnable": 1], ["HTTPEnable": 1], ["HTTPSEnable": 1, "HTTPSPort": 0]] {
            guard case .unsupported = SystemProxyParser.parse(settings) else { return XCTFail("Must not authorize ambiguous proxy") }
        }
    }

    func testScopedProxyMustAgreeWithGlobalConfiguration() {
        var settings = proxySettings
        settings["__SCOPED__"] = ["en0": proxySettings]
        XCTAssertEqual(SystemProxyParser.parse(settings), .https(endpoint))
        settings["__SCOPED__"] = ["en0": ["HTTPSEnable": 0]]
        guard case .unsupported = SystemProxyParser.parse(settings) else { return XCTFail("Scoped direct path must not pass") }
    }

    func testScopedConflictNamesTheInterfaceAndSettingWithoutExposingValues() {
        for (key, value, label) in [("HTTPSEnable", 0 as Any, "未开启 HTTPS 代理"),
                                    ("HTTPSPort", 7897, "HTTPS 代理端口"),
                                    ("ExceptionsList", ["private.example"], "代理忽略列表")] {
            var global = proxySettings
            var scoped = proxySettings
            scoped[key] = value
            global["__SCOPED__"] = ["en99": scoped]
            guard case .unsupported(let reason) = SystemProxyParser.parse(global) else {
                return XCTFail("Conflicting settings must still block recovery")
            }
            XCTAssertTrue(reason.contains("en99"), reason)
            XCTAssertTrue(reason.contains(label), reason)
            XCTAssertTrue(reason.contains("系统设置"), reason)
            XCTAssertFalse(reason.contains("private.example"))
        }
    }

    func testProtectedDomainBypassRulesBlockAuthorization() {
        for exception in ["*.anthropic.com", ".claude.ai", "www.cloudflare.com", "claude.com", "anthropic.com",
                          "claudeusercontent.com", "challenges.cloudflare.com", "*", "10.0.0.0/7",
                          "0.0.0.0/0", "::/0", "*claude*", "*.com", "*.ai", "  CLAUDE.AI  "] {
            var settings = proxySettings
            settings["ExceptionsList"] = [exception]
            guard case .unsupported = SystemProxyParser.parse(settings) else { return XCTFail("Unsafe exception: \(exception)") }
        }
        XCTAssertEqual(SystemProxyParser.protectedHosts.count, 8)
        var settings = proxySettings
        settings["ExceptionsList"] = ["<local>", "*.local", "example.org"]
        XCTAssertEqual(SystemProxyParser.parse(settings), .https(endpoint))
    }

    func testLocalPrivateIPAndCIDRBypassRulesAreAllowed() {
        var mixedProxySettings = proxySettings
        mixedProxySettings["HTTPEnable"] = 1
        mixedProxySettings["HTTPProxy"] = endpoint.host
        mixedProxySettings["HTTPPort"] = endpoint.port
        mixedProxySettings["SOCKSEnable"] = 1
        mixedProxySettings["SOCKSProxy"] = endpoint.host
        mixedProxySettings["SOCKSPort"] = endpoint.port
        mixedProxySettings["ExceptionsList"] = ["127.0.0.1", "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12",
                                                "localhost", "*.local", "*.crashlytics.com", "<local>"]
        XCTAssertEqual(SystemProxyParser.parse(mixedProxySettings), .https(endpoint))
        let evaluation = LocalInspector.evaluate(proxy: SystemProxyParser.parse(mixedProxySettings), routes: [], interfaces: nil,
            reachability: { _ in .reachable })
        XCTAssertEqual(evaluation.transport, .systemHTTPS(endpoint))

        let safeEntries = [
            "127.0.0.1", "127.0.0.1/32", "127.0.0.0/8", "127/8",
            "10.0.0.0/8", "10/8", "10.20.30.0/24", "10.0.0.1",
            "172.16.0.0/12", "172.16/12", "172.31.0.1",
            "192.168.0.0/16", "192.168/16", "192.168.1.5/16", "192.168.31.1",
            "169.254.0.0/16", "169.254/16",
            "100.64.0.0/10", "100.100.100.100",
            "::1", "[::1]", "::1/128", "[::1]/128",
            "fe80::/10", "[fe80::]/10", "fe80::/64", "fe80::1", "febf::1",
            "fc00::/7", "fd00::/8", "fd12:3456::1", " 127.0.0.1 "
        ]
        for entry in safeEntries {
            XCTAssertTrue(IPAddress.isSafeLocalBypass(entry), "Expected safe bypass: \(entry)")
            var settings = proxySettings
            settings["ExceptionsList"] = ["*.local", entry]
            XCTAssertEqual(SystemProxyParser.parse(settings), .https(endpoint), "Safe bypass rejected: \(entry)")
        }
    }

    func testUnsafeOverflowFakeIPPublicAndMalformedIPCIDRBypassesBlockAuthorization() {
        let unsafeEntries = [
            // All-traffic and unspecified
            "0.0.0.0/0", "::/0", "0.0.0.0", "0.0.0.0/8", "::", "::/128", "0.0.0.0/1", "::/1",
            // Fake-IP (RFC 2544)
            "198.18.0.0/15", "198.18.0.1", "198.18.0.0/16", "198.19.255.1",
            // Public IP and CIDR
            "1.1.1.1", "8.8.8.8/32", "104.16.0.0/12", "160.79.104.0/23",
            "2606:4700::/32", "[2606:4700::1111]",
            // Boundary overflow out of allowed private blocks
            "10.0.0.0/7", "127.0.0.0/7", "172.16.0.0/11", "172.32.0.0/16",
            "192.168.0.0/15", "169.254.0.0/15", "169.254/8", "100.64.0.0/9", "100.128.0.1",
            "::1/127", "fe80::/9", "fec0::/10", "fc00::/6",
            // IPv4-mapped and transition IPv6
            "::ffff:0:0/96", "::ffff:127.0.0.1", "64:ff9b::/96", "2002::/16",
            // Documentation, multicast, broadcast
            "192.0.2.0/24", "2001:db8::/32", "224.0.0.0/4", "255.255.255.255",
            // Malformed, ambiguous, and legacy inet_aton forms
            "10.0.0.0/33", "10.0.0.0/-1", "10.0.0.0/", "10.0.0.0/08", "10.0.0.0/8/16",
            "169.254/24", "10/16", "169.254", "012.0.0.1", "0x7f.0.0.1", "0x68100001", "2130706433",
            "10.*.0.0/8", "fe80::1%en0", "[127.0.0.1]", "[::1", "::1]", "claude.ai/foo", "/8",
            "127.0.0.1\n"
        ]
        for entry in unsafeEntries {
            XCTAssertFalse(IPAddress.isSafeLocalBypass(entry), "Must reject unsafe bypass: \(entry)")
            var settings = proxySettings
            settings["ExceptionsList"] = [entry]
            guard case .unsupported = SystemProxyParser.parse(settings) else {
                return XCTFail("Unsafe IP/CIDR exception was allowed: \(entry)")
            }
        }

        // Mixed proxy defaults + any single unsafe entry must fail closed.
        for dangerous in ["claude.ai", "0.0.0.0/0", "198.18.0.0/15", "104.16.0.0/12", "10.0.0.0/7"] {
            var settings = proxySettings
            settings["ExceptionsList"] = ["127.0.0.1", "192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12",
                                          "localhost", "*.local", "<local>", dangerous]
            guard case .unsupported = SystemProxyParser.parse(settings) else {
                return XCTFail("Dangerous entry hidden by mixed proxy defaults: \(dangerous)")
            }
        }

        // Non-string ExceptionsList must fail closed rather than silently treating as empty.
        var malformed = proxySettings
        malformed["ExceptionsList"] = [123]
        guard case .unsupported = SystemProxyParser.parse(malformed) else {
            return XCTFail("Malformed ExceptionsList type must not be ignored")
        }
    }

    func testCommonProxyBypassListDoesNotBlockUnrelatedHTTPSHosts() {
        var settings = proxySettings
        settings["HTTPEnable"] = 1
        settings["HTTPProxy"] = endpoint.host
        settings["HTTPPort"] = endpoint.port
        settings["SOCKSEnable"] = 1
        settings["SOCKSProxy"] = endpoint.host
        settings["SOCKSPort"] = endpoint.port
        settings["ExceptionsList"] = ["*zhihu.com", "*jd.com", "localhost", "*.local", "127.*", "10.*",
                                      "172.16.*", "172.17.*", "172.18.*", "172.19.*", "172.2*",
                                      "172.30.*", "172.31.*", "192.168.*"]
        XCTAssertEqual(SystemProxyParser.parse(settings), .https(endpoint))
        let result = LocalInspector.evaluate(proxy: SystemProxyParser.parse(settings), routes: [], interfaces: nil,
            reachability: { _ in .reachable })
        XCTAssertEqual(result.transport, .systemHTTPS(endpoint), "Valid bypasses must not suppress the exit probe")
    }

    func testUnrelatedWildcardRulesDoNotHideProtectedBypasses() {
        for exception in ["claude.ai", "*.anthropic.com", ".claude.com", "*.cloudflare.com", "*"] {
            var settings = proxySettings
            settings["ExceptionsList"] = ["10.*", "*.local", "*zhihu.com", exception]
            guard case .unsupported = SystemProxyParser.parse(settings) else {
                return XCTFail("Protected bypass hidden by unrelated rules: \(exception)")
            }
        }
    }

    func testCLIUsesSelectedProxyAndClearsBypassEnvironment() {
        let transport = NetworkTransport.systemHTTPS(endpoint)
        let environment = ["PATH": "/usr/bin", "HTTPS_PROXY": "http://old:123", "ALL_PROXY": "socks5://old:123", "no_proxy": "*"]
        let proxyEnvironment = transport.cliEnvironment(from: environment)
        XCTAssertEqual(proxyEnvironment["HTTPS_PROXY"], endpoint.url)
        XCTAssertEqual(proxyEnvironment["https_proxy"], endpoint.url)
        XCTAssertNil(proxyEnvironment["ALL_PROXY"])
        XCTAssertNil(proxyEnvironment["no_proxy"])
        let tunnel = NetworkTransport.tunnel(["utun7"])
        XCTAssertEqual(tunnel.cliEnvironment(from: environment), ["PATH": "/usr/bin"])
    }

    func testEndpointValidationAndIPv6URL() {
        XCTAssertEqual(ProxyEndpoint(host: "[::1]", port: 8080)?.url, "http://[::1]:8080")
        XCTAssertNil(ProxyEndpoint(host: "http://localhost", port: 8080))
        XCTAssertNil(ProxyEndpoint(host: "localhost", port: 65536))
        XCTAssertNil(ProxyEndpoint(host: "user:password@localhost", port: 8080))
    }

    func testProxyChangesRequireRestartButTunnelRenumberingDoesNot() {
        let proxy = NetworkTransport.systemHTTPS(endpoint)
        let tunnel = NetworkTransport.tunnel(["utun7"])
        XCTAssertFalse(proxy.requiresProcessRestart(after: proxy))
        XCTAssertTrue(proxy.requiresProcessRestart(after: tunnel))
        XCTAssertTrue(tunnel.requiresProcessRestart(after: proxy))
        XCTAssertTrue(NetworkTransport.systemHTTPS(ProxyEndpoint(host: "localhost", port: 7891)!).requiresProcessRestart(after: proxy))
        XCTAssertFalse(NetworkTransport.tunnel(["utun8"]).requiresProcessRestart(after: tunnel))
    }

    func testExitProbeActuallyUsesProxyAndDoesNotFallbackAfterRejection() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let ready = expectation(description: "Proxy listening")
        let requested = expectation(description: "HTTPS CONNECT received")
        requested.assertForOverFulfill = false
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                if let data, !data.isEmpty {
                    let line = String(decoding: data, as: UTF8.self)
                    let allowed = ["CONNECT www.cloudflare.com:443", "CONNECT 1.1.1.1:443", "CONNECT claude.ai:443"]
                    XCTAssertTrue(allowed.contains(where: line.hasPrefix), "Unexpected proxy target: \(line)")
                    requested.fulfill()
                }
                connection.send(content: Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                    completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        await fulfillment(of: [ready], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        let proxy = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: Int(port.rawValue)))
        XCTAssertEqual(LocalInspector.checkEndpoint(proxy), .reachable)
        let result = await ExitInspector.inspect(transport: .systemHTTPS(proxy))
        await fulfillment(of: [requested], timeout: 3)
        guard case .unknown = result else { return XCTFail("Rejected proxy must not return direct exit success") }
    }
}
