import Darwin
import Foundation
import MoriCore

enum CLIEntry {
    static func run(store: StateStore = StateStore(), arguments input: [String] = Array(CommandLine.arguments.dropFirst(2))) {
        do {
            var arguments = input
            var pinned: LaunchTarget?
            if arguments.first == "--mori-target" {
                guard arguments.count >= 2, arguments[1].utf8.count <= 24_576,
                      let data = Data(base64Encoded: arguments[1]) else { throw POSIXError(.EINVAL) }
                pinned = try JSONDecoder().decode(LaunchTarget.self, from: data)
                arguments.removeFirst(2)
            }
            try SessionGate.withPermit(store: store) { permit, confirm in
                guard pinned == nil || pinned == permit.target else { throw POSIXError(.ESTALE) }
                let original = ProcessInfo.processInfo.environment
                let environment = permit.transport.cliEnvironment(from: original)
                let path = permit.target.executable.path
                let argv = ([path] + permit.target.arguments + arguments).map { strdup($0) } + [nil]
                let envp = environment.map { strdup($0.key + "=" + $0.value) } + [nil]
                defer { (argv + envp).forEach { free($0) } }
                guard argv.dropLast().allSatisfy({ $0 != nil }), envp.dropLast().allSatisfy({ $0 != nil }),
                      permit.current else { throw POSIXError(.ESTALE) }
                try confirm()
                _ = execve(path, argv, envp)
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            FileHandle.standardError.write(Data("启动被阻止，请在主窗口确认门禁、安装和锁定状态。\(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
    }
}
