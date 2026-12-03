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
                // Synchronously validate gate.cli_env against current terminal env keys ONLY (never values).
                if permit.cliEnvAction != .skip {
                    let detectedKeys = HostEnvironmentInspector.detectAuthOverrideKeys(in: original)
                    if !detectedKeys.isEmpty {
                        let keyList = detectedKeys.joined(separator: ", ")
                        if permit.cliEnvAction == .block {
                            FileHandle.standardError.write(Data("启动被阻止：检测到认证/端点覆盖环境变量（\(keyList)），请先取消设置或在门禁设置中调整策略。\n".utf8))
                            throw POSIXError(.EACCES)
                        } else {
                            FileHandle.standardError.write(Data("提示：当前终端检测到认证/端点覆盖环境变量（\(keyList)）。\n".utf8))
                        }
                    }
                }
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
