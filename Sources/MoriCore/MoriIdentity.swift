import Foundation

public enum MoriIdentity {
    public static let name = "Mori"
    public static let bundleIdentifier = "dev.local.mori"
    public static let legacyBundleIdentifier = "dev.local.agent-account-guardian"
    public static let cliArgument = "--session-cli"
    public static let legacyCLIArgument = "--guarded-cli"
    public static let launcherFilename = "Mori Session.command"

    // Keep the on-wire value unchanged. Release builds obscure its stored representation.
    public static let probeUserAgent = "AccountGuardian"

    public static var dataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mori")
    }

    public static var legacyDataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentAccountGuardian")
    }
}
