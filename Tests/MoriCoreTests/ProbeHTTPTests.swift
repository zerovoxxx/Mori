import XCTest
import Network
import Darwin
@testable import MoriCore

private final class HTTPRequestCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    private var completed = false
    private let received: XCTestExpectation
    init(_ received: XCTestExpectation) { self.received = received }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: bytes, as: UTF8.self) }
    func append(_ data: Data) {
        lock.lock()
        bytes.append(data)
        let notify = !completed && bytes.range(of: Data("\r\n\r\n".utf8)) != nil
        if notify { completed = true }
        lock.unlock()
        if notify { received.fulfill() }
    }
}

private final class HTTPConnectionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); count += 1; lock.unlock() }
}

private func serveProbeHTTP(_ connection: NWConnection, response: Data?, capture: HTTPRequestCapture? = nil) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
        guard let data, !data.isEmpty, error == nil else { connection.cancel(); return }
        capture?.append(data)
        if let response {
            connection.send(content: response, completion: .contentProcessed { error in
                if error != nil { connection.cancel() }
                else { serveProbeHTTP(connection, response: response, capture: capture) }
            })
        } else if capture != nil {
            serveProbeHTTP(connection, response: nil, capture: capture)
        } else {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in connection.cancel() }
        }
    }
}

final class ProbeHTTPTests: XCTestCase {
    private let transport = NetworkTransport.tunnel(["test-loopback"])

    private func server(body: Data, status: Int = 200, extraHeaders: String = "",
                        cacheControl: String = "no-store", stall: Bool = false, connected: XCTestExpectation? = nil,
                        capture: HTTPRequestCapture? = nil) async throws -> (NWListener, URL, HTTPConnectionCounter) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = expectation(description: "Loopback HTTP ready")
        let counter = HTTPConnectionCounter()
        let header = "HTTP/1.1 \(status) Test\r\nContent-Length: \(body.count)\r\nCache-Control: \(cacheControl)\r\nConnection: keep-alive\r\n\(extraHeaders)\r\n"
        let response = Data(header.utf8) + body
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            counter.increment()
            connected?.fulfill()
            connection.start(queue: .global())
            serveProbeHTTP(connection, response: stall ? nil : response, capture: capture)
        }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        return (listener, URL(string: "http://127.0.0.1:\(port.rawValue)/")!, counter)
    }

    func testRequestRemainsIdenticalWhileArgumentsContainNoRequestDetails() async throws {
        let received = expectation(description: "Request headers received")
        let capture = HTTPRequestCapture(received)
        let (listener, base, _) = try await server(body: Data(), stall: true, capture: capture)
        defer { listener.cancel() }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = "/a quoted \"path\""
        components.queryItems = [URLQueryItem(name: "target", value: "Claude \\ \"中文\"")]
        let url = components.url!
        let request = Task { try? await ProbeHTTP.request(url, transport: transport, timeout: 5,
                                                        maximumBytes: 1024, noCache: true) }
        defer { request.cancel() }
        await fulfillment(of: [received], timeout: 3)
        let headers = capture.text
        XCTAssertTrue(headers.hasPrefix("GET \(components.percentEncodedPath)?\(components.percentEncodedQuery!) HTTP/1.1\r\n"))
        XCTAssertTrue(headers.contains("User-Agent: AccountGuardian\r\n"), "The on-wire User-Agent must stay compatible")
        XCTAssertTrue(headers.contains("Cache-Control: no-cache\r\n"))
        XCTAssertFalse(headers.lowercased().contains("cookie:"))
        let children = (ProcessInspector.snapshot() ?? []).filter { identity in
            guard URL(fileURLWithPath: identity.executable).lastPathComponent == "curl" else { return false }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            return proc_pidinfo(identity.pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_ppid == UInt32(getpid())
        }
        XCTAssertFalse(children.isEmpty, "The stalled request must still have a child to inspect")
        for child in children {
            XCTAssertEqual(Array(ProcessInspector.arguments(pid: child.pid).dropFirst()), ["--disable", "--config", "-"])
        }
        request.cancel()
        _ = await request.value
    }

    func testEachProbeUsesNewConnectionAndPreservesBinaryBody() async throws {
        let body = Data([0, 255, 10, 13, 128, 65])
        let (listener, url, connections) = try await server(body: body)
        defer { listener.cancel() }
        for _ in 0..<2 {
            let response = try await ProbeHTTP.request(url, transport: transport, timeout: 2, maximumBytes: 1024)
            XCTAssertEqual(response.data, body)
            XCTAssertEqual(response.status, 200)
            XCTAssertEqual(response.url, url)
        }
        XCTAssertEqual(connections.value, 2, "A keep-alive server must still see a new TCP connection on every probe")
    }

    func testEgressConsistencyRequestsUseTheSelectedProxy() async throws {
        let received = expectation(description: "Egress consistency request reached the proxy")
        received.assertForOverFulfill = false
        let capture = HTTPRequestCapture(received)
        let (proxy, url, _) = try await server(body: Data(), status: 403, capture: capture)
        defer { proxy.cancel() }
        let port = try XCTUnwrap(url.port)
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: port))

        let observation = await EgressConsistencyInspector(transport: .systemHTTPS(endpoint))
            .inspectConsistency(includeDomesticReference: false)
        await fulfillment(of: [received], timeout: 3)
        XCTAssertTrue(capture.text.contains("CONNECT claude.ai:443 ") || capture.text.contains("CONNECT 1.1.1.1:443 "))
        XCTAssertNil(observation.claude.value)
    }

    func testDNSPageUsesSelectedProxyForBothTriggersAndResultLookup() async throws {
        let received = expectation(description: "DNS requests reached the test proxy")
        let capture = HTTPRequestCapture(received)
        let (proxy, url, _) = try await server(body: Data(), status: 403, capture: capture)
        defer { proxy.cancel() }
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: try XCTUnwrap(url.port)))
        let result = await DNSLeakProbe(transport: .systemHTTPS(endpoint)).inspect()
        await fulfillment(of: [received], timeout: 1)
        XCTAssertNotNil(result.error)
        XCTAssertTrue(capture.text.contains("-1.d.ip.net.coffee:443 "))
        XCTAssertTrue(capture.text.contains("-2.d.ip.net.coffee:443 "))
        XCTAssertTrue(capture.text.contains("CONNECT ip.net.coffee:443 "))
    }

    func testGRPCListenerReceivesBothConnectRequestsAndFailuresStayLocal() async throws {
        let received = expectation(description: "Local proxy received CONNECT")
        let capture = HTTPRequestCapture(received)
        let (listener, url, connections) = try await server(body: Data(), status: 403, capture: capture)
        defer { listener.cancel() }
        var settings = MoriSettings()
        settings.grpcProbePort = String(try XCTUnwrap(url.port))
        let endpoint = try XCTUnwrap(settings.grpcProbeEndpoint)
        let result = await EgressConsistencyInspector(transport: .systemHTTPS(endpoint))
            .inspectConsistency(includeDomesticReference: false)
        await fulfillment(of: [received], timeout: 3)
        XCTAssertEqual(connections.value, 2)
        XCTAssertTrue(capture.text.contains("CONNECT claude.ai:443 "))
        XCTAssertTrue(capture.text.contains("CONNECT 1.1.1.1:443 "))
        XCTAssertNil(result.claude.value)
        XCTAssertNil(result.cloudflare.value)
        XCTAssertNil(result.domesticIP)
    }

    func testCustomHeadersAreSentViaStdinConfigWithoutAppearingInProcessArguments() async throws {
        let received = expectation(description: "Custom header received")
        let capture = HTTPRequestCapture(received)
        let (listener, base, _) = try await server(body: Data(), stall: true, capture: capture)
        defer { listener.cancel() }
        let secret = "sk-test-super-secret-key-999"
        let request = Task {
            try? await ProbeHTTP.request(base, transport: transport, timeout: 5,
                                         maximumBytes: 1024, headers: ["X-API-Key": secret])
        }
        defer { request.cancel() }
        await fulfillment(of: [received], timeout: 3)
        XCTAssertTrue(capture.text.contains("X-API-Key: \(secret)\r\n"))
        let children = (ProcessInspector.snapshot() ?? []).filter { identity in
            guard URL(fileURLWithPath: identity.executable).lastPathComponent == "curl" else { return false }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            return proc_pidinfo(identity.pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_ppid == UInt32(getpid())
        }
        for child in children {
            let args = ProcessInspector.arguments(pid: child.pid)
            XCTAssertFalse(args.joined(separator: " ").contains(secret))
        }
        request.cancel()
        _ = await request.value
    }

    func testCacheableResponseIsRequestedAgainWithoutReusingCookies() async throws {
        let received = expectation(description: "Proxy received request headers")
        let capture = HTTPRequestCapture(received)
        let (proxy, proxyURL, proxyConnections) = try await server(body: Data("proxy".utf8),
            extraHeaders: "Set-Cookie: test=value; Path=/\r\n", cacheControl: "public, max-age=3600", capture: capture)
        defer { proxy.cancel() }
        let (origin, url, directConnections) = try await server(body: Data("origin".utf8))
        defer { origin.cancel() }
        let port = try XCTUnwrap(proxyURL.port)
        let endpoint = try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: port))

        for _ in 0..<2 {
            let response = try await ProbeHTTP.request(url, transport: .systemHTTPS(endpoint), timeout: 2, maximumBytes: 1024)
            XCTAssertEqual(response.data, Data("proxy".utf8))
        }
        await fulfillment(of: [received], timeout: 3)
        XCTAssertEqual(proxyConnections.value, 2)
        XCTAssertEqual(directConnections.value, 0)
        XCTAssertFalse(capture.text.lowercased().contains("\r\ncookie:"))
    }

    func testNoRedirectModeReturnsOriginalResponse() async throws {
        let (target, targetURL, targetConnections) = try await server(body: Data("target".utf8))
        defer { target.cancel() }
        let (listener, url, _) = try await server(body: Data(), status: 302, extraHeaders: "Location: \(targetURL.absoluteString)\r\n")
        defer { listener.cancel() }
        let response = try await ProbeHTTP.request(url, transport: transport, timeout: 2, maximumBytes: 1024, followsRedirects: false)
        XCTAssertEqual(response.status, 302)
        XCTAssertEqual(response.url, url)
        XCTAssertEqual(targetConnections.value, 0)
    }

    func testOversizedResponseIsStoppedWithinDeadline() async throws {
        let (listener, url, _) = try await server(body: Data(repeating: 65, count: 100_000))
        defer { listener.cancel() }
        let started = Date()
        do {
            _ = try await ProbeHTTP.request(url, transport: transport, timeout: 2, maximumBytes: 1024)
            XCTFail("Oversized body must fail")
        } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testCancelledProbeReleasesWorkerAndLaterProbeStillWorks() async throws {
        let connected = expectation(description: "Stalled probe connected")
        let (listener, url, _) = try await server(body: Data(), stall: true, connected: connected)
        defer { listener.cancel() }
        let stalled = Task { () -> Bool in
            do { _ = try await ProbeHTTP.request(url, transport: transport, timeout: 5, maximumBytes: 1024); return false }
            catch { return error is CancellationError }
        }
        await fulfillment(of: [connected], timeout: 3)
        let started = Date()
        stalled.cancel()
        let cancelled = await stalled.value
        XCTAssertTrue(cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        let (healthy, healthyURL, _) = try await server(body: Data("OK".utf8))
        defer { healthy.cancel() }
        let response = try await ProbeHTTP.request(healthyURL, transport: transport, timeout: 2, maximumBytes: 1024)
        XCTAssertEqual(response.data, Data("OK".utf8))
    }

    func testPendingHTTPDoesNotStarveLocalInspectionExecutor() async throws {
        let connected = expectation(description: "Concurrent probes connected")
        connected.expectedFulfillmentCount = 12
        let (listener, url, _) = try await server(body: Data(), stall: true, connected: connected)
        defer { listener.cancel() }
        let requests = (0..<12).map { _ in Task { try? await ProbeHTTP.request(url, transport: transport, timeout: 5, maximumBytes: 1024) } }
        await fulfillment(of: [connected], timeout: 3)
        let started = Date()
        let result = await Task.detached { Command.run("/usr/bin/true", []) }.value
        XCTAssertEqual(result.status, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        requests.forEach { $0.cancel() }
        for request in requests { _ = await request.value }
    }

    func testPlainHTTPOutsideLoopbackIsRejected() async {
        do {
            _ = try await ProbeHTTP.request(URL(string: "http://example.com/")!, transport: transport, timeout: 2, maximumBytes: 1024)
            XCTFail("Public HTTP must not be contacted")
        } catch { XCTAssertEqual((error as? URLError)?.code, .badURL) }
    }
}
