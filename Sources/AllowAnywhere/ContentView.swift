import SwiftUI
import AppKit

// MARK: - Small reusable pieces

private struct StepRow: View {
    let number: Int
    let done: Bool
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            ZStack {
                Circle()
                    .fill(done ? Color.accentColor : Color.secondary.opacity(0.22))
                    .frame(width: 20, height: 20)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(number)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Banner: View {
    let symbol: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 1)
        )
    }
}

private struct PrimaryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.82 : 1.0))
            )
            .shadow(color: Color.accentColor.opacity(configuration.isPressed ? 0.0 : 0.28), radius: 7, x: 0, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct UpdateFooterButtons: View {
    @ObservedObject var updater: UpdateManager

    var body: some View {
        Button {
            updater.checkForUpdates()
        } label: {
            Label(updater.checkTitle, systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: 11.5))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(updater.isWorking)
        .help(L("从 GitHub 检查新版本并下载安装（会联网）", "Check GitHub for a newer version and install it (uses the network)"))

        Button {
            updater.openHomePage()
        } label: {
            Label(L("项目主页", "Project Page"), systemImage: "house")
                .font(.system(size: 11.5))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("https://github.com/\(UpdateConfig.repo)")
    }
}

// MARK: - Main view

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var showLog = false

    private let panelWidth: CGFloat = 480
    private let panelHeight: CGFloat = 560

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            statusCard
            actionArea
            Spacer(minLength: 0)
            footnoteArea
            footer
        }
        .padding(22)
        .frame(width: panelWidth, height: panelHeight, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 13) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("允许任何来源", "Allow Anywhere"))
                    .font(.system(size: 20, weight: .bold))
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            refreshButton
        }
    }

    private var headerSubtitle: String {
        let osText = "macOS \(state.profile.osVersion)（\(HostInfo.osBuild)）"
        switch state.profile.flow {
        case .legacyDirect:
            return "\(osText) · " + L("经典流程：一键切换", "Legacy flow: one-click toggle")
        case .settingsConfirmation:
            return "\(osText) · " + L("新流程：需在系统设置中确认", "Modern flow: confirm in System Settings")
        }
    }

    private var refreshButton: some View {
        Group {
            if state.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 26, height: 26)
            } else {
                Button {
                    state.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help(L("重新检测当前状态", "Re-check the current state"))
            }
        }
    }

    // MARK: Status card

    private var statusInfo: (symbol: String, tint: Color, title: String, subtitle: String) {
        guard let probe = state.probe else {
            return ("hourglass", .secondary, L("正在检测当前状态…", "Checking the current state…"), "")
        }
        switch probe.state {
        case .disabled:
            return (
                "checkmark.shield.fill",
                .green,
                L("「任何来源」已开启", "\"Anywhere\" is on"),
                L("系统当前不会拦截未签名或未公证的 App。", "Apps that are unsigned or not notarized are currently allowed to run.")
            )
        case .enabled:
            if probe.optionAvailable == false {
                return (
                    "shield.lefthalf.filled",
                    .blue,
                    L("「任何来源」未开启", "\"Anywhere\" is off"),
                    L("当前为默认安全设置；「任何来源」选项尚未解锁。", "Default security is active; the Anywhere option is not revealed yet.")
                )
            }
            return (
                "shield.lefthalf.filled",
                .blue,
                L("「任何来源」未开启", "\"Anywhere\" is off"),
                L("当前为默认安全设置：App Store 与已认可的开发者。", "Default security is active: App Store and identified developers.")
            )
        case .unknown(let raw):
            return (
                "questionmark.circle.fill",
                .orange,
                L("无法读取当前状态", "Unable to read the current state"),
                raw
            )
        }
    }

    private var statusCard: some View {
        let info = statusInfo
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(info.tint.opacity(0.15))
                    .frame(width: 42, height: 42)
                Image(systemName: info.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(info.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.system(size: 14.5, weight: .semibold))
                if !info.subtitle.isEmpty {
                    Text(info.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: Actions

    @ViewBuilder
    private var actionArea: some View {
        switch state.phase {
        case .waitingInSettings:
            waitingCard

        case .working(let message):
            workingCard(message)

        case .completed(let message):
            Banner(symbol: "checkmark.circle.fill", tint: .green, text: message)
            callToAction

        case .failed(let message):
            Banner(symbol: "exclamationmark.triangle.fill", tint: .orange, text: message)
            callToAction

        case .idle:
            callToAction
        }
    }

    @ViewBuilder
    private var callToAction: some View {
        if let probe = state.probe, probe.state == .disabled {
            anywhereOnActions
        } else if let probe = state.probe, probe.state == .enabled {
            anywhereOffActions
        } else if state.probe == nil {
            EmptyView()
        } else {
            Button {
                state.refresh()
            } label: {
                Text(L("重新检测", "Re-check"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private var anywhereOffActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                state.turnOffAnywhere()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(L("开启「任何来源」", "Turn On \"Anywhere\""))
                }
            }
            .buttonStyle(PrimaryActionButtonStyle())

            Text(primaryCaption)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var primaryCaption: String {
        switch state.profile.flow {
        case .legacyDirect:
            return L("会弹出系统管理员验证窗口，输入登录密码（若系统提供触控 ID 也可直接用指纹）。此操作会全局关闭 Gatekeeper 检查；用完关闭窗口即完全退出。",
                     "macOS will ask for administrator authorization (password, or Touch ID where offered). This turns Gatekeeper off globally. Close the window when you are done to quit completely.")
        case .settingsConfirmation:
            return L("将自动打开「系统设置 › 隐私与安全性」，再按提示选择「任何来源」并用触控 ID 确认。成功后结果会留在窗口里，关闭窗口即完全退出。",
                     "This opens System Settings › Privacy & Security; choose Anywhere and confirm with Touch ID. The result stays on screen; close the window to quit completely.")
        }
    }

    private var anywhereOnActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    state.restoreDefault()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 12, weight: .medium))
                        Text(L("恢复默认安全设置", "Restore Default Security"))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            Text(L("装完需要的 App 后，建议切回默认设置，让 Gatekeeper 继续保护这台 Mac。关闭窗口即完全退出，不留后台。",
                   "After installing what you need, it is best to switch back so Gatekeeper protects this Mac again. Closing the window quits completely."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var waitingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "gearshape.2.fill")
                    .foregroundStyle(Color.accentColor)
                Text(L("还差一步：在系统设置中确认", "One more step: confirm in System Settings"))
                    .font(.system(size: 13.5, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 7) {
                StepRow(number: 1, done: true, text: L("已打开「系统设置 › 隐私与安全性」", "System Settings › Privacy & Security is open"))
                StepRow(number: 2, done: false, text: L("在「安全性」区域点开「允许从以下位置下载的应用程序」，选择「任何来源」",
                                                        "Under Security, open the \"Allow applications from\" menu and choose \"Anywhere\""))
                StepRow(number: 3, done: false, text: L("按提示用触控 ID（或密码）验证，再点「允许从任何来源」确认",
                                                        "Authenticate with Touch ID (or password), then confirm \"Allow From Anywhere\""))
            }

            HStack(spacing: 10) {
                Button {
                    state.openSettingsPane()
                } label: {
                    Text(L("重新打开系统设置", "Open System Settings Again"))
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L("正在自动检测…", "Watching for the change…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Text(L("确认成功后，本窗口会自动更新为「已开启」并停在这里，不会自己退出。\n提示：不同系统版本中该下拉菜单的措辞略有差异，认准带「任何来源」的那一项即可。",
                   "Once confirmed, this window updates to \"on\" and stays open; it never quits on its own.\nTip: the exact menu wording varies slightly between macOS releases; pick the entry that contains \"Anywhere\"."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    private func workingCard(_ message: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(.system(size: 13))
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: Footnote & footer

    private var footnoteArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Text(footnoteCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L("仅调用系统自带的 spctl；不会关闭 SIP，不安装常驻后台进程。点左上角红色关闭按钮即完全退出。",
                   "Uses only the built-in spctl; SIP stays on and no background helper is installed. Click the red close button to quit completely."))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footnoteCommand: String {
        if state.probe?.state == .disabled {
            return L("恢复将执行：", "Restore will run: ") + state.profile.turnOnCommand.displayString
        }
        let suffix: String
        if state.profile.flow == .settingsConfirmation {
            suffix = L("（仅解锁选项）", " (reveal only)")
        } else {
            suffix = ""
        }
        return L("将执行：", "Will run: ") + state.profile.turnOffCommand.displayString + suffix
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                state.copyDiagnosticsToPasteboard()
            } label: {
                Label(L("复制诊断信息", "Copy Diagnostics"), systemImage: "doc.on.doc")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            Button {
                showLog.toggle()
            } label: {
                Label(L("运行日志", "Log"), systemImage: "text.alignleft")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .popover(isPresented: $showLog, arrowEdge: .top) {
                logPopover
            }

            UpdateFooterButtons(updater: state.updater)

            Spacer(minLength: 0)

            Text("v\(AppInfo.version)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }

    private var logPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("运行日志", "Run Log"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(state.logLines.joined(separator: "\n"), forType: .string)
                } label: {
                    Label(L("复制", "Copy"), systemImage: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(state.logLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 430, height: 240)
    }
}
