import Foundation
@testable import MoriCore

enum VPNPageFixtures {
    static let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 7892)!
    static let gui = VPNPageInstance(pid: 41, started: 100, path: "/Applications/Nolock.app/Contents/MacOS/Nolock", client: .noLock, role: .gui)
    static let core = VPNPageInstance(pid: 42, started: 101, path: "/Applications/Nolock.app/Contents/MacOS/NolockCore", client: .noLock, role: .core)
    static let akGUI = VPNPageInstance(pid: 51, started: 200, path: "/Applications/AKClash.app/Contents/MacOS/clash-verge", client: .akClash, role: .gui)
    // Service core: no GUI or parent relationship is required.
    static let akCore = VPNPageInstance(pid: 52, started: 201, path: "/Applications/AKClash.app/Contents/MacOS/verge-mihomo", client: .akClash, role: .core)
    static var local: NoLockSnapshot {
        var value = NoLockSnapshot()
        let cf = ["https://1.1.1.1/dns-query#RULES", "https://1.0.0.1/dns-query#RULES"]
        let bootstrap = ["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"]
        value.configuration = ["overrideDns": true, "networkProps": ["systemProxy": true],
            "patchClashConfig": ["mixed-port": 7892, "tun": ["enable": true], "dns": [
                "enable": true, "enhanced-mode": "redir-host", "nameserver": cf, "respect-rules": true,
                "default-nameserver": bootstrap, "proxy-server-nameserver": bootstrap,
                "nameserver-policy": ["geosite:cn": cf[0]], "direct-nameserver": [String](), "fallback": [String]()]]]
        value.services = [NoLockNetworkService(name: "Wi-Fi", device: "en0", disabled: false)]
        value.serviceDNS = ["Wi-Fi": ["1.1.1.1", "1.0.0.1"]]
        value.proxy = .https(endpoint)
        value.endpointReachability = .reachable
        value.interfaces = ["en0", "utun4"]
        value.routes = ["utun4", "utun4"]
        value.coreRunning = true
        return value
    }
    static var identity: VPNPageIdentity {
        VPNPageIdentity(instances: [gui, core], owners: [core], ownershipKnown: true, tunnelListeners: [core.pid: ["utun4"]])
    }
    static var ak: VPNPageIdentity {
        VPNPageIdentity(instances: [akCore], owners: [akCore], ownershipKnown: true, tunnelListeners: [akCore.pid: ["utun4"]])
    }
    static var clean: VPNPageSample {
        var local = local
        local.coreRunning = false
        local.proxy = ProxyConfiguration.none
        local.endpointReachability = .refused
        local.routes = ["en0", "en0"]
        local.interfaces = ["en0"]
        return VPNPageSample(local: local, identity: VPNPageIdentity(ownershipKnown: true))
    }
    static let success = [NoLockCheck(id: "network-chatgpt", title: "ChatGPT 连通性", level: .pass, summary: "HTTPS 请求成功")]
    static var activeReport: VPNPageReport { VPNPageInspector.evaluate(local: local, identity: identity, network: success) }
}
