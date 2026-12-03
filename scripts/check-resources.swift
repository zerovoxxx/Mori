import AppKit
import Foundation
@testable import MoriCore
import Darwin

private struct ResourceSample: Codable {
    let stage: String
    let iteration: Int
    let ports: Int
    let descriptors: Int
    let rssMiB: Double
    let footprintMiB: Double

    init(stage: String, iteration: Int) throws {
        self.stage = stage
        self.iteration = iteration
        var names: mach_port_name_array_t?
        var types: mach_port_type_array_t?
        var namesCount: mach_msg_type_number_t = 0
        var typesCount: mach_msg_type_number_t = 0
        guard mach_port_names(mach_task_self_, &names, &namesCount, &types, &typesCount) == KERN_SUCCESS else {
            throw StressFailure.message("Cannot read Mach port names")
        }
        if let names { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: names)), vm_size_t(namesCount) * vm_size_t(MemoryLayout<mach_port_name_t>.stride)) }
        if let types { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: types)), vm_size_t(typesCount) * vm_size_t(MemoryLayout<mach_port_type_t>.stride)) }
        ports = Int(namesCount)
        let size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { throw StressFailure.message("Cannot read file descriptors") }
        var buffer = [UInt8](repeating: 0, count: Int(size) + 1024)
        let used = buffer.withUnsafeMutableBytes { proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard used > 0 else { throw StressFailure.message("Cannot read file descriptors") }
        descriptors = Int(used) / MemoryLayout<proc_fdinfo>.stride
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw StressFailure.message("Cannot read memory usage") }
        rssMiB = Double(info.resident_size) / 1_048_576
        footprintMiB = Double(info.phys_footprint) / 1_048_576
    }
}

private enum StressFailure: Error { case message(String) }
private final class WeakModel { weak var value: MoriModel?; init(_ value: MoriModel) { self.value = value } }

@main
@MainActor
enum ResourceStress {
    static func main() async {
        var samples: [ResourceSample] = []
        var failures: [String] = []
        let output = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
        func record(_ stage: String, _ iteration: Int) throws -> ResourceSample {
            let sample = try ResourceSample(stage: stage, iteration: iteration)
            samples.append(sample)
            print(String(format: "%@ %d: ports=%d fds=%d rss=%.2f MiB footprint=%.2f MiB",
                         stage, iteration, sample.ports, sample.descriptors, sample.rssMiB, sample.footprintMiB))
            fflush(stdout)
            return sample
        }
        func plateau(_ warm: ResourceSample, _ end: ResourceSample) {
            if end.ports > warm.ports + 16 { failures.append("\(end.stage): Mach ports grew by \(end.ports - warm.ports)") }
            if end.descriptors > warm.descriptors + 2 { failures.append("\(end.stage): descriptors did not return to baseline") }
            if end.rssMiB > warm.rssMiB + 8 || end.footprintMiB > warm.footprintMiB + 8 {
                failures.append("\(end.stage): memory grew more than 8 MiB after warm-up")
            }
        }
        do {
            let iterations = Int(CommandLine.arguments[1])!
            let ports = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
            let endpoint = ProxyEndpoint(host: "127.0.0.1", port: ports["reject"]!)!
            let reject = NetworkTransport.systemHTTPS(endpoint)
            let stall = NetworkTransport.systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: ports["stall"]!)!)
            _ = try record("start", 0)
            // Each stage has one warm-up batch and three measured batches.
            for stage in ["commands", "tcp-probes", "http-success", "exit-retries", "gate-probes", "cancel-retries", "local-polls", "model-lifecycle"] {
                let batchSize: Int
                switch stage {
                case "gate-probes": batchSize = min(200, iterations / 5)
                case "cancel-retries": batchSize = min(100, iterations / 10)
                case "local-polls": batchSize = min(100, iterations / 10)
                case "model-lifecycle": batchSize = 25
                default: batchSize = iterations
                }
                var warm: ResourceSample?
                for batch in 1...4 {
                    for _ in 0..<batchSize {
                        switch stage {
                        case "commands":
                            let ok = await Task.detached { Command.run("/usr/bin/true", []).status == 0 }.value
                            if !ok { throw StressFailure.message("Command unexpectedly failed") }
                        case "tcp-probes":
                            let result = await Task.detached { LocalInspector.checkEndpoint(endpoint) }.value
                            if result != .reachable { throw StressFailure.message("Loopback endpoint unavailable") }
                        case "http-success":
                            let url = URL(string: "http://127.0.0.1:\(endpoint.port)/")!
                            let response = try await ProbeHTTP.request(url, transport: .tunnel(["loopback-test"]), timeout: 2, maximumBytes: 16_384)
                            if response.status != 200 { throw StressFailure.message("Loopback HTTP response unavailable") }
                        case "exit-retries":
                            if case .known = await ExitInspector.inspect(transport: reject) { throw StressFailure.message("Rejected proxy unexpectedly passed") }
                        case "gate-probes":
                            let consistency = await EgressConsistencyInspector(transport: reject).inspectConsistency(includeDomesticReference: false)
                            if consistency.claude.value != nil || consistency.cloudflare.value != nil {
                                throw StressFailure.message("Rejected proxy unexpectedly passed EgressConsistency")
                            }
                            let stun = await STUNProbe.inspect(transport: reject, force: false)
                            if stun.mode != .skippedSystemHTTPS {
                                throw StressFailure.message("STUN unexpectedly sent blind UDP under systemHTTPS")
                            }
                        case "cancel-retries":
                            let request = Task { await ExitInspector.inspect(transport: stall) }
                            try await Task.sleep(nanoseconds: 5_000_000)
                            request.cancel()
                            if case .known = await request.value { throw StressFailure.message("Cancelled probe unexpectedly passed") }
                        case "local-polls":
                            await Task.detached {
                                _ = LocalInspector.inspectConnection()
                                let settings = MoriSettings()
                                let installations = InstallationDiscovery.discover(settings: settings)
                                _ = ProcessInspector.inspect(settings: settings, installations: installations)
                            }.value
                        default:
                            let directory = output.appendingPathComponent("state-\(UUID().uuidString)", isDirectory: true)
                            var model: MoriModel? = MoriModel(store: StateStore(directory: directory), notificationCenter: NotificationCenter())
                            let weakModel = WeakModel(model!)
                            try await Task.sleep(nanoseconds: 10_000_000)
                            model = nil
                            for _ in 0..<150 {
                                if weakModel.value == nil { break }
                                try await Task.sleep(nanoseconds: 20_000_000)
                            }
                            if weakModel.value != nil { throw StressFailure.message("Monitoring model did not release") }
                            try FileManager.default.removeItem(at: directory)
                        }
                    }
                    try await Task.sleep(nanoseconds: 200_000_000)
                    let sample = try record(stage, batch * batchSize)
                    if batch == 1 { warm = sample }
                    else { plateau(warm!, sample) }
                }
            }
            // Also exercise the real request timeout, separately from cooperative cancellation.
            let started = Date()
            let timedOut = await EgressConsistencyInspector(transport: stall).inspectConsistency(includeDomesticReference: false)
            if timedOut.claude.value != nil || timedOut.cloudflare.value != nil || Date().timeIntervalSince(started) > 12 {
                failures.append("HTTP timeout failed to release the request within 12 seconds")
            }
            try await Task.sleep(nanoseconds: 5_000_000_000)
            _ = try record("settled", 0)
        } catch { failures.append(String(describing: error)) }

        do {
            struct Report: Encodable { let passed: Bool; let failures: [String]; let samples: [ResourceSample] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(Report(passed: failures.isEmpty, failures: failures, samples: samples)).write(to: output.appendingPathComponent("report.json"))
            let csv = "stage,iteration,mach_ports,file_descriptors,rss_mib,footprint_mib\n" + samples.map {
                "\($0.stage),\($0.iteration),\($0.ports),\($0.descriptors),\($0.rssMiB),\($0.footprintMiB)"
            }.joined(separator: "\n") + "\n"
            try csv.write(to: output.appendingPathComponent("samples.csv"), atomically: true, encoding: .utf8)
        } catch { failures.append(String(describing: error)) }
        if failures.isEmpty { print("PASS: all resource stages plateaued after warm-up") }
        else { failures.forEach { print("FAIL: \($0)") } }
        Darwin.exit(failures.isEmpty ? 0 : 1)
    }
}
