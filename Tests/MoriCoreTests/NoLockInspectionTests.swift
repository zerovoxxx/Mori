import XCTest
@testable import MoriCore

final class NoLockInspectionTests: XCTestCase {
    private let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 7892)!
    private let cf = ["https://1.1.1.1/dns-query#RULES", "https://1.0.0.1/dns-query#RULES"]
    private let bootstrap = ["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"]

    private var configuration: [String: Any] {
        ["overrideDns": true, "networkProps": ["systemProxy": true],
         "patchClashConfig": ["mixed-port": 7892, "tun": ["enable": true],
             "dns": ["enable": true, "enhanced-mode": "redir-host", "nameserver": cf,
                     "respect-rules": true,
                     "default-nameserver": bootstrap, "proxy-server-nameserver": bootstrap,
                     "nameserver-policy": ["geosite:cn": cf[0]], "direct-nameserver": [String](), "fallback": [String]()]]]
    }

    private var snapshot: NoLockSnapshot {
        var snapshot = NoLockSnapshot()
        snapshot.configuration = configuration
        snapshot.services = [NoLockNetworkService(name: "Wi-Fi", device: "en1", disabled: false),
                             NoLockNetworkService(name: "Ethernet", device: "en0", disabled: false),
                             NoLockNetworkService(name: "USB LAN", device: "en8", disabled: false)]
        for service in snapshot.services! { snapshot.serviceDNS.updateValue(["1.1.1.1", "1.0.0.1"], forKey: service.name) }
        snapshot.proxy = .https(endpoint)
        snapshot.endpointReachability = .reachable
        snapshot.interfaces = ["en0", "en1", "en8", "utun4"]
        snapshot.routes = ["utun4", "utun4"]
        snapshot.coreRunning = true
        return snapshot
    }

    private func checks(_ value: NoLockSnapshot) -> [String: NoLockCheck] {
        Dictionary(uniqueKeysWithValues: NoLockInspector.evaluate(value).map { ($0.id, $0) })
    }

    private func changingDNS(_ snapshot: NoLockSnapshot, _ body: (inout [String: Any]) -> Void) -> NoLockSnapshot {
        var result = snapshot
        var config = result.configuration!
        var patch = config["patchClashConfig"] as! [String: Any]
        var dns = patch["dns"] as! [String: Any]
        body(&dns)
        patch["dns"] = dns
        config["patchClashConfig"] = patch
        result.configuration = config
        return result
    }

    func testVerifiedCloudflareAndAliBootstrapAreAcceptedWithoutLeakClaim() {
        let result = checks(snapshot)
        for id in ["system-proxy-setting", "system-proxy-live", "tun-setting", "tun-live", "main-dns", "default-nameserver", "proxy-nameserver", "dns-mode", "nic-dns-en0", "nic-dns-en1", "nic-dns-en8"] {
            XCTAssertEqual(result[id]?.level, .pass, id)
        }
        XCTAssertEqual(result["campus-mode"]?.level, .info)
        XCTAssertTrue(result["proxy-nameserver"]!.detail.contains("不等于所有网站"))
        XCTAssertEqual(NoLockReport(checks: Array(result.values)).overallLevel, .pass)
    }

    func testSystemProxyIsRequiredEvenWhenTunnelWorks() {
        var value = snapshot
        value.configuration?["networkProps"] = ["systemProxy": false]
        value.proxy = ProxyConfiguration.none
        let result = checks(value)
        XCTAssertEqual(result["tun-live"]?.level, .pass)
        XCTAssertEqual(result["system-proxy-setting"]?.level, .failure)
        XCTAssertEqual(result["system-proxy-live"]?.level, .failure)
        XCTAssertEqual(NoLockReport(checks: Array(result.values)).overallLevel, .failure)
    }

    func testTUNIsRequiredEvenWhenSystemProxyIsHealthy() {
        var value = snapshot
        var patch = value.configuration!["patchClashConfig"] as! [String: Any]
        patch["tun"] = ["enable": false]
        value.configuration?["patchClashConfig"] = patch
        let result = checks(value)
        XCTAssertEqual(result["system-proxy-live"]?.level, .pass)
        XCTAssertEqual(result["tun-setting"]?.level, .failure)
    }

    func testUnreadableConfigurationDoesNotPassAndDoesNotLeakRawValue() throws {
        var value = snapshot
        value.configuration = nil
        value.configurationError = "NoLock 配置不可读或格式无效"
        let result = checks(value)
        XCTAssertEqual(result["config-read"]?.level, .unknown)
        XCTAssertEqual(result["dns-override"]?.level, .unknown)
        XCTAssertEqual(result["main-dns"]?.level, .unknown)
        XCTAssertEqual(NoLockReport(checks: Array(result.values)).overallLevel, .unknown)
        XCTAssertNil(NoLockInspector.configuration(from: "secret malformed preferences"))
        XCTAssertNil(NoLockInspector.configuration(from: "[]"))
        XCTAssertNil(NoLockInspector.configuration(from: "{}"))
    }

    func testOnlyHTTPSCloudflareResolversWithCertificateVerificationPass() {
        for address in ["http://1.1.1.1/dns-query", "tls://1.1.1.1", "1.1.1.1", "https://dns.alidns.com/dns-query",
                        "https://cloudflare-dns.com.evil.example/dns-query", "https://user:secret@1.1.1.1/dns-query",
                        "https://1.1.1.1/dns-query#RULES&skip-cert-verify=true", "https://1.1.1.1:8443/dns-query"] {
            XCTAssertFalse(NoLockInspector.isCloudflareDoH(address), address)
            XCTAssertEqual(checks(changingDNS(snapshot) { $0["nameserver"] = [address] })["main-dns"]?.level, .failure)
        }
        XCTAssertTrue(NoLockInspector.isCloudflareDoH("https://cloudflare-dns.com/dns-query#RULES"))
        XCTAssertTrue(NoLockInspector.isCloudflareDoH(cf[0]))
    }

    func testResolverCredentialsAndCustomPolicyNamesAreNotDisplayed() throws {
        let value = changingDNS(snapshot) {
            $0["nameserver"] = ["https://user:VERY_PRIVATE_PASSWORD@custom.example/dns-query?token=SECRET_TOKEN"]
            $0["nameserver-policy"] = ["geosite:cn": bootstrap,
                                       "private-company.example": "https://custom.example/dns-query?token=SECRET_TOKEN"] as [String: Any]
        }
        let report = NoLockReport(checks: NoLockInspector.evaluate(value))
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for secret in ["VERY_PRIVATE_PASSWORD", "SECRET_TOKEN", "private-company.example", "custom.example"] {
            XCTAssertFalse(encoded.contains(secret))
        }
    }

    func testDomainPolicyOverridesCannotHideBehindHealthyMainDNS() {
        let value = changingDNS(snapshot) { $0["nameserver-policy"] = ["geosite:cn": "https://doh.pub/dns-query"] }
        let result = checks(value)
        XCTAssertEqual(result["main-dns"]?.level, .pass)
        XCTAssertEqual(result["dns-policy"]?.level, .warning)
        let privateValue = changingDNS(snapshot) { $0["nameserver-policy"] = ["geosite:cn": "10.0.0.1"] }
        XCTAssertEqual(checks(privateValue)["dns-policy"]?.level, .warning, "Private destination alone cannot prove policy matches only private domains")
    }

    func testChinaDomainPolicyAcceptsApprovedAliDoHInStringAndArrayForms() {
        let values: [Any] = [bootstrap[0], bootstrap[1], [bootstrap[0]], [bootstrap[1]],
                             bootstrap, Array(bootstrap.reversed()), [cf[0], bootstrap[0]]]
        for servers in values {
            let value = changingDNS(snapshot) {
                $0["nameserver-policy"] = ["geosite:cn": servers, "+.example.com": cf] as [String: Any]
            }
            let result = checks(value)
            XCTAssertEqual(result["dns-policy"]?.level, .pass)
            XCTAssertTrue(result["dns-policy"]!.summary.contains("中国域名使用阿里 DoH"))
            XCTAssertTrue(result["dns-policy"]!.detail.contains("不证明实际 DNS 出口"))
            XCTAssertEqual(NoLockReport(checks: Array(result.values)).overallLevel, .pass)
        }
    }

    func testChinaDomainPolicyExceptionDoesNotApplyToOtherDomainScopes() {
        for pattern in ["+.example.com", "geosite:geolocation-!cn", "geosite:cn,geolocation-!cn", "geosite:cn-extra", "rule-set:cn"] {
            let value = changingDNS(snapshot) { $0["nameserver-policy"] = [pattern: bootstrap] }
            XCTAssertEqual(checks(value)["dns-policy"]?.level, .warning, pattern)
        }
        let mixed = changingDNS(snapshot) {
            $0["nameserver-policy"] = ["geosite:cn": bootstrap, "+.example.com": bootstrap]
        }
        XCTAssertEqual(checks(mixed)["dns-policy"]?.level, .warning)
    }

    func testChinaDomainPolicyDoesNotAcceptUnapprovedOrChangedResolvers() {
        for server in ["223.5.5.5", "http://223.5.5.5/dns-query#DIRECT", "tls://223.5.5.5#DIRECT",
                       "https://223.5.5.5/dns-query", "https://223.6.6.6/dns-query#RULES",
                       "https://223.5.5.5/dns-query#DIRECT&skip-cert-verify=true",
                       "https://user:secret@223.5.5.5/dns-query#DIRECT",
                       "https://223.5.5.5/dns-query?token=SECRET_TOKEN#DIRECT",
                       "https://223.5.5.5:8443/dns-query#DIRECT", "https://223.5.5.5/other#DIRECT",
                       "https://223.5.5.5.evil.example/dns-query#DIRECT", "https://doh.pub/dns-query#DIRECT"] {
            let value = changingDNS(snapshot) { $0["nameserver-policy"] = ["geosite:cn": [bootstrap[0], server]] }
            XCTAssertEqual(checks(value)["dns-policy"]?.level, .warning, server)
        }
    }

    func testChinaDomainPolicyDoesNotHidePrivateOrMalformedExceptions() {
        let privateValue = changingDNS(snapshot) {
            $0["nameserver-policy"] = ["geosite:cn": bootstrap, "private-company.example": "10.0.0.1"] as [String: Any]
        }
        let privateCheck = checks(privateValue)["dns-policy"]!
        XCTAssertEqual(privateCheck.level, .warning)
        XCTAssertTrue(privateCheck.summary.contains("私网 DNS 策略"))

        let malformedValues: [Any] = [[String](), 42, ["invalid": "value"]]
        for malformed in malformedValues {
            let value = changingDNS(snapshot) {
                $0["nameserver-policy"] = ["geosite:cn": malformed]
            }
            XCTAssertEqual(checks(value)["dns-policy"]?.level, .unknown)
        }
    }

    func testChinaPolicyExceptionDoesNotChangeMainDNSOrFallbackChecks() {
        let value = changingDNS(snapshot) {
            $0["nameserver-policy"] = ["geosite:cn": bootstrap]
            $0["nameserver"] = bootstrap
            $0["fallback"] = bootstrap
        }
        let result = checks(value)
        XCTAssertEqual(result["dns-policy"]?.level, .pass)
        XCTAssertEqual(result["main-dns"]?.level, .failure)
        XCTAssertEqual(result["dns-fallback"]?.level, .warning)
    }

    func testUnencryptedBootstrapWarnsAndNeverClaimsOrdinarySiteLeak() {
        let value = changingDNS(snapshot) { $0["default-nameserver"] = ["223.5.5.5"]; $0["proxy-server-nameserver"] = ["1.1.1.1"] }
        let result = checks(value)
        XCTAssertEqual(result["default-nameserver"]?.level, .warning)
        XCTAssertEqual(result["proxy-nameserver"]?.level, .warning)
        XCTAssertEqual(result["main-dns"]?.level, .pass)
    }

    func testNonCloudflareFallbackIsNotHiddenByHealthyMainDNS() {
        let value = changingDNS(snapshot) { $0["fallback"] = ["https://dns.google/dns-query"] }
        let result = checks(value)
        XCTAssertEqual(result["main-dns"]?.level, .pass)
        XCTAssertEqual(result["dns-fallback"]?.level, .warning)
    }

    func testMissingOrChangedDNSRoutingCannotPass() {
        let direct = changingDNS(snapshot) { $0["respect-rules"] = false }
        XCTAssertEqual(checks(direct)["dns-routing"]?.level, .warning)
        let missing = changingDNS(snapshot) { $0.removeValue(forKey: "respect-rules") }
        XCTAssertEqual(checks(missing)["dns-routing"]?.level, .unknown)
    }

    func testEveryPhysicalServiceHasItsOwnDNSVerdict() {
        var value = snapshot
        value.serviceDNS.updateValue(["223.5.5.5"], forKey: "Ethernet")
        value.serviceDNS.updateValue(nil, forKey: "USB LAN")
        let result = checks(value)
        XCTAssertEqual(result["nic-dns-en1"]?.level, .pass)
        XCTAssertEqual(result["nic-dns-en0"]?.level, .failure)
        XCTAssertEqual(result["nic-dns-en8"]?.level, .unknown)
    }

    func testServicesSharingADeviceHaveStableUniqueCheckIDs() {
        var value = snapshot
        value.services = [NoLockNetworkService(name: "办公室有线", device: "en0", disabled: false),
                          NoLockNetworkService(name: "Ethernet", device: "en0", disabled: false),
                          NoLockNetworkService(name: "Wi-Fi", device: "en1", disabled: false)]
        value.serviceDNS.updateValue(["223.5.5.5"], forKey: "办公室有线")
        let original = NoLockInspector.evaluate(value).filter { $0.id.hasPrefix("nic-dns-") }
        XCTAssertEqual(original.count, 3)
        XCTAssertEqual(Set(original.map(\.id)).count, 3)
        XCTAssertEqual(original.first(where: { $0.title.hasPrefix("Wi-Fi") })?.id, "nic-dns-en1")
        XCTAssertEqual(original.first(where: { $0.title.hasPrefix("办公室有线") })?.level, .failure)
        XCTAssertEqual(original.first(where: { $0.title.hasPrefix("Ethernet") })?.level, .pass)

        value.services?.reverse()
        let reordered = NoLockInspector.evaluate(value).filter { $0.id.hasPrefix("nic-dns-") }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: original.map { ($0.title, $0.id) }),
                       Dictionary(uniqueKeysWithValues: reordered.map { ($0.title, $0.id) }))
    }

    func testPhysicalServiceDiscoveryExcludesBridgeAndSupportsRenamedServices() {
        let order = """
        An asterisk (*) denotes that a network service is disabled.
        (1) Renamed wired connection
        (Hardware Port: Ethernet, Device: en0)
        (2) USB Ethernet
        (Hardware Port: USB 10/100/1000 LAN, Device: en8)
        (3) Thunderbolt Bridge
        (Hardware Port: Thunderbolt Bridge, Device: bridge0)
        (4) *Wi-Fi
        (Hardware Port: Wi-Fi, Device: en1)
        """
        let services = NoLockInspector.physicalServices(from: order)
        XCTAssertEqual(services.map(\.name), ["Renamed wired connection", "USB Ethernet", "Wi-Fi"])
        XCTAssertTrue(services.last!.disabled)
        XCTAssertEqual(NoLockInspector.dnsServers(from: "1.1.1.1\n1.0.0.1\n"), ["1.1.1.1", "1.0.0.1"])
        XCTAssertEqual(NoLockInspector.dnsServers(from: "There aren't any DNS Servers set on Wi-Fi.\n"), [])
        XCTAssertNil(NoLockInspector.dnsServers(from: "Error: not permitted"))
        XCTAssertNil(NoLockInspector.dnsServers(from: ""))
    }

    func testPartialOrUnavailableTunnelRoutesDoNotFalselyPass() {
        var value = snapshot
        value.routes = ["utun4", "en0"]
        XCTAssertEqual(checks(value)["tun-live"]?.level, .warning)
        value.routes = ["en0", "en0"]
        XCTAssertEqual(checks(value)["tun-live"]?.level, .warning)
        value.routes = ["utun4", nil]
        XCTAssertEqual(checks(value)["tun-live"]?.level, .unknown)
        value.routes = ["utun999", "utun999"]
        XCTAssertEqual(checks(value)["tun-live"]?.level, .unknown)
    }

    func testActualProxyPortAndReachabilityAreIndependentFromSavedToggle() {
        var value = snapshot
        value.proxy = .https(ProxyEndpoint(host: "127.0.0.1", port: 9999)!)
        XCTAssertEqual(checks(value)["system-proxy-live"]?.level, .failure)
        value.proxy = .https(endpoint)
        value.endpointReachability = .refused
        XCTAssertEqual(checks(value)["system-proxy-live"]?.level, .failure)
        value.endpointReachability = .unavailable
        XCTAssertEqual(checks(value)["system-proxy-live"]?.level, .unknown)
        value.proxy = .unsupported("secret untrusted proxy detail")
        let result = checks(value)["system-proxy-live"]!
        XCTAssertEqual(result.level, .unknown)
        XCTAssertFalse(result.detail.contains("secret"))
    }

}
