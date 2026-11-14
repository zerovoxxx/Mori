import Foundation
import JavaScriptCore
import XCTest
@testable import GuardianCore

final class CoffeeInspectionTests: XCTestCase {
    private func risk(_ values: [String: Any]) throws -> CoffeeRisk {
        try JSONDecoder().decode(CoffeeRisk.self, from: JSONSerialization.data(withJSONObject: values))
    }

    private func geo(_ code: String) throws -> CoffeeGeo {
        try JSONDecoder().decode(CoffeeGeo.self, from: Data(#"{"country_code":"\#(code)"}"#.utf8))
    }

    func testScoreLabelsMatchWebsiteJavaScriptAtEveryBoundary() throws {
        // Reference function from the inspected website, not a second scoring algorithm.
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        function scoreLabel(score) {
          if (score >= 95) return {text:'极度纯净',cls:'tag-safe'};
          if (score >= 80) return {text:'纯净',cls:'tag-safe'};
          if (score >= 50) return {text:'良好',cls:'tag-info'};
          if (score >= 25) return {text:'中性',cls:'tag-warn'};
          return {text:'可疑',cls:'tag-danger'};
        }
        """)
        let levels: [String: CoffeeLevel] = ["tag-safe": .safe, "tag-info": .info, "tag-warn": .warning, "tag-danger": .danger]
        for score in [0.0, 24, 24.99, 25, 49.99, 50, 79.99, 80, 94.99, 95, 100] {
            let source = try XCTUnwrap(context.objectForKeyedSubscript("scoreLabel").call(withArguments: [score])?.toDictionary())
            let actual = CoffeeRules.score(ip: "1.1.1.1", risk: try risk(["trust_score": score, "countryCode": "sg"]))
            XCTAssertEqual(actual.text, source["text"] as? String)
            XCTAssertEqual(actual.level, levels[source["cls"] as? String ?? ""])
        }
    }

    func testMissingScoresRemainUnknownAndRestrictedRegionsUseWebsiteOverride() throws {
        XCTAssertNil(CoffeeRules.displayedScore(ip: nil, risk: try risk(["trust_score": 98])))
        XCTAssertEqual(CoffeeRules.score(ip: "1.1.1.1", risk: try risk([:])).level, .unknown)
        XCTAssertEqual(CoffeeRules.displayedScore(ip: "1.1.1.1", risk: try risk(["trust_score": 98, "countryCode": "hk"])), 0)
        XCTAssertEqual(CoffeeRules.score(ip: "1.1.1.1", risk: try risk(["trust_score": 98, "countryCode": "HK"])).text, "不可访问")
        XCTAssertEqual(CoffeeRules.displayedScore(ip: "1.1.1.1", risk: try risk(["trust_score": 41, "countryCode": "sg"])), 41)
        XCTAssertEqual(CoffeeRules.flag(nil).level, .unknown)
        XCTAssertEqual(CoffeeRules.flag(false).level, .safe)
        XCTAssertEqual(CoffeeRules.flag(true).level, .danger)
    }

    func testDNSVerdictsPreserveWebsiteEmptyAndCountryRules() throws {
        let cn = CoffeeResolver(ip: "1.1.1.1", geo: try geo("cn"))
        let us = CoffeeResolver(ip: "8.8.8.8", geo: try geo("us"))
        XCTAssertEqual(CoffeeRules.dns([], claudeCountry: "Singapore").text, "DNS 加密或未暴露出口")
        XCTAssertEqual(CoffeeRules.dns([us, cn], claudeCountry: "Singapore").level, .warning)
        XCTAssertEqual(CoffeeRules.dns([cn], claudeCountry: "China").level, .safe)
        XCTAssertEqual(CoffeeRules.dns([us], claudeCountry: "Japan").level, .safe)
    }

    func testUDPMatchesWebsiteCandidateRulesWithoutInventingIPv6Verdicts() {
        let candidates = ["192.168.1.1", "172.1.2.3", "198.18.0.1", "2001:4860:4860::8888", "1.1.1.1", "8.8.8.8"]
        XCTAssertEqual(CoffeeRules.publicUDPAddresses(candidates), ["1.1.1.1", "8.8.8.8"])
        XCTAssertEqual(CoffeeRules.udp(candidates, claudeIP: "1.1.1.1").level, .warning)
        XCTAssertEqual(CoffeeRules.udp(["1.1.1.1"], claudeIP: "1.1.1.1").level, .safe)
        XCTAssertEqual(CoffeeRules.udp(["8.8.8.8"], claudeIP: nil).level, .safe)
        XCTAssertEqual(CoffeeRules.udp([], claudeIP: nil).text, "WebRTC 已禁用或无泄露")
        XCTAssertEqual(CoffeeRules.udp(["2001:4860:4860::8888"], claudeIP: "1.1.1.1").text, "未检测到泄露")
    }

    func testLanguageAndTimezoneUseWebsiteMappingsAndTolerance() throws {
        let snapshot = try JSONDecoder().decode(CoffeeBrowserSnapshot.self, from: Data(#"""
        {"candidates":[],"timeZone":"Asia/Singapore","offsetMinutes":480,"languages":["zh-CN"],
         "platform":"MacIntel","userAgent":"WebKit","cookiesEnabled":true,"networkType":"不支持检测",
         "doNotTrack":"未设置","touchPoints":0,"webglRenderer":"不支持","canvasHash":"A","webglHash":"B"}
        """#.utf8))
        XCTAssertEqual(CoffeeRules.language(snapshot.languages, risk: try risk(["countryCode": "SG"])).level, .safe)
        XCTAssertEqual(CoffeeRules.language(snapshot.languages, risk: try risk(["countryCode": "JP"])).level, .warning)
        XCTAssertEqual(CoffeeRules.timezone(snapshot, risk: try risk(["countryCode": "JP"])).text, "时区一致")
        XCTAssertEqual(CoffeeRules.timezone(snapshot, risk: try risk(["timezone": "Pacific/Honolulu"])).level, .warning)
    }

    func testAvailabilityPreservesWebsiteLatencyAndRegionRules() throws {
        for (ms, label) in [(249, "正常"), (250, "良好"), (499, "良好"), (500, "较慢")] {
            let probe = CoffeeAvailability(host: "claude.ai", milliseconds: ms, reachable: true)
            XCTAssertEqual(CoffeeRules.availability(probe, risk: nil).text, label)
        }
        let reachable = CoffeeAvailability(host: "claude.ai", milliseconds: 20, reachable: true)
        XCTAssertEqual(CoffeeRules.availability(reachable, risk: try risk(["countryCode": "CN"])).text, "不可访问")
    }

    func testCoffeeUsesSelectedProxyAndNoPersistentCookieOrDiskCache() throws {
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7890))
        let configuration = CoffeeInspector.configuration(transport: .systemHTTPS(endpoint))
        XCTAssertEqual(configuration.connectionProxyDictionary?["HTTPSProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(configuration.connectionProxyDictionary?["HTTPSPort"] as? Int, 7890)
        XCTAssertEqual(configuration.connectionProxyDictionary?["ProxyAutoConfigEnable"] as? Int, 0)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertEqual(configuration.urlCache?.diskCapacity, 0)
    }

    func testFullInspectionKeepsMeasuredIPUsesFallbacksAndMakesNoSessionUpload() async throws {
        let server = CoffeeFixtureServer()
        let inspector = CoffeeInspector(request: { url, _ in try await server.response(url) }, pause: { _ in })
        let report = await inspector.inspect(transport: .tunnel(["utun7"]))
        XCTAssertEqual(report.claude.value?.ip, "1.1.1.1")
        XCTAssertEqual(report.risk.value?.ip, "1.1.1.2")
        XCTAssertEqual(report.domestic.value, "8.8.8.8")
        XCTAssertEqual(report.geolocation.count, 3)
        XCTAssertEqual(CoffeeRules.displayedScore(ip: report.claude.value?.ip, risk: report.risk.value), 41)
        XCTAssertNotNil(report.dns.value)
        XCTAssertEqual(report.service.value?.indicator, "none")
        XCTAssertEqual(report.availability.count, 2)
        let requests = await server.requests
        XCTAssertTrue(requests.contains { $0.host == "my.ip.cn" })
        XCTAssertTrue(requests.contains { $0.path == "/api/geoip-batch" })
        XCTAssertTrue(requests.contains { $0.host?.hasSuffix(".d.ip.net.coffee") == true })
        XCTAssertFalse(requests.contains { $0.path == "/api/session" })
        XCTAssertFalse(requests.contains { $0.host?.contains("google-analytics") == true })
    }

    func testFailedRiskAndDNSCallsRemainUnavailableRatherThanSafe() async {
        let inspector = CoffeeInspector(request: { _, _ in throw URLError(.timedOut) }, pause: { _ in })
        let report = await inspector.inspect(transport: .tunnel(["utun7"]))
        XCTAssertNil(report.risk.value)
        XCTAssertNotNil(report.risk.error)
        XCTAssertNil(report.dns.value)
        XCTAssertNotNil(report.dns.error)
        XCTAssertEqual(CoffeeRules.score(ip: nil, risk: report.risk.value).level, .unknown)
    }

    func testGeoBatchFailureFallsBackToIndividualWebsiteEndpoints() async {
        let server = CoffeeFixtureServer(failBatch: true)
        let inspector = CoffeeInspector(request: { url, _ in try await server.response(url) }, pause: { _ in })
        let values = await inspector.geolocate(["1.1.1.1", "8.8.8.8", "1.1.1.1"])
        XCTAssertEqual(values.count, 2)
        let requests = await server.requests
        XCTAssertEqual(requests.filter { $0.path.hasPrefix("/api/geoip/") }.count, 2)
    }
}

private actor CoffeeFixtureServer {
    var requests: [URL] = []
    let failBatch: Bool
    init(failBatch: Bool = false) { self.failBatch = failBatch }

    func response(_ url: URL) throws -> CoffeeHTTPResponse {
        requests.append(url)
        if url.host == "2026.ip138.com" { throw URLError(.cannotConnectToHost) }
        let content: String
        var status = 200
        if url.path == "/cdn-cgi/trace" {
            content = "ip=\(url.host == "1.1.1.1" ? "9.9.9.9" : "1.1.1.1")\nloc=SG\n"
        } else if url.host == "my.ip.cn" {
            content = "<b>8.8.8.8</b>"
        } else if url.path.hasPrefix("/api/iprisk/") {
            content = #"{"ip":"1.1.1.2","cidr":"1.1.1.0/24","trust_score":41,"countryCode":"sg","country":"Singapore","is_datacenter":true,"is_vpn":false,"asn":13335}"#
        } else if url.path == "/api/geoip-batch" {
            status = failBatch ? 503 : 200
            content = #"{"1.1.1.1":{"country":"Singapore","country_code":"sg"},"8.8.8.8":{"country":"United States","country_code":"us"},"9.9.9.9":{"country":"United States","country_code":"us"}}"#
        } else if url.path.hasPrefix("/api/geoip/") {
            content = #"{"country":"United States","country_code":"us"}"#
        } else if url.path.hasPrefix("/api/dns/result/") {
            content = #"{"dns_servers":[]}"#
        } else if url.path == "/claude/status.json" {
            content = #"{"overall_indicator":"none"}"#
        } else { content = "" }
        return CoffeeHTTPResponse(data: Data(content.utf8), status: status)
    }
}
