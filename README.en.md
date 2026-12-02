# Mori

[简体中文](README.md) · [English](README.en.md)

<img src="assets/icon.png" width="128" alt="Mori friendly padlock icon">

A native macOS desktop app that checks the proxy environment used by Claude without depending on a particular proxy client. It provides launch checks, continuous monitoring, process termination on confirmed faults, persistent lockout, and manual recovery.

## Features

- Native SwiftUI window and menu bar, with a friendly illustrated padlock icon.
- Automatic detection of static system HTTPS proxies and actual tunnel routes.
- Separate network and process-inspection status and event entries. Unavailable process inspection does not overwrite network results, but still blocks managed launching and recovery.
- Exit-country validation and optional manually pinned exit IP.
- Protected launching and monitoring for Claude Desktop and Claude Code.
- Confirmed faults terminate selected processes and lock protection until manual recovery.
- Network timeouts leave existing Claude processes running while blocking new managed launches.
- The second sidebar tab, Coffee检测, reuses Net.Coffee APIs and verdict rules for diagnostic display and alerts only. It does not affect managed launching or emergency stops.
- The third sidebar tab, VPN检测, identifies NoLock or AKClash and checks that client's system proxy, TUN and ChatGPT connectivity. The NoLock page also checks saved DNS settings.
- Overview status text uses green for healthy results, red for confirmed faults, and orange for unavailable results. The existing status-icon colors are retained.
- Isolated fault simulations, an explicitly confirmed real emergency-stop test, a read-only diagnostic tool, and local event history.

The current interface is in Simplified Chinese. This English README documents the same behavior.

## Build and run

Requires macOS 13 or later, Swift 5.9 or later, Python 3, and a network tool providing a system tunnel or a static macOS HTTPS proxy. There are no third-party package dependencies. From the project root:

```sh
bash scripts/build-app.sh
open "dist/Mori.app"
```

For development, use `swift run Mori`. The packaged app enables Hardened Runtime, is ad-hoc signed locally, and is not notarized. The packaging script defaults to Apple Silicon (arm64) only. Use `bash scripts/build-app.sh x86_64` for Intel or `bash scripts/build-app.sh universal` for a universal application.

The app starts in **observation mode**: it checks the environment without terminating Claude. In **Exit & Rules (出口与规则)**, confirm the target country code and optional pinned IP, save your settings, then enable protection from **Overview (保护概览)**.

**Check Now (立即检查)** appears only on Overview and refreshes the real environment. The four simulations on the test page do not change live protection state.

Closing the window leaves the menu bar app running. Quitting stops monitoring and process enforcement. Reopening returns to observation mode while retaining any existing lockout. This version does not install a system daemon or enable launch at login.

## Naming and release protection

The app, executable and release artifacts use **Mori**, with bundle ID `dev.local.mori`; the diagnostic command is `mori-diagnostics`. Existing inspection, matching, launch checks, polling intervals and emergency-stop policy retain their behavior.

`scripts/build-app.sh` creates a separate source copy inside `.build/`, rewrites selected locally declared type names, and stores selected purpose-revealing string fragments in reversibly encoded form. Development sources stay readable. Property names, `CodingKeys`, enum raw values and multiline literal bodies remain intact; interpolation expressions and restored string values are preserved. The build strips debug/local symbols, maps build paths, preserves required runtime metadata, enables Hardened Runtime, signs the result, and checks the shipped identity and selected static markers. The mapping stays in `.build/release-metadata/` and is not shipped.

Curl receives the same options through a bounded stdin pipe instead of exposing URLs, proxy endpoints and the User-Agent in its argument list. HTTP behavior and the on-wire User-Agent remain compatible. This is lightweight obfuscation, not an encrypted executable loader: memory, visible UI, readable logs, remaining metadata and source code can still reveal purpose. Ordinary `swift run` / `swift build` are development workflows; use the packaging script for protected releases.

Quit the previous app before upgrading. On the first write, Mori moves the complete legacy `~/Library/Application Support/AgentAccountGuardian/` directory to `~/Library/Application Support/Mori/` if the new directory does not exist, preserving settings, locks, events and Coffee history. Read-only diagnostics can read legacy data without migrating it. Existing Mori state wins and is not overwritten; an incomplete destination with legacy state remaining blocks migration and writes. Existing generated launch scripts are retained; launching from Mori creates `Mori Session.command`.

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
| IP pinning is enabled and the address does not match | Terminate and lock | Blocked |
| System HTTPS proxy port explicitly refuses connections | Terminate and lock | Blocked |
| No system HTTPS proxy and complete probe routes include a non-tunnel path | Terminate and lock | Blocked |
| System proxy endpoint or proxy/tunnel mode changes during protection | Terminate and lock to avoid retaining the old proxy | Blocked |
| Network unavailable, exit lookup timeout, or unusable response | Keep running, show unknown, retry | Blocked |
| Process, route, or configuration inspection is unavailable | Keep running, show unknown, retry | Blocked |

IP pinning is an additional restriction; it does not override the target country. **Use Current Exit (使用当前出口)** fills the draft setting, which must then be saved. Automatic checks never change the configured country or pinned IP.

Local checks run approximately every 2 seconds. Exit checks repeat approximately 10 seconds after the previous request finishes; requests have a timeout of approximately 10 seconds. Command execution and system scheduling add latency. Network and local monitoring run independently so a slow exit lookup does not block local checks.

A lock remains until the user requests recovery and fresh checks pass. Changing settings, pausing protection, or reopening the app does not clear it.

## Client-independent network detection

- The network checks used by protection rely on macOS proxy settings and routes. They require no proxy-client process information, installation paths, configuration files, subscriptions or external controller. The VPN tab also checks client identity and ownership. Only its NoLock page reads the saved settings described below.
- Prefers a static macOS HTTPS proxy, checks its TCP endpoint, and explicitly routes the exit probe through that same proxy. Proxy rejection does not fall back to a direct request.
- With no system proxy, verifies that routes to both `1.1.1.1` and `8.8.8.8` use existing `utun`, `tun`, `ppp`, `ipsec`, or `wg` interfaces. An unrelated virtual interface alone does not pass.
- PAC/autodiscovery, SOCKS-only, HTTP-only, conflicting per-interface settings, and ambiguous bypass rules remain unknown. The native macOS proxy API confirms routing for Claude and the exit probe. Unrelated domain or wildcard exceptions (such as `*zhihu.com` and `10.*`) do not block inspection. Protected-target bypasses and IP/CIDR exceptions remain conservatively blocked. Compatibility depends on network mode, not client branding.
- Missing routes, interface transitions, and proxy timeouts wait for retry. Confirmed non-tunnel routes or connection refusal trigger a local fault.
- Reads `ip` and `loc` from `https://www.cloudflare.com/cdn-cgi/trace` over the selected transport. Path changes invalidate previous exit observations.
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
bash scripts/check-nolock.sh
bash scripts/check-nolock.sh --local-only
python3 scripts/verify-release.py "dist/Mori.app"
```

Tests cover country/IP policy, unknown network states, persistent locks, manual recovery, stale observations, process matching, and identity revalidation. The automated termination test only terminates a disposable `/bin/sleep` child that the test itself created.

Diagnostics do not launch or terminate Claude and do not write protection state. With no network-diagnostic flags, they send no network requests. `--network` and `--coffee` enable their respective network diagnostics; `--nolock` includes a ChatGPT HTTP connectivity check unless `--local-only` is supplied. Public IP output from the existing network/Coffee diagnostics remains hidden unless `--show-ip` is also provided.

The **Protection Tests (保护测试)** page offers:

1. **Safe simulation:** core exit, country drift, pinned-IP mismatch, and network timeout. Uses the real policy and lock model with isolated state and no process termination. This does not replace testing actual network failures.
2. **Real emergency-stop test:** after protection is enabled, explicit confirmation terminates the selected real Claude processes and locks protection. Save your work first. Return to Overview to check and unlock afterward.

Additional acceptance steps and verification results are in [docs/testing.md](docs/testing.md) and [docs/verification.md](docs/verification.md), currently in Chinese.

## VPN diagnostics

While the **VPN检测** tab is visible, it samples local state about every five seconds. Once it confirms a stable NoLock or AKClash core and network state, it shows that client's page and runs one full check. The page reuses a completed result while that state is stable. You can refresh manually or cancel a check and let local observation continue. Leaving the page or hiding or closing its window stops observation and cancels pending work. Showing it again triggers a local check first.

Both clients use local port 7892. The page checks the core instance, listener ownership and tunnel routes. A passing configuration requires **both System proxy and TUN to be active and owned by the identified client**. If both cores are running, the page shows a conflict. Once one exits, it automatically identifies the remaining client. The AKClash page reports live network state and ChatGPT connectivity over a confirmed path. These diagnostics are independent of the launch and emergency-stop policy.

### NoLock saved settings

The NoLock page also checks DNS settings on physical network services, NoLock's saved DNS override, `redir-host` and Cloudflare DoH main-resolver settings. The DNS results describe the saved configuration. Identifying the resolver or DoH used by an actual query requires separate evidence. Unreadable settings appear as unknown.

`Default nameserver` bootstraps DNS-server hostnames, while `Proxy nameserver` resolves proxy-node hostnames. The profile allows the AliDNS DoH bootstrap addresses `https://223.5.5.5/dns-query#DIRECT` and `https://223.6.6.6/dns-query#DIRECT`. They are not automatically treated as website DNS leaks. `#DIRECT` bypasses the proxy for that connection while retaining HTTPS encryption. AliDNS can see the bootstrap/node-hostname queries sent to it; this setup must not be described as routing every DNS query through Cloudflare.

For `nameserver-policy`, `geosite:cn` may also use either or both of these AliDNS DoH DIRECT addresses, as a string or a nonempty array. This exception applies only to that China domain category. Other policies with non-Cloudflare resolvers, private DNS, or unrecognized values still produce a warning or unknown result. Main and fallback DNS checks retain their existing rules, and the diagnostic does not edit NoLock settings.

In the current NoLock version, manual testing confirmed that Campus Network Mode controls at least DNS override and Use hosts; disabling campus mode disables both. The information item does not equate campus mode with DNS override or infer its live state or a fault from that setting. The diagnostic does not switch these settings, refresh subscriptions, edit network DNS, or stop/restart NoLock.

### NoLock command-line diagnostics

`scripts/check-nolock.sh` runs `mori-diagnostics --nolock`. Both entry points check saved settings and local network state under the NoLock CLI rules. Automatic client selection, ownership checks for the selected client and handoff are features of the graphical interface.

```sh
bash scripts/check-nolock.sh               # Saved settings, local state and ChatGPT HTTP connectivity
bash scripts/check-nolock.sh --local-only  # Skip the ChatGPT HTTP check
swift run mori-diagnostics --nolock
```

The script incrementally builds and runs the diagnostic with SwiftPM and handles project paths containing spaces. Exit codes are `0` for no failed/unknown checks (warnings may remain), `1` for failed checks, `2` for unknown checks, and `64` for conflicting arguments. `--local-only` cannot be combined with `--network` or `--coffee`.

Only the `flutter.config` preference key in `com.noapp` is read and selected fields are inspected. The diagnostic does not export the entire preference domain or read account credentials, subscription contents, or a controller. Its only network check requests ChatGPT trace over Mori's confirmed transport, without login cookies or account credentials. It does not silently fall back to direct traffic when the path is unknown. The HTTP result describes that Mori request to ChatGPT; it does not prove actual DNS/DoH use or the paths taken by Safari, Claude, or every application. The existing Coffee and protection-overview checks are unchanged.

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

Coffee diagnostics run once at app startup and can be refreshed manually, independently of the protection polling loops. Switching pages or reopening the window does not repeat the startup check. HTTP requests use the confirmed proxy or tunnel. Network-path or observed exit-IP changes invalidate previous results. Queried public IP addresses are sent to ip.net.coffee; Claude credentials are never included. The integration does not load analytics scripts or call the site's /api/session reporting endpoint. These are website endpoints without a guaranteed third-party API contract; failures remain unavailable.

Trust scores are returned by the website. Labels, region restrictions, DNS/UDP rules and language/timezone comparisons follow its frontend rules; no custom risk score is computed. Empty DNS responses or missing/IPv6-only WebRTC candidates may produce a favorable website verdict without proving there is no leak. WebRTC and device information describe an ephemeral embedded WebKit environment, not Claude Code. HTTPS proxies do not proxy UDP. Device fingerprints are displayed locally.

The six-entry Coffee exit history is stored separately in coffee-history.json alongside the existing state files, with same-IP entries deduplicated within 24 hours. It can be cleared from the tab. The read-only diagnostic command also supports --coffee for HTTP/DNS checks; public IPs remain hidden unless --show-ip is supplied.

Cloudflare's country classification may differ from the service provider's. A lookup validates only that request's path, and two route probes do not validate every Claude domain. This version does not comprehensively check DNS, STUN/WebRTC, IPv6 bypass, or all proxy routing rules. It does not implement account switching, fingerprint changes, timezone changes, or a root daemon. IP pinning is not a substitute for network isolation.

## Acknowledgments

The launch-check and emergency-stop ideas were inspired by [YOURSJEYO/claude-switcher](https://github.com/YOURSJEYO/claude-switcher). This is an independent Swift / SwiftUI implementation, not a complete port. It does not guarantee that an account will remain unrestricted.
