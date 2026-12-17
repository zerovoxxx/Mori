<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  <a href="#quick-start">Quick Start</a> ·
  <a href="#unified-environment-audit-22-checks">22 Checks</a> ·
  <a href="#protection-lifecycle--fault-rules">Lifecycle</a> ·
  <a href="#read-only-cli-diagnostics--testing">CLI &amp; Tests</a> ·
  <a href="#acknowledgments">Acknowledgments</a>
</p>

<p align="center">
  <img src="./assets/readme/hero-en.svg" width="100%" alt="Mori v1.0.0 — Client-independent macOS proxy guard for Claude showing the Apricot Watch emblem, 5-state menu bar postures, and 22-check unified gate matrix">
</p>

**Mori** is a native macOS Swift / SwiftUI desktop guard that verifies proxy routing, public exit regions, and leak exposure for **Claude Desktop** and **Claude Code**. It works with any proxy client without requiring root privileges or changing system network settings: blocking rules are verified before launch, monitored continuously while active, and enforced via process termination and persistent lockout on confirmed faults until manually recovered.

> The current GUI is in Simplified Chinese; this README documents the exact v1.0.0 behavior and maps key interface labels.

## Why Mori

- **Client-independent detection**: Inspects macOS static HTTPS proxy settings and actual tunnel routes (`utun` / `tun` / `ppp` / `ipsec` / `wg`) directly—no proxy-client process inspection, config files, subscription URLs, or external-controller APIs required.
- **Unified blocking policy & F1–F4 frequency tiers**: Consolidates 22 checks across 6 domains into binary **Block / Warn** policies (7 fixed blocking + 15 configurable; defaults to 12 blocking / 10 warn-only). Warn-only checks incur zero background overhead, while blocking rules govern both pre-launch admission and runtime enforcement.
- **Kernel-verified process identity**. Mori uses `proc_pidpath` and `KERN_PROCARGS2` to identify Claude Desktop and Claude Code and avoid stopping unrelated Node or Bun processes. If Mori cannot verify the exit, it retries immediately. Two consecutive failures stop Claude and lock protection.
- **Native, lightweight, zero third-party dependencies**: Pure Swift 5.9 + SwiftUI with a 5-state Apricot Watch menu bar indicator after closing the window. Installs no root daemon and never reads Claude passwords, cookies, or Keychain items.

## Quick Start

Requires **macOS 13+**, **Swift 5.9+** toolchain, **Python 3**, and a network tool providing a system tunnel or static macOS HTTPS proxy (zero external package dependencies).

### 1. Build and launch

```sh
bash scripts/build-app.sh
open "dist/Mori.app"
```

- Builds Apple Silicon (`arm64`) by default; pass `x86_64` for Intel or `universal` for a universal bundle.
- For development runs, use `swift run Mori`. To generate DMG, PKG, and SHA-256 checksum artifacts in `dist/`, run `bash scripts/build-installer.sh arm64` (locally ad-hoc signed, not notarized).

### 2. First-run workflow

1. **Starts in observation mode**: Mori monitors the environment without terminating any Claude process until you explicitly enable protection.
2. **Confirm target region**: Open **Rules (检测规则)** to set your target country code and optional pinned exit IP (**Fill Current IP** populates the draft only—automatic checks never overwrite saved targets).
3. **Enable protection & launch**: Return to **Overview (保护概览)**, enable protection, and launch Claude Desktop or Claude Code through Mori.

### 3. Managed Claude Code launch from Terminal

In static system proxy mode, launch Claude Code through Mori so proxy environment variables are aligned and stale overrides are cleared. From any project directory, run:

```sh
"/your/path/Mori.app/Contents/MacOS/Mori" --session-cli
```

Closing the main window keeps Mori guarding from the menu bar. **Quitting Mori stops monitoring and enforcement**; reopening returns to observation mode while preserving any active lockout.

### 4. Observe a gRPC node through a dedicated local port (optional)

If your proxy client already provides a dedicated HTTP or mixed listener for a gRPC node, open **Rules → Independent exit checks (独立出口检测)**, turn on **通过 gRPC 节点观察出口**, enter the local port and save. The switch defaults to off. Mori connects to `127.0.0.1` and needs no node credentials. Use a different port from the active system proxy. Leave the remote server port in the proxy client.

For example, a [Mihomo listener](https://wiki.metacubex.one/en/config/inbound/listeners/) can use `type: http`, `listen: 127.0.0.1`, a free `port` and a `proxy` pinned to a specific node. The client and server must already support the same [gRPC transport](https://wiki.metacubex.one/en/config/proxies/transport/#grpc-opts). Mori leaves the client configuration and global node selection untouched.

- **Observation mode** sends the two scheduled checks to `1.1.1.1` and `claude.ai` through the dedicated listener every 10 seconds. Overview shows the observation time and region or an error. A silent failure of the actual path may go unnoticed in this mode. Independent results never populate the gate, exit history or IP baseline.
- **Protection, managed launches, recovery and environment audits** always check the actual proxy or tunnel. With protection enabled, both sites are still checked every 10 seconds. One failed round triggers an immediate retry and two consecutive failed rounds trigger the emergency stop. The switch does not reduce connections while protection is enabled.
- **Compare exits (对照出口)** sends two additional checks on each path. A match requires four fresh results with the same IP and region. It cannot establish node identity, gRPC usage or connection reuse.

## Unified Environment Audit (22 Checks)

<p align="center">
  <img src="./assets/readme/gate-architecture-en.svg" width="100%" alt="Mori unified blocking policy and F1–F4 frequency tiers diagram: 7 fixed blocking, 5 default blocking, and 10 default warn-only checks mapped to failure, unknown, and warn outcomes">
</p>

- **Dual-target exit & restricted-region defense**: Verifies both `Cloudflare` and `Claude` egress over the active transport, hard-blocking 10 restricted regions (`CN / HK / MO / RU / KP / IR / SY / CU / BY / VE`) plus an embedded offline APNIC mainland China IPv4 CIDR table.
- **Per-NIC physical DNS leak auditing**: Combines static `networksetup` configuration, live scoped `scutil --dns` resolvers, and the offline CN CIDR table across every physical adapter (excluding bridges and Bluetooth). Active adapters using mainland CN DNS, private router DNS, public IPv6 DNS, or unverified automatic DNS fail cleanly.
- **Pluggable IP intelligence with isolated secrets**: Defaults to Net.Coffee (`ip.net.coffee`), and can switch in **Rules (检测规则)** to a custom HTTPS endpoint, a local offline read-only `IP2PROXY.BIN` database (PX1–PX12, zero outbound I/O), or disabled.
- With only an HTTPS proxy, Mori **checks UDP on request**. Full checks retain the manual result for the current session. After a connection change, a new exit IP or a system wake, Mori shows the previous result for reference only. Warn-only F4 rules never run on patrol or block launches. With a confirmed tunnel, UDP runs during full checks and, when set to Block, during patrols. Promoting heavy or dynamic-IP F4 rules to **Block** prompts for confirmation.

<details>
<summary>Expand full 22-check matrix (6 domains × F1–F4 frequency tiers)</summary>

| Frequency Tier | Default Policy | Domain | Check ID | Check | Confirmed `fail` Condition (blocks launch & stops Claude when set to Block) |
| --- | --- | --- | --- | --- | --- |
| **F1 · Every 2s** | Fixed Block | Network & Proxy | `net.transport` | Proxy / tunnel connection | Proxy refuses connection, direct route, or invalid proxy setup |
| **F1 · Every 2s** | Fixed Block | Network & Proxy | `net.path_stability` | Path stability | Proxy host/port changed or switched between proxy and tunnel |
| **F1 · Every 2s** | Fixed Block | App & Gate State | `gate.process_integrity` | Process identification | Never blind-kills; `unknown` holds new launch and manual unlock |
| **F1 · Real-time** | Fixed Block | App & Gate State | `gate.state_permit` | Protection state | State persistence failure or config fingerprint drift (lock/repair blocks launch) |
| **F2 · Every 10s** | Fixed Block | Egress & Reachability | `egress.country` | Exit country match | Cloudflare or Claude egress country differs from target |
| **F2 · Every 10s** | Fixed Block | Egress & Reachability | `egress.restricted` | Restricted region | Either exit hits 10 restricted regions or offline CN IPv4 CIDR table |
| **F2 · Every 10s** | Fixed Block | Egress & Reachability | `egress.ip_pin` | Pinned exit IP | Pinned IP enabled and either observed exit IP mismatches |
| **F3 · Every 60s** | Default Block | Leak Protection | `leak.ipv6` | IPv6 leak | Active physical NIC has IPv6 enabled or non-tunnel public IPv6 routing |
| **F3 · Every 60s** | Default Block | Leak Protection | `leak.nic_dns` | Per-NIC DNS | Active NIC uses CN, private router, public IPv6, or unverified auto DNS |
| **F3 · Every 60s** | Default Block | Locale & Device | `fp.timezone` | System & browser timezone | System or browser uses mainland China timezone, or they disagree |
| **F3 · Every 60s** | Default Block | Locale & Device | `fp.locale_lang` | System & app locale | System or Claude prefers Simplified Chinese, or locale diverges from target |
| **F3 · 60s / Pre-CLI** | Default Block | App & Gate State | `gate.cli_env` | Claude Code environment | Multiple CLI installations or any of 7 auth/proxy override env keys present |
| **F4 · With Exit** | Default Warn | Egress & Reachability | `egress.consistency` | Multi-target IP consistency | Cloudflare and Claude report different public exit IPs |
| **F4 · On IP Change** | Default Warn | Egress & Reachability | `egress.ip_churn` | Exit IP change | Observed exit IP diverges from confirmed baseline (refreshed on manual unlock) |
| **F4 · TTL 3m** | Default Warn | Egress & Reachability | `egress.ecosystem` | Claude reachability | Core endpoints unreachable (1 failure blocks launch; 2 consecutive stop runtime) |
| **F4 · TTL 10m** | Default Warn | IP Quality & Risk | `ip.trust_score` | IP trust score | Net.Coffee `< 25`, custom/local score hits threshold, or restricted region |
| **F4 · TTL 10m** | Default Warn | IP Quality & Risk | `ip.risk_flags` | IP risk flags | Any VPN, proxy, Tor, crawler, abuser, or blocklist flag reported |
| **F4 · TTL 10m** | Default Warn | IP Quality & Risk | `ip.network_type` | IP network type | Datacenter IP warns only; unreadable network type holds launch/unlock |
| **F4 · TTL 10m** | Default Warn | Leak Protection | `leak.dns` | Authoritative DNS leak | A mainland Chinese DNS resolver is detected while Claude exits outside mainland China. Mori checks addresses in [Net.Coffee](https://ip.net.coffee/claude/) order and lists unresolved addresses with reasons. |
| **F4 · TUN 10m / HTTPS only manual** | Default Warn | Leak Protection | `leak.webrtc_udp` | UDP leak (STUN) | 4-server RFC 5389 STUN exposes restricted IP or IP differing from Claude exit |
| **F4 · TTL 30m** | Default Warn | Locale & Device | `fp.host_device` | Host device environment | VM flag, virtual GPU, or common Chinese office fonts detected |
| **F4 · TTL 30m** | Default Warn | Locale & Device | `fp.browser_render` | Browser environment | WebRTC-free `WKWebView` detects software renderer, canvas fault, or UA mismatch |

</details>

## Protection Lifecycle & Fault Rules

<p align="center">
  <img src="./assets/readme/protection-lifecycle-en.svg" width="100%" alt="Mori monitors the exit, stops Claude after two consecutive exit failures or a confirmed violation, and requires manual recovery">
</p>

| Condition | Running Claude (Protection Active) | Managed Launch / Manual Unlock |
| --- | --- | --- |
| All blocking checks pass | Keep running | Allowed (active lock still requires manual unlock) |
| Warn-only findings (e.g., datacenter IP, non-blocking F4 alerts) | Keep running and surface warning | Allowed |
| Any blocking check confirms `fail` (e.g., restricted exit, country drift, proxy down, strict NIC DNS fault) | Terminate (`TERM → KILL`) and lock persistently | Blocked |
| System proxy endpoint changes or proxy/tunnel mode switches while active | Terminate and lock persistently to avoid stale routes | Blocked |
| First failed exit check, including timeouts at all sources | Keep running and retry immediately | Held |
| Two consecutive failed exit checks | **Stop and lock immediately on the second failure** | Blocked |
| Other unknown results, such as unreadable routes or process state | Keep running and retry | Held |

An exit check counts as one failure only if Claude and both Cloudflare sources fail to return a valid exit. On retry, Mori checks all three in parallel and skips the usual 10-second interval. A valid result from any source resets the count. Confirmed country or IP violations still trigger an immediate stop. Once locked, protection requires manual verification to unlock.

The main window organizes everything into 5 sidebar views: **Overview (保护概览)**, **Environment Audit (环境检测)**, **Rules (检测规则)**, **Protection Tests (保护测试)** (6 isolated safe simulations + explicitly confirmed real emergency-stop test), and **Activity (事件记录)**.

## Read-Only CLI Diagnostics & Testing

`mori-diagnostics` is strictly read-only: it never launches or terminates Claude, never modifies proxies, DNS, or protection state, and sends zero network requests unless a network flag is passed.

```sh
# Run all 22 environment checks including per-NIC physical DNS details
swift run mori-diagnostics --audit
swift run mori-diagnostics --audit --json

# Optional: include public exit IPs (API keys and tokens remain scrubbed)
swift run mori-diagnostics --audit --show-ip
swift run mori-diagnostics --network

# Inspect discovered Claude installations and matched running PIDs
swift run mori-diagnostics --list-installations
swift run mori-diagnostics --list-processes
```

`--audit` exit codes: `0` = all blocking checks passed, `1` = blocking `fail`, `2` = blocking `unknown`. Lightweight WebKit render fingerprinting requires the GUI app.

### Automated test suite & release checks

```sh
swift test --disable-sandbox
bash scripts/verify-discovery.sh
bash scripts/verify-protection.sh
bash scripts/verify-resources.sh 1000
python3 scripts/verify-release.py "dist/Mori.app"
```

Additional acceptance procedures are documented in [docs/testing.md](docs/testing.md) (in Chinese).

## Limitations & Security Boundaries

- **Process-level emergency stop, not a firewall**: A detection window exists between a fault and process termination (~2s local, ~10s exit, plus scheduling and timeouts). Protection is inactive when Mori is quit, killed, or while macOS sleeps.
- **Exposure during retries**. Claude keeps running until the retry completes, so direct traffic is still possible during a fault. IP pinning and auditing do not replace full network or container isolation.
- **Honest fail-closed semantics**: Empty authoritative DNS results, zero STUN responses, or missing reputation fields evaluate to `warn` or `unknown`—never `pass`.
- **No system mutation or credential access**: Mori never modifies system proxy, DNS, IPv6, or timezone settings, does not implement multi-account switching or root daemons, and never reads Claude passwords, cookies, or Keychain items.
- **Isolated state & redacted exports**: State and event logs live under `~/Library/Application Support/Mori/` (dir `0700`, files `0600`). Custom HTTPS endpoints require `https://`; optional API keys are stored separately in `audit-secrets.json` bound to the exact URL, sent solely via `/usr/bin/curl` stdin headers with redirects disabled, and all diagnostic exports automatically scrub public IPs, bearer tokens, and secrets.

<details>
<summary>Expand: Network routing, process discovery, release build protection &amp; project structure</summary>

### Network routing & process discovery

- Mori **checks both the proxy and the tunnel**. It verifies TCP reachability for a static macOS HTTPS proxy and routes exit probes explicitly through that proxy without falling back to a direct connection. Mori also checks whether routes to both `1.1.1.1` and `8.8.8.8` traverse active tunnel interfaces. When both paths are present, Mori shows HTTPS and TUN together, keeps Claude on the HTTPS proxy and uses tunnel detection for UDP. These two routes cannot guarantee that all UDP destinations use the tunnel. Native macOS proxy APIs validate all 8 core Claude and probe hosts. Unrelated domain and local private exceptions do not block inspection, while protected-target bypasses, `0.0.0.0/0`, `::/0`, `198.18.0.0/15`, and public CIDR exceptions remain conservatively blocked. PAC, SOCKS-only, HTTP-only, and conflicting per-interface setups remain `unknown`.
- **Application discovery**: Discovers Claude Desktop via bundle ID, Launch Services, and running bundle metadata; discovers Claude Code across `PATH`, native versioned directories, Homebrew, npm (`package.json` `bin.claude`), and nvm / asdf / mise / fnm / Volta, with optional manual path overrides in **Rules (检测规则)**. Managed CLI sessions request a live launch permit over a private local socket; emergency termination re-verifies kernel executable paths before signaling.

### Release build protection & migration

- `scripts/build-app.sh` compiles from an isolated copy in `.build/` with reversible obfuscation for selected internal types and purpose-revealing literals (keeping persisted keys, `CodingKeys`, and enum raw values intact), strips debug/local symbols, maps build paths, and signs with Hardened Runtime. HTTP probes pass `/usr/bin/curl` options through a bounded stdin pipe so command arguments do not expose URLs, proxies, or User-Agent strings. Mappings stay in `.build/release-metadata/` and are never shipped. This is lightweight static obfuscation, not an encrypted runtime packer.
- On the first write, if `~/Library/Application Support/Mori/` does not exist yet while legacy `AgentAccountGuardian/` is present, Mori migrates settings, lockouts, events, and exit history (`coffee-history.json` is read compatibly while new records write to `exit-history.json`). Read-only diagnostics never migrate data.

### Project structure

```text
Sources/MoriCore/          Network/exit/leak probes, process identity, unified gate policy & storage
Sources/MoriApp/           SwiftUI window, 5-state menu bar, background loops & managed launches
Sources/MoriDiagnostics/   Read-only diagnostic CLI (mori-diagnostics)
Tests/MoriCoreTests/       Gate policy, migration, isolation & safe process termination tests
Tests/MoriAppTests/        UI presentation, lifecycle & NSWindow verification tests
scripts/                   Release packaging, obfuscation, verification & icon scripts
packaging/                 macOS Info.plist and installer metadata
assets/                    App icon and pure SVG README visual modules
docs/                      Specs, testing procedures & design notes
```

</details>

## Acknowledgments

Mori's architecture and environment audit rules draw inspiration from the following open-source projects and network diagnostics services:

- **[YOURSJEYO/claude-switcher](https://github.com/YOURSJEYO/claude-switcher)** — Inspired the pre-launch gate and runtime emergency-stop approach, native 4-server RFC 5389 UDP STUN probing, active physical NIC IPv6 scanning, 48-hour exit IP churn tracking, host device/font & Claude Code auth-override environment checks, custom HTTPS reputation headers, and redacted diagnostic exports.
- **[Lee-xeo/Claude-Cage](https://github.com/Lee-xeo/Claude-Cage)** — Inspired SHA-256 config-fingerprint drift binding, staggered multi-source egress probing and multi-target consistency checks, embedded offline APNIC mainland China IPv4 CIDR blocking, honest fail-closed verdicts, UA / Client Hints / WebGL / Canvas rendering validation, and read-only local `IP2PROXY.BIN` parsing.
- **[Net.Coffee](https://ip.net.coffee/claude/)** — Default IP trust-score and risk-flag service, 10-country restricted region reference list, and random-subdomain authoritative DNS leak probe reference.
- **[IP2Location / IP2Proxy LITE](https://lite.ip2location.com/)** — Optional offline proxy database format (`IP2PROXY.BIN` PX1–PX12) for zero-network local lookups.

> Mori is an independent native macOS Swift / SwiftUI implementation, not a port or fork of the projects above. Local environment checks and process enforcement do not alter server-side risk decisions and do not guarantee that an account will remain unrestricted.
