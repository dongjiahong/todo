import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var store: NavigatorStore
    @State private var copiedCode = false
    @State private var pairTarget: DiscoveredPeer?
    @State private var manualIP = ""
    @State private var pairCode = ""
    @State private var busyMsg: String?
    @State private var resultMsg: String?
    @State private var errorMsg: String?

    // Cloudflare R2 / S3 Cloud Sync form state
    @State private var cloudConfig = CloudSyncConfig()
    @State private var cloudBusyMsg: String?
    @State private var cloudResultMsg: String?
    @State private var cloudErrorMsg: String?
    @State private var cloudLoaded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("TODO 设置")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button {
                    store.showSettings = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 10)

            TabView(selection: $store.settingsTab) {
                generalTab
                    .tabItem { Label("通用与通知", systemImage: "bell.badge") }
                    .tag(SettingsTab.general)

                syncTab
                    .tabItem { Label("局域网同步", systemImage: "wifi") }
                    .tag(SettingsTab.sync)

                cloudTab
                    .tabItem { Label("云同步", systemImage: "icloud") }
                    .tag(SettingsTab.cloud)

                dataTab
                    .tabItem { Label("数据与备份", systemImage: "externaldrive") }
                    .tag(SettingsTab.data)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(width: 560, height: 560)
        .onAppear {
            store.refreshNotificationStatus()
            store.refreshSyncStatus()
            if !cloudLoaded {
                cloudConfig = store.loadCloudSyncConfig()
                cloudLoaded = true
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section("系统通知权限与提醒") {
                HStack {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(notificationDotColor)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("通知权限状态：\(store.notificationState.label)")
                                .font(.system(size: 13, weight: .medium))
                            Text("开启后，即使退出 TODO，到期任务也会准时弹窗并支持一键完成或推迟。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()

                    HStack(spacing: 6) {
                        if store.notificationState == .unknown {
                            Button("请求授权") {
                                store.requestNotificationPermission()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else if store.notificationState == .authorized {
                            Button("发送测试") {
                                store.sendTestNotification()
                            }
                            .controlSize(.small)
                        }

                        Button("系统设置") {
                            store.openSystemNotificationSettings()
                        }
                        .controlSize(.small)
                    }
                }

                Picker("提前提醒", selection: $store.leadReminderMinutes) {
                    Text("仅准点提醒").tag(0)
                    Text("提前 15 分钟").tag(15)
                    Text("提前 30 分钟").tag(30)
                    Text("提前 1 小时").tag(60)
                }
            }

            Section("外观") {
                Picker("主题模式", selection: $store.appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("快捷键") {
                shortcutRow("快速新建提醒", keys: "⌘ N")
                shortcutRow("新建子任务", keys: "⇧ ⌘ N")
                shortcutRow("新建列表", keys: "⌘ L")
                shortcutRow("选中项勾选完成", keys: "Space")
                shortcutRow("编辑标题切到备注", keys: "Tab")
                shortcutRow("删除提醒事项", keys: "⌘ ⌫ / ⌫")
                shortcutRow("撤销最近操作", keys: "⌘ Z")
                shortcutRow("缩进 / 减少缩进子任务", keys: "⌘ ] / ⌘ [")
                shortcutRow("粘贴图片到当前提醒", keys: "⇧ ⌘ V")
                shortcutRow("聚焦全局搜索", keys: "⌘ F")
                shortcutRow("打开命令面板", keys: "⌘ K")
                shortcutRow("打开设置", keys: "⌘ ,")
            }

            Section("关于") {
                LabeledContent("应用名称", value: "TODO")
                LabeledContent("版本", value: "\(appVersionText) (Native SwiftUI + Go Core)")
            }
        }
        .formStyle(.grouped)
    }

    private var appVersionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private var notificationDotColor: Color {
        switch store.notificationState {
        case .authorized: return NavTheme.successGreen
        case .denied: return NavTheme.danger
        case .unknown: return NavTheme.flaggedOrange
        case .unsupported: return .gray
        }
    }

    // MARK: - TradeFlow-Style Symmetric LAN Sync Tab

    private var syncTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Local Device Card + Generate Pairing Code
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        HStack(spacing: 7) {
                            Image(systemName: "wifi")
                                .foregroundStyle(store.syncStatus.running ? NavTheme.successGreen : .secondary)
                            Text("WiFi 局域网同步（macOS ⇄ Android）")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        Spacer()
                        Text(store.syncStatus.running ? "UDP + HTTP 运行中" : "未启动")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(store.syncStatus.running ? NavTheme.successGreen : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                (store.syncStatus.running ? NavTheme.successGreen : Color.gray).opacity(0.13),
                                in: Capsule()
                            )
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.syncStatus.deviceName.isEmpty ? "Mac 桌面端" : store.syncStatus.deviceName)
                                .font(.system(size: 13, weight: .semibold))
                            Text(store.syncStatus.address.isEmpty ? "未检测到局域网 IP" : store.syncStatus.address)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            errorMsg = nil
                            store.generatePairingCode()
                        } label: {
                            Label("生成配对码", systemImage: "key.fill")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if let code = store.syncStatus.activePairingCode, !code.isEmpty {
                        HStack {
                            Text("在另一台设备输入 6 位配对码（5 分钟有效）：")
                                .font(.system(size: 11.5))
                                .foregroundStyle(NavTheme.accentBlue)
                            Spacer()
                            Text(code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code)
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                            Button(copiedCode ? "已复制" : "复制") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                                copiedCode = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCode = false }
                            }
                            .controlSize(.mini)
                        }
                        .padding(10)
                        .background(NavTheme.accentBlue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                // Status / Result / Error Banner
                if let busy = busyMsg {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.system(size: 12))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                if let ok = resultMsg {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(NavTheme.successGreen)
                        Text(ok).font(.system(size: 12)).foregroundStyle(NavTheme.successGreen)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NavTheme.successGreen.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                if let err = errorMsg {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(NavTheme.danger)
                        Text(err).font(.system(size: 12)).foregroundStyle(NavTheme.danger)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NavTheme.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                // Paired Devices
                VStack(alignment: .leading, spacing: 6) {
                    Text("已配对设备")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if store.syncStatus.pairedPeers.isEmpty {
                        Text("暂无已配对设备")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                                    .foregroundStyle(.quaternary)
                            )
                    } else {
                        ForEach(store.syncStatus.pairedPeers) { peer in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(peer.online ? NavTheme.successGreen : Color.gray.opacity(0.45))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.deviceName)
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text(peerSubtitle(peer))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    busyMsg = "正在同步 \(peer.deviceName)…"
                                    resultMsg = nil
                                    errorMsg = nil
                                    store.syncWithPeer(deviceID: peer.deviceId) { err in
                                        busyMsg = nil
                                        if let err {
                                            errorMsg = err
                                        } else {
                                            resultMsg = "已与 \(peer.deviceName) 完成同步"
                                        }
                                    }
                                } label: {
                                    Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 11.5))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(busyMsg != nil)

                                Button(role: .destructive) {
                                    store.deletePairedPeer(deviceID: peer.deviceId)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("解除配对")
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                // Discovered Devices (UDP)
                VStack(alignment: .leading, spacing: 6) {
                    Text("局域网发现的设备 (UDP)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if store.syncStatus.discoveredPeers.isEmpty {
                        Text("正在同一 Wi-Fi 下扫描其他 TODO 设备…")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                                    .foregroundStyle(.quaternary)
                            )
                    } else {
                        ForEach(store.syncStatus.discoveredPeers) { peer in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(NavTheme.successGreen)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.deviceName)
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text("\(peer.ip):\(peer.httpPort)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("配对") {
                                    pairTarget = peer
                                    errorMsg = nil
                                }
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                // Pair Confirm / Manual IP Input
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(pairTarget != nil
                             ? "与 \(pairTarget!.deviceName) (\(pairTarget!.ip)) 配对"
                             : "手动输入 IP 配对")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if pairTarget != nil {
                            Button("切换手动输入") { pairTarget = nil }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(NavTheme.accentBlue)
                        }
                    }

                    HStack(spacing: 8) {
                        if pairTarget == nil {
                            TextField("对方局域网 IP（如 192.168.1.20）", text: $manualIP)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        TextField("6位配对码", text: $pairCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 100)
                        Button("确认配对") {
                            submitPair()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(busyMsg != nil || pairCode.filter(\.isNumber).count != 6 || (pairTarget == nil && manualIP.trimmingCharacters(in: .whitespaces).isEmpty))
                    }
                }
            }
            .padding(12)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                store.refreshSyncStatus()
            }
        }
    }

    private func submitPair() {
        let ip = pairTarget?.ip ?? manualIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = pairTarget?.httpPort ?? 8787
        let digits = pairCode.filter(\.isNumber)
        busyMsg = "正在与 \(ip) 配对…"
        errorMsg = nil
        resultMsg = nil
        store.pairWithPeer(ip: ip, port: port, code: digits) { res in
            busyMsg = nil
            switch res {
            case .success(let peer):
                pairTarget = nil
                pairCode = ""
                manualIP = ""
                resultMsg = "已成功配对 \(peer.deviceName)，正在自动同步"
            case .failure(let err):
                errorMsg = err.localizedDescription
            }
        }
    }

    private func peerSubtitle(_ peer: PairedPeer) -> String {
        let addr = peer.lastIp.isEmpty ? "离线" : "\(peer.lastIp):\(peer.lastPort > 0 ? peer.lastPort : 8787)"
        if peer.lastSyncAt > 0 {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            let t = f.string(from: Date(timeIntervalSince1970: Double(peer.lastSyncAt) / 1000.0))
            return "\(addr) · 上次 \(t)"
        }
        return addr
    }

    // MARK: - Cloudflare R2 / S3 Cloud Sync Tab (LAN-first fallback)

    private var cloudTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Header & Enable Switch
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 7) {
                            Image(systemName: "icloud.and.arrow.up")
                                .foregroundStyle(cloudConfig.enabled ? NavTheme.accentBlue : .secondary)
                            Text("Cloudflare R2 / S3 增量云同步")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        Spacer()
                        Toggle("", isOn: $cloudConfig.enabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    Text("采用局域网优先策略：同 Wi-Fi 下毫秒级直连；当设备离线、切换外网或合盖休眠前，自动通过 R2 增量同步，不覆盖整库。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let cs = store.syncStatus.cloud, cs.enabled {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(cs.syncing ? NavTheme.accentBlue : (cs.lastError?.isEmpty == false ? NavTheme.danger : NavTheme.successGreen))
                                .frame(width: 7, height: 7)
                            Text(cloudStatusSummary(cs))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                // Status Banners
                if let busy = cloudBusyMsg {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.system(size: 12))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                if let ok = cloudResultMsg {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(NavTheme.successGreen)
                        Text(ok).font(.system(size: 12)).foregroundStyle(NavTheme.successGreen)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NavTheme.successGreen.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                if let err = cloudErrorMsg {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(NavTheme.danger)
                        Text(err).font(.system(size: 12)).foregroundStyle(NavTheme.danger)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NavTheme.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                // R2 Credentials Form
                VStack(alignment: .leading, spacing: 10) {
                    cloudFieldRow("Endpoint") {
                        TextField("https://<account_id>.r2.cloudflarestorage.com", text: $cloudConfig.endpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    HStack(spacing: 10) {
                        cloudFieldRow("Bucket") {
                            TextField("例如 my-sync-bucket", text: $cloudConfig.bucket)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        cloudFieldRow("路径前缀") {
                            TextField("todo", text: $cloudConfig.prefix)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        .frame(width: 140)
                    }
                    cloudFieldRow("Access Key ID") {
                        TextField("R2 API Token Access Key ID", text: $cloudConfig.accessKeyId)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    cloudFieldRow("Secret Access Key") {
                        SecureField("R2 API Token Secret Access Key", text: $cloudConfig.secretAccessKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    cloudFieldRow("端到端加密口令（选填，留空则不加密）") {
                        SecureField("所有设备需填写相同口令，上传前本地 AES-256-GCM 加密", text: $cloudConfig.passphrase)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }

                    Divider()
                        .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Toggle("使用代理连接云端（仅 Mac 端）", isOn: $cloudConfig.proxyEnabled)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text("支持 HTTP / SOCKS5")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        TextField("127.0.0.1:7890", text: $cloudConfig.proxyUrl)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .disabled(!cloudConfig.proxyEnabled)
                            .opacity(cloudConfig.proxyEnabled ? 1.0 : 0.6)
                    }
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                // Actions Bar
                HStack(spacing: 8) {
                    Button("测试连接") {
                        cloudBusyMsg = "正在校验 R2 读写权限…"
                        cloudResultMsg = nil
                        cloudErrorMsg = nil
                        store.testCloudSync(cloudConfig) { err in
                            cloudBusyMsg = nil
                            if let err {
                                cloudErrorMsg = err
                            } else {
                                cloudResultMsg = "连接成功，Bucket 读写权限正常"
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(cloudBusyMsg != nil)

                    Button("立即云同步") {
                        cloudBusyMsg = "正在与 R2 增量同步…"
                        cloudResultMsg = nil
                        cloudErrorMsg = nil
                        store.saveCloudSyncConfig(cloudConfig) { res in
                            switch res {
                            case .success(let saved):
                                cloudConfig = saved
                                store.syncCloudNow { err in
                                    cloudBusyMsg = nil
                                    if let err {
                                        cloudErrorMsg = err
                                    } else {
                                        cloudResultMsg = "已完成云端增量同步"
                                    }
                                }
                            case .failure(let err):
                                cloudBusyMsg = nil
                                cloudErrorMsg = err.localizedDescription
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(cloudBusyMsg != nil || !cloudConfig.enabled)

                    Spacer()

                    Button("复制配置") {
                        var exportCfg = cloudConfig
                        exportCfg.proxyEnabled = false
                        if let data = try? JSONEncoder().encode(exportCfg),
                           let str = String(data: data, encoding: .utf8) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(str, forType: .string)
                            cloudErrorMsg = nil
                            cloudResultMsg = "已复制 R2 配置 JSON，可直接粘贴到手机端"
                        }
                    }
                    .controlSize(.small)

                    Button("粘贴配置") {
                        if let raw = NSPasteboard.general.string(forType: .string),
                           let data = raw.data(using: .utf8),
                           let parsed = try? JSONDecoder().decode(CloudSyncConfig.self, from: data) {
                            cloudConfig = parsed
                            cloudErrorMsg = nil
                            cloudResultMsg = "已从剪贴板导入配置，请点击保存生效"
                        } else {
                            cloudResultMsg = nil
                            cloudErrorMsg = "剪贴板中没有有效的 R2 配置 JSON"
                        }
                    }
                    .controlSize(.small)

                    Button("保存配置") {
                        cloudBusyMsg = "正在保存配置…"
                        cloudResultMsg = nil
                        cloudErrorMsg = nil
                        store.saveCloudSyncConfig(cloudConfig) { res in
                            cloudBusyMsg = nil
                            switch res {
                            case .success(let saved):
                                cloudConfig = saved
                                cloudResultMsg = saved.enabled ? "配置已保存，已开启局域网优先 + R2 兜底同步" : "配置已保存（云同步当前已关闭）"
                            case .failure(let err):
                                cloudErrorMsg = err.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(cloudBusyMsg != nil)
                }
            }
            .padding(12)
        }
    }

    private func cloudFieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func cloudStatusSummary(_ cs: CloudSyncStatus) -> String {
        if cs.syncing { return "正在云端增量同步…" }
        if let err = cs.lastError, !err.isEmpty { return "上次失败：\(err)" }
        if cs.syncedAt > 0 {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            let t = f.string(from: Date(timeIntervalSince1970: Double(cs.syncedAt) / 1000.0))
            return "上次云端同步 \(t)"
        }
        return "已启用，等待离线或合盖时自动兜底同步"
    }

    private var dataTab: some View {
        Form {
            Section("导出与导入") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导出为 Markdown")
                        Text("包含所有自定义列表与已完成提醒及子任务")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("复制到剪贴板") {
                        store.copyMarkdownExport()
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("从剪贴板导入 JSON")
                        Text("按字段级时间戳安全合并，不会覆盖更新的记录")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("导入") {
                        if let raw = NSPasteboard.general.string(forType: .string), !raw.isEmpty {
                            store.importJSON(raw)
                        }
                    }
                }
            }

            Section("每日自动快照（最近 7 天）") {
                let snapshots = store.listSnapshots()
                if snapshots.isEmpty {
                    Text("暂无每日快照，应用每日启动时会自动备份到本地。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshots) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.dateLabel)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("\(snap.name) · \(snap.sizeText)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复") {
                                store.restoreSnapshot(snap)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("本地存储") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SQLite 数据库与每日快照")
                        Text(store.dataDirPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("在访达中打开") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirPath))
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}
