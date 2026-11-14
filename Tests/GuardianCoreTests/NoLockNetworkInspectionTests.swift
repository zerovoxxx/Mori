import Foundation
import XCTest
@testable import GuardianCore

final class NoLockNetworkInspectionTests: XCTestCase {
    private let trace = Data("ip=1.1.1.1\nloc=SG\ncolo=SIN\n".utf8)

    func testOnlyChatGPTTraceIsRequested() async {
        let fixture = NoLockHTTPFixture()
        let inspector = NoLockNetworkInspector { url in await fixture.response(url) }
        let results = await inspector.inspect()
        XCTAssertEqual(results.map(\.id), ["network-chatgpt"])
        XCTAssertTrue(results.allSatisfy { $0.level == .pass })
        let requests = await fixture.urls
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.compactMap(\.host), ["chatgpt.com"])
        XCTAssertTrue(requests.allSatisfy { $0.scheme == "https" && $0.path == "/cdn-cgi/trace" })
        XCTAssertTrue(results.allSatisfy { $0.detail.contains("不包含登录信息") })
        XCTAssertFalse(results.map(\.summary).joined().contains("1.1.1.1"))
    }

    func testTLSFailureRemainsUnknown() async {
        let inspector = NoLockNetworkInspector { _ in throw URLError(.secureConnectionFailed) }
        let results = await inspector.inspect()
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results.allSatisfy { $0.level == .unknown })
        XCTAssertTrue(results.allSatisfy { $0.summary == "TLS 连接未建立" })
    }

    func testHTTPAndSuccessfulHTMLDoNotCountAsSuccessfulConnectivity() async {
        let httpInspector = NoLockNetworkInspector { url in
            NoLockHTTPResponse(data: Data(), status: 403, url: url)
        }
        let rejected = await httpInspector.inspect()
        XCTAssertEqual(rejected.first?.level, .warning)
        XCTAssertEqual(rejected.count, 1)

        let htmlInspector = NoLockNetworkInspector { url in
            NoLockHTTPResponse(data: Data("<html>Sign in</html>".utf8), status: 200, url: url)
        }
        let htmlResults = await htmlInspector.inspect()
        XCTAssertTrue(htmlResults.allSatisfy { $0.level == .unknown })
    }

    func testRedirectedOrOversizedResponsesCannotProducePassingResults() async {
        let redirected = NoLockNetworkInspector { _ in
            NoLockHTTPResponse(data: self.trace, status: 200, url: URL(string: "https://example.com/cdn-cgi/trace")!)
        }
        let redirectedResults = await redirected.inspect()
        XCTAssertTrue(redirectedResults.allSatisfy { $0.level == .unknown })

        let oversized = NoLockNetworkInspector { url in
            NoLockHTTPResponse(data: self.trace + Data(repeating: 32, count: 17_000), status: 200, url: url)
        }
        let oversizedResults = await oversized.inspect()
        XCTAssertTrue(oversizedResults.allSatisfy { $0.level == .unknown })

        let altered = NoLockNetworkInspector { _ in
            NoLockHTTPResponse(data: self.trace, status: 200, url: URL(string: "https://chatgpt.com:8443/cdn-cgi/trace")!)
        }
        let alteredResults = await altered.inspect()
        XCTAssertTrue(alteredResults.allSatisfy { $0.level == .unknown })
    }

    func testMissingConfirmedTransportSkipsNetworkInsteadOfUsingDirectFallback() async {
        let results = await NoLockNetworkInspector.inspect(transport: nil)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.id, "network-chatgpt")
        XCTAssertTrue(results.allSatisfy { $0.level == .unknown && $0.summary == "未发送网络请求" })
    }

    func testCancelledTaskSkipsTheRequest() async {
        let fixture = NoLockHTTPFixture()
        let inspector = NoLockNetworkInspector { url in await fixture.response(url) }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await inspector.inspect()
        }
        let results = await cancelled.value
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.level, .unknown)
        XCTAssertEqual(results.first?.summary, "检测已取消")
        let requests = await fixture.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testRequestCancellationIsReportedWithoutPassing() async {
        let inspector = NoLockNetworkInspector { _ in throw URLError(.cancelled) }
        let results = await inspector.inspect()
        XCTAssertEqual(results.first?.level, .unknown)
        XCTAssertEqual(results.first?.summary, "检测已取消")
    }
}

private actor NoLockHTTPFixture {
    var urls: [URL] = []

    func response(_ url: URL) -> NoLockHTTPResponse {
        urls.append(url)
        return NoLockHTTPResponse(data: Data("ip=1.1.1.1\nloc=SG\ncolo=SIN\n".utf8), status: 200, url: url)
    }
}
