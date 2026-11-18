import AppKit
import Darwin
import Foundation

public struct ClaudeInstallations {
    public var desktopApplications: [URL]
    public var cliCommands: [URL]
    public var nativeExecutables: Set<String>
    public var incomplete = false
    var requestedCLI: String?
    var runtimeDirectory: String?
    var nativeVersionDirectory: String?
    public var scriptEntrypoints: Set<String>

    public init(desktopApplications: [URL] = [], cliCommands: [URL] = [],
                nativeExecutables: Set<String> = [], scriptEntrypoints: Set<String> = []) {
        self.desktopApplications = desktopApplications
        self.cliCommands = cliCommands
        self.nativeExecutables = nativeExecutables
        self.scriptEntrypoints = scriptEntrypoints
    }

    public func containsDesktopExecutable(_ path: String) -> Bool {
        guard !desktopApplications.isEmpty, path.range(of: ".app/", options: .caseInsensitive) != nil else { return false }
        let path = InstallationDiscovery.canonical(path)
        return desktopApplications.contains {
            let root = InstallationDiscovery.canonical($0.appendingPathComponent("Contents").path) + "/"
            return path.hasPrefix(root)
        }
    }

    /// Running helpers can identify Desktop bundles outside the list of launchable installations.
    func includingRunningDesktopApplications(from processes: [ProcessIdentity]) -> Self {
        guard !processes.isEmpty else { return self }
        var result = self
        var seen = Set(desktopApplications.map(\.path))
        for process in processes where process.uid == getuid() && process.executableVerified {
            if let root = nativeVersionDirectory, process.executable.hasPrefix(root + "/"),
               URL(fileURLWithPath: process.executable).deletingLastPathComponent().path == root,
               InstallationDiscovery.isNativeExecutable(process.executable) {
                result.nativeExecutables.insert(process.executable)
            }
            if incomplete, URL(fileURLWithPath: process.executable).lastPathComponent == "claude",
               InstallationDiscovery.packageEntrypoint(containing: process.executable) != nil,
               InstallationDiscovery.isNativeExecutable(process.executable) {
                result.nativeExecutables.insert(InstallationDiscovery.canonical(process.executable))
            }
            guard process.executable.range(of: ".app/", options: .caseInsensitive) != nil else { continue }
            if let app = InstallationDiscovery.desktopApplication(containingExecutable: process.executable),
               seen.insert(app.path).inserted {
                result.desktopApplications.append(app)
            }
        }
        return result
    }
}

public enum InstallationDiscovery {
    // Application/package identities are stable product identifiers, not machine-specific paths.
    public static let desktopBundleIdentifier = "com.anthropic.claudefordesktop"
    public static let cliPackageName = "@anthropic-ai/claude-code"

    public static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? PrivateFile.read(url, limit: 1_048_576),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return values
    }

    public static func validatedDesktopApplication(_ url: URL) -> URL? {
        let url = URL(fileURLWithPath: canonical(url.path), isDirectory: true)
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              bundle.bundleIdentifier == desktopBundleIdentifier,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return url
    }

    public static func desktopApplication(containingExecutable path: String) -> URL? {
        var parent = URL(fileURLWithPath: canonical(path)).deletingLastPathComponent()
        for _ in 0..<24 {
            if parent.pathExtension.lowercased() == "app", let app = validatedDesktopApplication(parent) { return app }
            let next = parent.deletingLastPathComponent()
            if next == parent { break }
            parent = next
        }
        return nil
    }

    /// Stream immediate children. Hitting the budget is an incomplete inventory.
    private static func children(_ root: URL, incomplete: inout Bool) -> [URL] {
        guard let directory = opendir(root.path) else {
            if errno != ENOENT { incomplete = true }
            return []
        }
        defer { closedir(directory) }
        var result: [URL] = []
        var scanned = 0
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { incomplete = true }
                break
            }
            scanned += 1
            if scanned > 258 { incomplete = true; break }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { buffer in
                String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !name.hasPrefix(".") { result.append(root.appendingPathComponent(name)) }
        }
        return result
    }

    static func commandCandidates(home: URL, environment: [String: String], customPath: String) -> [URL] {
        var incomplete = false
        return commandCandidates(home: home, environment: environment, customPath: customPath, incomplete: &incomplete)
    }

    private static func commandCandidates(home: URL, environment: [String: String], customPath: String,
                                          incomplete: inout Bool) -> [URL] {
        func versionBinDirectories(_ root: URL, suffix: String = "bin") -> [URL] {
            children(root, incomplete: &incomplete).sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
                .map { $0.appendingPathComponent(suffix, isDirectory: true) }
        }
        var candidates: [URL] = []
        if !customPath.isEmpty { candidates.append(URL(fileURLWithPath: canonical(customPath))) }
        var directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            .filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        directories += [home.appendingPathComponent(".local/bin"), URL(fileURLWithPath: "/opt/homebrew/bin"),
                        URL(fileURLWithPath: "/usr/local/bin"), home.appendingPathComponent(".claude/local"),
                        home.appendingPathComponent(".npm-global/bin"), home.appendingPathComponent(".volta/bin"),
                        home.appendingPathComponent(".asdf/shims"), home.appendingPathComponent(".local/share/mise/shims")]
        for key in ["NPM_CONFIG_PREFIX", "npm_config_prefix", "VOLTA_HOME"] {
            if let value = environment[key], value.hasPrefix("/") {
                directories.append(URL(fileURLWithPath: value).appendingPathComponent("bin"))
            }
        }
        let nvm = environment["NVM_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".nvm")
        let asdf = environment["ASDF_DATA_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".asdf")
        directories += versionBinDirectories(nvm.appendingPathComponent("versions/node"))
        directories += versionBinDirectories(asdf.appendingPathComponent("installs/nodejs"))
        directories += versionBinDirectories(home.appendingPathComponent(".local/share/mise/installs/node"))
        directories += versionBinDirectories(home.appendingPathComponent(".local/share/fnm/node-versions"), suffix: "installation/bin")
        directories += versionBinDirectories(home.appendingPathComponent(".fnm/node-versions"), suffix: "installation/bin")
        candidates += directories.map { $0.appendingPathComponent("claude") }
        var seen: Set<String> = []
        return candidates.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func packageEntrypoint(containing path: String) -> String? {
        let candidate = URL(fileURLWithPath: canonical(path))
        var directory = candidate.deletingLastPathComponent()
        for _ in 0..<8 {
            let manifest = directory.appendingPathComponent("package.json")
            if let values = readJSON(manifest), values["name"] as? String == cliPackageName {
                let bin: String?
                if let mapping = values["bin"] as? [String: String] { bin = mapping["claude"] }
                else { bin = values["bin"] as? String }
                guard let bin, !bin.hasPrefix("/"), !bin.contains("\0") else { return nil }
                let root = canonical(directory.path) + "/"
                let entry = canonical(directory.appendingPathComponent(bin).path)
                guard entry.hasPrefix(root), entry == candidate.path,
                      FileManager.default.fileExists(atPath: entry) else { return nil }
                return entry
            }
            let parent = directory.deletingLastPathComponent()
            if parent == directory { break }
            directory = parent
        }
        return nil
    }

    static func scriptArgument(_ arguments: [String], workingDirectory: String? = nil) -> String? {
        guard arguments.count > 1 else { return nil }
        let runtime = URL(fileURLWithPath: arguments[0]).lastPathComponent.lowercased()
        var index = 1
        if runtime == "bun", arguments[index] == "run" { index += 1 }
        let valueOptions: Set<String> = ["-r", "--require", "--import", "--loader", "--experimental-loader", "--conditions", "-C"]
        let booleanOptions: Set<String> = ["--no-warnings", "--trace-warnings", "--enable-source-maps", "--inspect", "--inspect-brk", "--experimental-modules"]
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" { index += 1; break }
            if ["-e", "--eval", "-p", "--print"].contains(argument)
                || argument.hasPrefix("--eval=") || argument.hasPrefix("--print=") { return nil }
            if valueOptions.contains(argument) { index += 2; continue }
            if booleanOptions.contains(argument) || (argument.hasPrefix("--") && argument.contains("=")) {
                index += 1; continue
            }
            if argument.hasPrefix("-") { return nil }
            break
        }
        guard index < arguments.count else { return nil }
        let path = arguments[index]
        guard !path.isEmpty, !path.contains("\0"), !path.contains("://") else { return nil }
        if path.hasPrefix("/") { return canonical(path) }
        guard let workingDirectory, workingDirectory.hasPrefix("/") else { return nil }
        return canonical(URL(fileURLWithPath: workingDirectory).appendingPathComponent(path).path)
    }

    static func isNativeExecutable(_ path: String) -> Bool {
        !["node", "bun"].contains(URL(fileURLWithPath: path).lastPathComponent.lowercased()) && hasMachOMagic(path)
    }

    static func hasMachOMagic(_ path: String) -> Bool {
        guard let data = try? PrivateFile.read(URL(fileURLWithPath: path), limit: 4, prefixOnly: true),
              data.count == 4 else { return false }
        return hasMachOMagic(data)
    }

    private static func hasMachOMagic(_ data: Data) -> Bool {
        let magic = [UInt8](data)
        return [[0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xfe, 0xed, 0xfa, 0xcf],
                [0xfe, 0xed, 0xfa, 0xce], [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca],
                [0xca, 0xfe, 0xba, 0xbf], [0xbf, 0xba, 0xfe, 0xca]].contains(magic)
    }

    public static func discover(settings: MoriSettings = MoriSettings(),
                                processes: [ProcessIdentity] = [],
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeInstallations {
        var result = ClaudeInstallations()
        if !settings.cliExecutablePath.isEmpty { result.requestedCLI = canonical(settings.cliExecutablePath) }
        var desktopCandidates: [URL] = []
        if !settings.desktopApplicationPath.isEmpty {
            desktopCandidates.append(URL(fileURLWithPath: canonical(settings.desktopApplicationPath)))
        }
        desktopCandidates += NSWorkspace.shared.urlsForApplications(withBundleIdentifier: desktopBundleIdentifier)
        desktopCandidates += NSRunningApplication.runningApplications(withBundleIdentifier: desktopBundleIdentifier).compactMap(\.bundleURL)
        var desktopSeen: Set<String> = []
        result.desktopApplications = desktopCandidates.compactMap(validatedDesktopApplication)
            .filter { desktopSeen.insert($0.path).inserted }

        var executableSeen: Set<String> = []
        for command in commandCandidates(home: home, environment: environment, customPath: settings.cliExecutablePath, incomplete: &result.incomplete) {
            guard FileManager.default.isExecutableFile(atPath: command.path) else { continue }
            let actual = canonical(command.path)
            guard executableSeen.insert(actual).inserted else { continue }
            guard let header = try? PrivateFile.read(URL(fileURLWithPath: actual), limit: 4, prefixOnly: true) else {
                result.incomplete = true
                continue
            }
            if let script = packageEntrypoint(containing: actual) {
                result.scriptEntrypoints.insert(script)
            } else if !["node", "bun"].contains(URL(fileURLWithPath: actual).lastPathComponent.lowercased()), hasMachOMagic(header) {
                result.nativeExecutables.insert(actual)
            } else { continue }
            if result.cliCommands.isEmpty { result.runtimeDirectory = command.deletingLastPathComponent().path }
            result.cliCommands.append(URL(fileURLWithPath: actual))
        }
        // Keep older native installations observable after the current symlink changes on upgrade.
        let versions = home.appendingPathComponent(".local/share/claude/versions")
        result.nativeVersionDirectory = canonical(versions.path)
        for file in children(versions, incomplete: &result.incomplete)
            where FileManager.default.isExecutableFile(atPath: file.path) && isNativeExecutable(file.path) {
            result.nativeExecutables.insert(canonical(file.path))
        }
        return result.includingRunningDesktopApplications(from: processes)
    }
}
