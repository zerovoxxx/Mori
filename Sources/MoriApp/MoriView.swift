import SwiftUI
import AppKit
import MoriCore

private enum Page: String, CaseIterable {
    case overview = "保护概览"
    case coffee = "Coffee检测"
    case vpn = "VPN检测"
    case settings = "出口与规则"
    case tests = "保护测试"
    case activity = "事件记录"

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .coffee: return "cup.and.saucer"
        case .vpn: return "network"
        case .settings: return "slider.horizontal.3"
        case .tests: return "checkmark.shield"
        case .activity: return "clock.arrow.circlepath"
        }
    }
}

struct MoriView: View {
    @ObservedObject var model: MoriModel
    @ObservedObject private var coffee: CoffeeModel
    @ObservedObject private var vpn: VPNPageModel
    @State private var page: Page = .overview
    @State private var draft: MoriSettings
    @State private var confirmEnable = false
    @State private var confirmPause = false
    @State private var confirmRealTest = false
    private let accent = Color(red: 0.13, green: 0.37, blue: 0.78)

    private static let mascot: NSImage = {
        if let url = Bundle.main.url(forResource: "MoriMascot", withExtension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        return NSApplication.shared.applicationIconImage
    }()

    private static let appVersion: String? = {
        let key = "CFBundleShortVersionString"
        if let version = Bundle.main.object(forInfoDictionaryKey: key) as? String {
            return version
        }
        #if DEBUG
        // SwiftPM development runs do not have an app bundle.
        let infoURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("packaging/Info.plist")
        let info = try? NSDictionary(contentsOf: infoURL, error: ())
        return info?[key] as? String
        #else
        return nil
        #endif
    }()

    init(model: MoriModel, coffee: CoffeeModel, vpn: VPNPageModel) {
        self.model = model
        self.coffee = coffee
        self.vpn = vpn
        _draft = State(initialValue: model.state.settings)
    }

    private var statusColor: Color {
        if model.state.lockedReason != nil { return .red }
        if !model.state.enabled { return .orange }
        switch model.decision {
        case .allow: return .green
        case .warn, .wait: return .orange
        case .trip: return .red
        }
    }

    private var networkColor: Color {
        switch model.networkStatus {
        case .healthy: return .green
        case .unsafe: return .red
        case .unknown: return .orange
        }
    }

    private var processColor: Color {
        switch model.processStatus {
        case .healthy: return .green
        case .partial, .unknown: return .orange
        }
    }

    private var exitDecision: Decision {
        MoriPolicy.evaluate(settings: model.state.settings, local: .healthy(interface: ""), exit: model.exit)
    }

    private var exitColor: Color {
        switch exitDecision {
        case .allow, .warn: return .green
        case .trip: return .red
        case .wait: return .orange
        }
    }

    private var exitDetail: String {
        switch exitDecision {
        case .allow: return "出口规则通过"
        case .warn(let reason), .trip(let reason), .wait(let reason): return reason
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if page == .vpn {
                        VPNPageHeading(model: vpn)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(page.rawValue).font(.system(size: 26, weight: .semibold))
                            Text(subtitle).foregroundStyle(.secondary).font(.system(size: 13))
                        }
                    }
                    Spacer()
                    if page == .overview {
                        if model.checking { ProgressView().controlSize(.small) }
                        Button { model.recheck() } label: {
                            Label("立即检查", systemImage: "arrow.clockwise")
                        }.disabled(model.checking)
                    } else if page == .coffee {
                        if coffee.checking {
                            Button("取消检测") { coffee.cancel() }
                        }
                        Button { coffee.start() } label: {
                            Label(coffee.report == nil ? "开始检测" : "重新检测", systemImage: "arrow.clockwise")
                        }.disabled(coffee.checking)
                    } else if page == .vpn {
                        VPNPageActions(model: vpn)
                    }
                }.padding(28)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let error = model.savingError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red).padding().frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                        switch page {
                        case .overview: overview
                        case .coffee: CoffeeView(model: coffee)
                        case .vpn: VPNPageView(model: vpn)
                        case .settings: settings
                        case .tests: tests
                        case .activity: activity
                        }
                    }.padding(28)
                }
                Divider()
                HStack {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(model.statusTitle)
                    Spacer()
                    Text("本机检查约 2 秒 · 出口检查约 10 秒")
                }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 28).padding(.vertical, 12)
            }.background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .onChange(of: model.transport) {
            coffee.transportChanged($0)
            vpn.transportChanged($0)
        }
        .onChange(of: model.lastChecked) { _ in
            if let ip = model.currentObservation?.ip {
                coffee.observedIPChanged(ip)
                vpn.observedIPChanged(ip)
            }
        }
        .alert("启用保护与自动急停？", isPresented: $confirmEnable) {
            Button("取消", role: .cancel) {}
            Button("启用保护") { model.enableProtection() }
        } message: {
            Text("确认异常后会终止当前用户选中的 Claude 进程，包括从其他入口启动的进程。正在生成的回答或执行中的任务可能中断。网络超时只告警。")
        }
        .alert("暂停保护？", isPresented: $confirmPause) {
            Button("取消", role: .cancel) {}
            Button("暂停保护", role: .destructive) { model.pauseProtection() }
        } message: { Text("暂停后不再执行急停，现有 Claude 会继续运行。已有锁定不会被清除。") }
        .alert("真实测试会关闭 Claude", isPresented: $confirmRealTest) {
            Button("取消", role: .cancel) {}
            Button("确认急停并锁定", role: .destructive) { model.realStopTest() }
        } message: {
            Text("会终止当前用户选中的 Claude Desktop / Code 进程，并持续阻止其运行，直到检查通过并手动解锁。请先保存工作。")
        }
        .alert("Mori", isPresented: Binding(get: { !model.notice.isEmpty }, set: { if !$0 { model.notice = "" } })) {
            Button("知道了") { model.notice = "" }
        } message: { Text(model.notice) }
    }

    private var subtitle: String {
        switch page {
        case .overview: return "为 Claude 的每次启动与持续运行检查代理环境。"
        case .coffee: return "复用 Net.Coffee 检测结果，仅展示与提醒，不参与自动急停。"
        case .vpn: return vpn.subtitle
        case .settings: return "参考地区检查规则，可额外固定一个出口 IP。"
        case .tests: return "先安全演练，再按需验证真实急停。"
        case .activity: return "查看检测变化、锁定原因与恢复操作。"
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 8) {
                Image(nsImage: Self.mascot).resizable().interpolation(.high)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ACCOUNT").font(.system(size: 10, weight: .bold)).tracking(2)
                    HStack(spacing: 5) {
                        Text("Mori")
                            .font(.system(size: 21, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                        if let version = Self.appVersion {
                            Text(verbatim: version)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(Color.primary.opacity(0.8))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .accessibilityLabel("版本 \(version)")
                        }
                    }
                }
            }.padding(.top, 12)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        SidebarNavigationLabel(title: item.rawValue, systemImage: item.icon,
                                               isSelected: page == item, accent: accent)
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Label("系统网络检测", systemImage: "network").font(.system(size: 12, weight: .medium))
                Text("macOS · 隧道 / HTTPS 代理").font(.system(size: 11)).foregroundStyle(.secondary)
                Divider().padding(.vertical, 4)
                Text("关闭窗口后仍在菜单栏运行。\n退出应用会停止保护。")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(4)
            }
        }.padding(20).frame(width: 184).frame(maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))
    }

    private var overview: some View {
        Group {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 15) {
                    if model.state.lockedReason != nil {
                        Image(systemName: "lock.shield.fill").font(.system(size: 38)).foregroundStyle(statusColor)
                    } else {
                        Image(nsImage: Self.mascot).resizable().interpolation(.high)
                            .frame(width: 58, height: 58)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text(model.statusTitle).font(.system(size: 27, weight: .semibold)).foregroundStyle(statusColor)
                        Text(model.statusDetail).font(.system(size: 13)).foregroundStyle(statusColor).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Text(model.state.enabled ? "ACTIVE" : "OBSERVE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(statusColor.opacity(0.10), in: Capsule()).foregroundStyle(statusColor)
                }
                HStack(spacing: 12) {
                    if model.state.enabled {
                        Button("暂停保护") { confirmPause = true }
                    } else {
                        Button("启用保护") { confirmEnable = true }.buttonStyle(.borderedProminent)
                    }
                    if model.state.lockedReason != nil {
                        Button("重新检查并解锁") { model.recover() }
                            .disabled(!model.state.enabled || model.checking || model.stopping)
                    }
                    if model.stopping { ProgressView().controlSize(.small); Text("正在急停…").font(.caption) }
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .background(statusColor.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(statusColor.opacity(0.18), lineWidth: 1))

            EqualHeightRow(minimumHeight: 144) {
                card("代理与隧道", icon: "network") {
                    Text(model.networkStatus.summary).font(.system(size: 14, weight: .medium)).foregroundStyle(networkColor)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.networkGuidance)
                        .font(.caption).foregroundStyle(.secondary)
                }
                card("当前出口", icon: "globe.asia.australia") {
                    if let observation = model.currentObservation {
                        Text(observation.ip).font(.system(size: 17, weight: .medium, design: .monospaced))
                            .foregroundStyle(exitColor).textSelection(.enabled)
                        Text("地区 \(observation.country)  /  目标 \(model.state.settings.country)").font(.caption).foregroundStyle(exitColor)
                        Text(exitDetail).font(.caption).foregroundStyle(exitColor).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("暂时无法确认").font(.system(size: 16, weight: .medium)).foregroundStyle(.orange)
                        Text("网络超时不会关闭正在运行的 Claude。").font(.caption).foregroundStyle(.secondary)
                    }
                    if let checked = model.lastChecked {
                        Text("最近检查 \(checked.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            card("进程检查", icon: "app.badge.checkmark") {
                Text(model.processStatus.summary)
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(processColor).fixedSize(horizontal: false, vertical: true)
                Text("仅监测当前用户的 Claude Desktop / Code。其他软件的 Node 进程不会阻断检查；网络异常时终止已核实的 Claude 目标，少数目标无法核实时单独提示。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("受保护的启动", icon: "play.circle") {
                HStack(spacing: 12) {
                    Button { model.launchDesktop() } label: { Label("启动 Claude Desktop", systemImage: "macwindow") }
                        .disabled(!model.state.enabled || model.state.lockedReason != nil || !model.state.settings.protectDesktop || model.checking)
                    Button { model.launchCLI() } label: { Label("启动 Claude Code", systemImage: "terminal") }
                        .disabled(!model.state.enabled || model.state.lockedReason != nil || !model.state.settings.protectCLI || model.checking)
                }
                if model.state.settings.protectDesktop {
                    installationStatus("Claude Desktop", available: model.desktopAvailable)
                }
                if model.state.settings.protectCLI {
                    installationStatus("Claude Code", available: model.cliAvailable)
                }
                Text("每次启动前重新检查网络、出口与进程状态，终端执行前再次校验。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Label("进程级保护存在检测窗口；出口探针不代表所有域名或 IPv6 路径都已验证。", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func installationStatus(_ name: String, available: Bool?) -> some View {
        Group {
            if let available {
                Label(available ? "\(name)：已找到安装入口" : "\(name)：未找到安装入口，无法受管启动",
                      systemImage: available ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(available ? Color.green : .red)
            } else {
                Label("\(name)：正在检查安装入口…", systemImage: "clock").foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    private var settings: some View {
        Group {
            card("目标地区", icon: "globe") {
                HStack {
                    Text("国家 / 地区代码").frame(width: 125, alignment: .leading)
                    TextField("JP", text: $draft.country).textFieldStyle(.roundedBorder).frame(width: 80)
                        .onChange(of: draft.country) { draft.country = $0.uppercased() }
                    Menu("常用地区") {
                        ForEach(["JP", "US", "SG", "GB", "DE", "CA", "AU", "KR", "TW"], id: \.self) { code in
                            Button(code) { draft.country = code }
                        }
                    }.frame(width: 110)
                }
                Text("与参考项目一致：使用 Cloudflare trace 返回的地区。地区定位可能有误差，不代表 Claude 的地区判断。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            card("网络路径自动识别", icon: "network") {
                Text("支持将系统流量接入隧道的 VPN / TUN，以及 macOS 静态 HTTPS 代理。无需选择客户端或填写其配置路径。")
                    .font(.system(size: 13))
                Text("PAC、仅 SOCKS 和无法确认的配置会阻止新的受管启动。系统代理模式下，Claude Code 需从本应用启动以继承检测到的代理。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            card("指定出口 IP", icon: "pin") {
                Toggle("启用严格 IP 匹配", isOn: $draft.pinEnabled)
                HStack {
                    TextField("例如 203.0.113.10（请填写你的实际公网 IP）", text: $draft.pinnedIP)
                        .textFieldStyle(.roundedBorder).disabled(!draft.pinEnabled)
                    Button("使用当前出口") {
                        if let observation = model.currentObservation {
                            draft.pinnedIP = observation.ip
                            draft.pinEnabled = true
                        }
                    }.disabled(model.currentObservation == nil || Date().timeIntervalSince(model.currentObservation?.timestamp ?? .distantPast) > 25)
                }
                Text("留在未启用状态时，同地区 IP 变化只提醒。启用后地址必须一致，自动检测不会覆盖这里的设置。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            card("保护对象", icon: "app.badge.checkmark") {
                Toggle("Claude Desktop", isOn: $draft.protectDesktop)
                Toggle("Claude Code", isOn: $draft.protectCLI)
                Text("仅处理当前用户匹配到的 Claude 进程。锁定期间从其他入口启动，也会在巡检后终止。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            card("安装位置（可选）", icon: "folder") {
                Text("默认自动发现安装位置；自定义目录、命令别名或特殊版本管理器可填写路径。监测与启动使用相同的发现结果。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Claude Desktop .app 路径，留空自动发现", text: $draft.desktopApplicationPath)
                    .textFieldStyle(.roundedBorder)
                TextField("Claude Code 可执行命令路径，留空自动发现", text: $draft.cliExecutablePath)
                    .textFieldStyle(.roundedBorder)
                Text("Desktop 会核对应用标识；CLI 路径仅填写可信的 Claude 安装入口。支持绝对路径和 ~/。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("保存并重新检查") { model.saveSettings(draft) }.buttonStyle(.borderedProminent)
                    .disabled(draft.validationError != nil || model.stopping)
                if let error = draft.validationError { Text(error).font(.caption).foregroundStyle(.orange) }
                Spacer()
            }
            Text("修改规则不会解除已有锁定。启动或解锁时若无法确认出口，门禁保持关闭。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var tests: some View {
        Group {
            card("安全模拟演练", icon: "testtube.2") {
                Text("使用独立的模拟状态，验证与真实保护相同的判定逻辑。不会关闭任何进程，也不会更改真实锁定。")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(["网络超时", "地区漂移", "IP 不匹配", "代理退出"], id: \.self) { scenario in
                        Button { model.simulate(scenario) } label: {
                            Label(scenario, systemImage: "play.circle").frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                    }
                }
                if !model.simulationOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(model.simulationOutput.enumerated()), id: \.offset) { entry in
                            Text(entry.element).font(.system(size: 12, design: .monospaced))
                        }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            card("真实急停测试", icon: "exclamationmark.shield") {
                Text("关闭选中的真实 Claude 进程并进入锁定。用于验证进程识别、终止权限和手动恢复，不验证真实网络故障。")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Button("测试真实急停…", role: .destructive) { confirmRealTest = true }
                    .disabled(!model.state.enabled || model.stopping)
                if !model.state.enabled { Text("先在保护概览中启用保护。").font(.caption).foregroundStyle(.secondary) }
            }
            card("手动验收顺序", icon: "list.number") {
                Text("1. 先演练网络超时，确认结果为保留运行。\n2. 演练地区漂移与 IP 不匹配，确认锁定保持。\n3. 保存工作后执行真实急停测试。\n4. 返回概览，检查并解锁，再通过门禁启动。")
                    .font(.system(size: 13)).lineSpacing(7)
            }
        }
    }

    private var activity: some View {
        card("最近 200 条事件", icon: "clock") {
            ForEach(model.events) { event in
                HStack(alignment: .top, spacing: 18) {
                    Text(event.time.formatted(date: .omitted, time: .standard))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                    Text(event.text).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.padding(.vertical, 6)
                if event.id != model.events.last?.id { Divider() }
            }
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16, height: 16)
                Text(title)
            }.font(.system(size: 13, weight: .semibold)).accessibilityElement(children: .combine)
            content()
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
