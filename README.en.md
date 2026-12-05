# Mori

[简体中文](README.md) · [English](README.en.md)

<img src="assets/icon.png" width="128" alt="Mori Apricot Watch icon">

A native macOS desktop app that checks the proxy environment used by Claude without depending on a particular proxy client. It provides launch checks, continuous monitoring, process termination on confirmed faults, persistent lockout, and manual recovery.

## Features

- Native SwiftUI window and menu bar. The menu bar icon's center dot shows the current protection status.
- Automatic detection of static system HTTPS proxies and actual tunnel routes.
- Separate network and process-inspection status and event entries. Unavailable process inspection does not overwrite network results, but still blocks managed launching and recovery.
- Exit-country validation (hard-blocking 10 restricted regions `CN/HK/MO/RU/KP/IR/SY/CU/BY/VE` plus an embedded offline APNIC mainland China IPv4 CIDR table) and optional manually pinned exit IP.
- Protected launching and monitoring for Claude Desktop and Claude Code.
- Confirmed faults terminate selected processes and lock protection until manual recovery.
- Network timeouts leave existing Claude processes running while blocking new managed launches.
- Unified 2×2 global environment gate and fingerprint audit engine (L1 real-time guard + L2 launch/recovery gate across 6 active domains and 22 checks: 8 non-overridable Hard checks + 14 Configurable `block / warn / skip` checks).
- Five sidebar tabs (Overview, Environment Gate Audit, Exit & Rules, Protection Tests, Activity). The second tab, **Environment Gate Audit (环境门禁检测)**, displays all 22 checks with inline policy switching, per-NIC physical DNS leak auditing (`networksetup` static + `scutil --dns` scoped live), Cloudflare vs. Claude multi-target consistency, IP intelligence (Net.Coffee / custom HTTPS / local `IP2PROXY.BIN`), 4-server RFC 5389 UDP STUN, authoritative DNS leak probing, host & WebRTC-free lightweight WebKit render fingerprinting, exit history, redacted JSON export, and an "Open Site" link.
- Overview shows a gate health summary and uses green for healthy results, red for confirmed faults, and orange for unavailable results, while retaining status-icon colors.
- Six isolated fault simulations (including restricted regions and L2 configurable blocking), an explicitly confirmed real emergency-stop test, a read-only diagnostic CLI, and local event history.

The current interface is in Simplified Chinese. This English README documents the same behavior.

## Build and run

Requires macOS 13 or later, Swift 5.9 or later, Python 3, and a network tool providing a system tunnel or a static macOS HTTPS proxy. There are no third-party package dependencies. From the project root:

```sh
bash scripts/build-app.sh
open "dist/Mori.app"
```

For development, use `swift run Mori`. The packaged app enables Hardened Runtime, is ad-hoc signed locally, and is not notarized. The packaging script defaults to Apple Silicon (arm64) only. Use `bash scripts/build-app.sh x86_64` for Intel or `bash scripts/build-app.sh universal` for a universal application.

The app starts in **observation mode**: it checks the environment without terminating Claude. In **Exit & Rules (出口与规则)**, confirm the target country code and optional pinned IP, save your settings, then enable protection from **Overview (保护概览)**.

**Check Now (立即检查)** on Overview refreshes the live L1 environment; **Full Audit (立即全检)** on Environment Gate Audit runs all 22 L2 gate probes. The six simulations on the test page do not change live protection state.

Closing the window leaves the menu bar app running. Quitting stops monitoring and process enforcement. Reopening returns to observation mode while retaining any existing lockout. This version does not install a system daemon or enable launch at login.

## Naming and release protection

The app, executable and release artifacts use **Mori**, with bundle ID `dev.local.mori`; the diagnostic command is `mori-diagnostics`. Existing inspection, matching, launch checks, polling intervals and emergency-stop policy retain their behavior.

`scripts/build-app.sh` creates a separate source copy inside `.build/`, rewrites selected locally declared type names, and stores selected purpose-revealing string fragments in reversibly encoded form. Development sources stay readable. Property names, `CodingKeys`, enum raw values and multiline literal bodies remain intact; interpolation expressions and restored string values are preserved. The build strips debug/local symbols, maps build paths, preserves required runtime metadata, enables Hardened Runtime, signs the result, and checks the shipped identity and selected static markers. The mapping stays in `.build/release-metadata/` and is not shipped.

Curl receives the same options through a bounded stdin pipe instead of exposing URLs, proxy endpoints and the User-Agent in its argument list. HTTP behavior and the on-wire User-Agent remain compatible. This is lightweight obfuscation, not an encrypted executable loader: memory, visible UI, readable logs, remaining metadata and source code can still reveal purpose. Ordinary `swift run` / `swift build` are development workflows; use the packaging script for protected releases.

Quit the previous app before upgrading. On the first write, Mori moves the complete legacy `~/Library/Application Support/AgentAccountGuardian/` directory to `~/Library/Application Support/Mori/` if the new directory does not exist, preserving settings, locks, events, and legacy exit history (reading legacy `coffee-history.json` while saving new entries to `exit-history.json`). Read-only diagnostics can read legacy data without migrating it. Existing Mori state wins and is not overwritten; an incomplete destination with legacy state remaining blocks migration and writes. Existing generated launch scripts are retained; launching from Mori creates `Mori Session.command`.

The managed CLI flag is now `--session-cli`; `--guarded-cli` remains accepted. `swift run AccountGuardian` and `swift run guardian-diagnostics` remain development-only compatibility products, outside the distributed app. Update paths that refer to the old app.

## Installer packages

Run the following command to build release DMG and PKG packages and SHA-256 checksums:

    bash scripts/build-installer.sh arm64

Artifacts are written to dist/ with the version and architecture in their filenames. The DMG provides drag-to-Applications installation; the PKG targets /Applications. The script also accepts x86_64 and universal. Local builds use ad-hoc app signing, an unsigned PKG, and no Apple notarization.

## Protection rules

| Condition | Existing Claude processes | Managed launch / manual unlock |
| --- | --- | --- |
| Local proxy and exit checks pass | Keep running | Allowed; an existing lock still requires manual recovery |
| IP changes within the target country, without IP pinning | Warn and keep running | Allowed |
| Exit country does not match | Terminate and lock | Blocked |
| Exit hits 10 restricted countries or offline CN IPv4 table | Terminate and lock | Blocked |
| IP pinning is enabled and the address does not match | Terminate and lock | Blocked |
| System HTTPS proxy port explicitly refuses connections | Terminate and lock | Blocked |
| No system HTTPS proxy and complete probe routes include a non-tunnel path | Terminate and lock | Blocked |
| System proxy endpoint or proxy/tunnel mode changes during protection | Terminate and lock to avoid retaining the old proxy | Blocked |
| L2 Hard check (multi-target consistency) or `block`-mode Configurable check fails/unknown | Keep running (never trips L1) | Blocked |
| Network unavailable, exit lookup timeout, or unusable response | Keep running, show unknown, retry | Blocked |
| Process, route, or configuration inspection is unavailable | Keep running, show unknown, retry | Blocked |

IP pinning is an additional restriction; it does not override the target country. **Use Current Exit (使用当前出口)** fills the draft setting, which must then be saved. Automatic checks never change the configured country or pinned IP.

Local checks run approximately every 2 seconds. Exit checks repeat approximately 10 seconds after the previous request finishes; requests have a timeout of approximately 10 seconds. Command execution and system scheduling add latency. Network and local monitoring run independently so a slow exit lookup does not block local checks.

A lock remains until the user requests recovery and fresh checks pass. Changing settings, pausing protection, or reopening the app does not clear it.

## Client-independent network detection

- The network checks used by protection rely on macOS proxy settings and routes. They require no proxy-client process information, installation paths, configuration files, subscriptions or external controller.
- Prefers a static macOS HTTPS proxy, checks its TCP endpoint, and explicitly routes the exit probe through that same proxy. Proxy rejection does not fall back to a direct request.
- With no system proxy, verifies that routes to both `1.1.1.1` and `8.8.8.8` use existing `utun`, `tun`, `ppp`, `ipsec`, or `wg` interfaces. An unrelated virtual interface alone does not pass.
- PAC/autodiscovery, SOCKS-only, HTTP-only, conflicting per-interface settings, and ambiguous bypass rules remain unknown. The native macOS proxy API confirms routing across 8 protected Claude and probe hosts. Unrelated domain/wildcard exceptions (such as `*zhihu.com`, `10.*`) and safe local/private exceptions do not block inspection. Protected-target bypasses, `0.0.0.0/0`, `::/0`, `198.18.0.0/15`, and public IP/CIDR exceptions remain conservatively blocked. Compatibility depends on network mode, not client branding.
- Missing routes, interface transitions, and proxy timeouts wait for retry. Confirmed non-tunnel routes or connection refusal trigger a local fault.
- Runs controlled multi-source exit trace lookups (`cloudflare.com` / `1.1.1.1` / `claude.ai` and fallback sources) over the selected transport. Path changes invalidate previous exit observations and L2 caches.
- In system proxy mode, launch Claude Code through this app: the launcher sets proxy environment variables and clears stale proxy/bypass variables. Externally launched CLIs may ignore system settings. Desktop applications must themselves follow the system proxy; custom application proxies and routing rules need separate validation.

HTTP probes use macOS's built-in `/usr/bin/curl` with a fresh connection for every request, bounded output, timeouts, and cancellation. They ignore user curl configuration files, send no cookies or account credentials, and never fall back to a direct connection after proxy rejection.

## Protected applications and launching

Process identity prefers the executable path returned by `proc_pidpath`, falling back to the kernel-provided executable path in `KERN_PROCARGS2` when necessary. Mutable `argv[0]` and `ps` display names never authorize termination. Matching is limited to dynamically discovered Claude Desktop applications and Claude Code installations for the current user. Unrelated Node/Bun processes are not candidates based on their names alone; npm launches must match the actual Claude Code script. Exited or zombie candidates do not block inspection.

Unresolved Claude candidates are reported separately and block new managed launches/recovery without discarding verified targets. A confirmed network fault still terminates verified Claude targets; unresolved identities are never killed by name alone.

Claude Desktop and Claude Code can be selected independently. Desktop discovery uses the product bundle ID, system application registration, and outer app metadata from running executables; directory and app name are not fixed. Monitoring and launching share the discovery result. CLI discovery checks the current PATH, common native/Homebrew/npm locations, and nvm/asdf/mise/fnm/Volta layouts, keeping multiple native versions observable. npm scripts are identified through the product package name and `bin.claude` declaration rather than a fixed `cli.js` filename; common Node options and scripts relative to the process working directory are supported.

For shell aliases, unresolved shims or other layouts, enter a trusted `.app`, native CLI or declared npm package entry point in **Exit & Rules → Installation Location**; absolute paths and `~/` are accepted, while empty fields use automatic discovery. Product IDs, package names, and bounded installer layouts remain matching conventions, not signature authentication. Shell shims are not themselves termination targets. macOS access restrictions and unknown runtime options can still cause misses; use `mori-diagnostics --list-installations --list-processes` to verify coverage.

Desktop launches use the system application API. Claude Code launches in Terminal and requests a live decision over a private local socket. The owner checks the proxy path, exit and process inventory and confirms the current settings and lock immediately before execution. Terminal uses the verified executable and script paths. Unresolved wrappers cannot receive a launch permit. Terminal determines the initial working directory. For a particular project, change directories in Terminal and run:

```sh
"/your/path/Mori.app/Contents/MacOS/Mori" --session-cli
```

While protection is enabled and locked, matching processes launched elsewhere are also terminated after detection. Direct launches bypass the pre-launch gate and the original CLI remains available. Emergency termination sends TERM first, then KILL to remaining processes whose identity still matches. Work in progress may be interrupted.

## Testing

Use `swift run mori-diagnostics --list-processes` to inspect matched PIDs and local executable paths. It does not terminate processes or print session arguments.

```sh
swift test --disable-sandbox
bash scripts/verify-discovery.sh
bash scripts/verify-protection.sh
bash scripts/verify-resources.sh 1000
swift run mori-diagnostics --list-installations
swift run mori-diagnostics --network
swift run mori-diagnostics --audit
swift run mori-diagnostics --audit --json
python3 scripts/verify-release.py "dist/Mori.app"
```

Tests cover the 2×2 unified gate rules, 10-country hard blocking and offline CN IPv4 CIDR table, multi-NIC physical DNS auditing, IP reputation providers and secret isolation, STUN/authoritative DNS leak checks, unknown network states, persistent locks, manual recovery, stale observations, process matching, identity revalidation, and real `NSWindow` + Vision OCR presentation tests. The automated termination test only terminates a disposable `/bin/sleep` child that the test itself created.

`verify-protection.sh` compiles and compares obfuscated vs. unobfuscated Unicode, escape, interpolation, multiline string, and Codable fixtures before running the full Release test suite against the obfuscated copy. Release verification checks Mori metadata, selected static markers, Hardened Runtime signing, and excluded development files.

Diagnostics do not launch or terminate Claude and do not write protection state. With no network-diagnostic flags, they send no network requests. `--network` runs controlled multi-source exit trace lookups; `--audit` runs the full L1+L2 unified environment gate audit (all 22 checks + per-NIC physical DNS details; exit code `0` = allow, `1` = blocking `fail`, `2` = blocking `unknown`; combine with `--json` for unified redacted JSON output). Public IPs remain hidden unless `--show-ip` is supplied (API keys and bearer tokens are always scrubbed).

The **Protection Tests (保护测试)** page offers:

1. **Safe simulation:** network timeout, country drift, pinned-IP mismatch, proxy exit, restricted region (CN/HK), and L2 configurable block. Uses the real L1/L2 policy and lock model with isolated state and no process termination. This does not replace testing actual network failures.
2. **Real emergency-stop test:** after protection is enabled, explicit confirmation terminates the selected real Claude processes and locks protection. Save your work first. Return to Overview to check and unlock afterward.

Additional acceptance steps and verification results are in [docs/testing.md](docs/testing.md) and [docs/verification.md](docs/verification.md), currently in Chinese.

## Unified environment gate audit (22 checks)

Mori uses a unified **2×2 global gate architecture**:

- **L1 Real-Time Guard (2s local / 10s exit):** 7 Hard checks enforcing live process termination and persistent lock on confirmed hazards (proxy/tunnel transport, path stability, target country, 10 restricted countries + offline CN IPv4, pinned IP, process integrity, state permit).
- **L2 Launch & Recovery Gate (6 active domains, 22 checks):** 1 L2 Hard check (Cloudflare vs. Claude multi-target egress consistency) plus 14 Configurable checks (`block / warn / skip`, switchable via presets or inline) covering ecosystem reachability, IP churn, IP trust score / risk flags / residential vs. datacenter type, active physical NIC IPv6, **multi-NIC physical DNS leak auditing (`networksetup` static + `scutil --dns` scoped live)**, authoritative DNS leak probing, 4-server RFC 5389 UDP STUN, timezone/locale/host device & WebRTC-free lightweight WebKit render fingerprinting, and CLI multi-install & 7 auth override env key checks.
- **Cold-start tiering & bound caching:** Cold start runs only L1 + zero-latency local checks without firing third-party probes. Entering the **Environment Gate Audit** tab or running a managed launch/recovery executes all 22 checks concurrently within an 18s budget. Caches are keyed by `(configFingerprint, transport, exitIP)` and invalidate immediately on policy, path, exit IP, or system wake changes. Skipped configurable checks perform zero probe invocations; Hard checks cannot be downgraded or skipped.
- **Anti-blind-send STUN & multi-NIC DNS:** In static system HTTPS proxy mode, STUN does not blind-send direct UDP packets by default (it reports a warning and provides an inline manual force-probe button). Physical DNS auditing inspects every active and standby `en*` physical service (including multiple services on the same port), with an optional strict mode that elevates private router DNS and public IPv6 DNS to failures.
- **CLI audit:** `swift run mori-diagnostics --audit` and `swift run mori-diagnostics --audit --json` provide read-only terminal access to all 22 checks and per-NIC DNS details (WebKit render fingerprinting requires the GUI app).

## Project structure

```text
Sources/MoriCore/          Inspection, process matching, policy, persistence
Sources/MoriApp/           SwiftUI interface, monitoring, protected launches
Sources/MoriDiagnostics/   Read-only diagnostic CLI
Tests/MoriCoreTests/       Policy and process termination tests
scripts/                      App packaging and icon rendering
packaging/                    macOS bundle metadata
assets/                       README icon
docs/                         Requirements, test procedures, verification notes
```

The source repository excludes `.build/`, `dist/`, personal protection settings, and runtime logs. Build the application locally using the commands above.

## Data and limitations

Settings and lock state are stored in `~/Library/Application Support/Mori/state.json`. Events are stored in `events.json` in the same directory, with up to 200 entries. The directory uses mode 0700 and files use 0600. Settings contain the expected IP and last observed IP; events do not record account credentials, subscription URLs, or complete process arguments. The app does not read Claude passwords, cookies, or Keychain items.

This is process-level protection, not a firewall. Packets may be sent between a fault and process termination. Protection is unavailable when the app is not running, is forcibly stopped, or the system is asleep. Continuing to run during an unknown network state is an intentional availability trade-off, not a guarantee against direct connections.

IP intelligence defaults to Net.Coffee (`ip.net.coffee`), and can be switched in **Exit & Rules** to a custom HTTPS endpoint, a local offline `IP2PROXY.BIN` database (read-only PX1–PX12 parsing with zero network I/O), or disabled. External reputation lookups send only the observed public exit IP—never Claude credentials or analytics events. Custom HTTPS endpoints require `https://`; optional API keys are stored separately in mode `0600` `audit-secrets.json` bound to the exact endpoint URL, sent exclusively via `/usr/bin/curl` stdin headers with automatic redirects disabled whenever custom headers are attached, and never written to `state.json`, `events.json`, or diagnostic exports.

Following honest fail-closed semantics, empty authoritative DNS responses, zero STUN responses (unless the user explicitly declares UDP blocked by node policy), and missing risk-flag fields evaluate to `warn` or `unknown`—never `pass`. Lightweight `WKWebView` render fingerprinting runs locally in a non-persistent data store without remote navigation or WebRTC, measuring UA/Client Hints, a 4×4 WebGL shader, and a 96×32 Canvas 2D check. CLI environment hygiene checks only for the presence of 7 auth-override variable names and never reads or logs their values.

Local exit history is stored in `exit-history.json` (retaining up to 20 entries for 48h churn tracking and displaying up to 6 entries deduplicated over 24h; legacy `coffee-history.json` is read compatibly and can be cleared from the tab). Diagnostic exports from the GUI or `mori-diagnostics --audit --json` automatically redact public IPv4/IPv6 addresses, bearer tokens, and configured secrets.

Cloudflare's country classification may differ from the service provider's. A probe validates only that request's path; Mori does not modify system proxies, DNS, IPv6, or timezone settings, nor does it implement multi-account switching or a root daemon. IP pinning and environment auditing are not substitutes for full network/container isolation.

## Acknowledgments

The launch-check and emergency-stop ideas were inspired by [YOURSJEYO/claude-switcher](https://github.com/YOURSJEYO/claude-switcher). This is an independent Swift / SwiftUI implementation, not a complete port. It does not guarantee that an account will remain unrestricted.
