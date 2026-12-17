import Foundation
import AppKit
import SwiftUI

final class AppState: ObservableObject {

    let profile: VersionProfile
    let service: any GatekeeperServicing
    let updater: UpdateManager

    @Published var probe: GatekeeperProbe?
    @Published var phase: WorkflowPhase = .idle
    @Published var logLines: [String] = []
    @Published var isRefreshing = false

    private var pollTimer: Timer?
    private let workQueue = DispatchQueue(label: "io.github.zyding123.allowanywhere.work", qos: .userInitiated)
    private let maxLogLines = 200

    init(
        profile: VersionProfile = VersionProfile(osVersion: HostInfo.osVersion),
        service: (any GatekeeperServicing)? = nil,
        autoProbe: Bool = true
    ) {
        self.profile = profile
        self.service = service ?? GatekeeperService(profile: profile)
        self.updater = UpdateManager()
        self.updater.logHandler = { [weak self] message in self?.log("更新：\(message)") }
        log("启动：macOS \(profile.osVersion)（\(HostInfo.osBuild)）· \(HostInfo.architecture) · flow=\(profile.flow.rawValue)")
        if autoProbe {
            refresh()
        }
    }

    // MARK: - Logging

    func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        logLines.append(line)
        if logLines.count > maxLogLines {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
    }

    // MARK: - Status

    /// Read-only probe; safe to call at any time.
    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = self.service.probe()
            DispatchQueue.main.async {
                self.isRefreshing = false
                self.probe = result
                let optionText = result.optionAvailable.map { "，选项可用=\($0)" } ?? ""
                self.log("检测：状态=\(result.state.label)\(optionText)")
                if self.phase == .waitingInSettings, OneShotAction.turnOffAnywhere.reachedTarget(result.state) {
                    self.finishWaitingSuccess()
                }
            }
        }
    }

    // MARK: - Action 1: turn "Anywhere" on

    func turnOffAnywhere() {
        if phase == .waitingInSettings {
            openSettingsPane()
            return
        }
        if case .working = phase { return }

        switch profile.flow {
        case .legacyDirect:
            phase = .working(L("等待管理员授权…", "Waiting for administrator authorization…"))
            log("执行：\(profile.turnOffCommand.displayString)（管理员）")
            // Let SwiftUI render the working state before the modal authorization dialog appears.
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let result = self.service.turnOffWithAdministrator()
                self.handlePrivilegedResult(
                    result,
                    action: .turnOffAnywhere,
                    success: L("已开启「任何来源」。关闭窗口即完全退出，不留后台进程。",
                               "\"Anywhere\" is on. Close the window to quit completely."),
                    mismatch: L("命令已执行，但系统状态没有变化。请点击「复制诊断信息」查看详情。",
                                "The command ran but the system state did not change. Copy diagnostics for details.")
                )
            }

        case .settingsConfirmation:
            startReveal()
        }
    }

    /// macOS 15+: reveal the "Anywhere" option, open System Settings, and watch
    /// until the user confirms there. The result stays on screen afterwards;
    /// nothing quits on its own (see AppBehavior.autoQuitAfterSuccess).
    private func startReveal() {
        phase = .working(L("正在解锁「任何来源」选项…", "Revealing the Anywhere option…"))
        log("执行：\(profile.turnOffCommand.displayString)（先以普通权限尝试，必要时再请求管理员授权）")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let outcome = self.service.revealAnywhereOption()
            if !outcome.output.isEmpty {
                self.log("输出：\(outcome.output)")
            }
            if outcome.escalated {
                self.log("已通过管理员授权重新执行")
            }
            guard outcome.ok else {
                self.phase = .failed(L("无法解锁「任何来源」选项。请点击「复制诊断信息」查看详情。",
                                       "Could not reveal the Anywhere option. Copy diagnostics for details."))
                self.refresh()
                return
            }
            self.probe = self.service.probe()
            self.enterWaitingPhase()
        }
    }

    private func enterWaitingPhase() {
        phase = .waitingInSettings
        log("打开系统设置 → 隐私与安全性")
        if !service.openSettingsPane() {
            log("无法自动打开系统设置，请手动打开")
        }
        startPolling()
    }

    private func finishWaitingSuccess() {
        stopPolling()
        log("检测到「任何来源」已开启，操作成功")
        phase = .completed(L("已开启「任何来源」。关闭窗口即完全退出，不留后台进程。",
                             "\"Anywhere\" is on. Close the window to quit completely."))
    }

    // MARK: - Action 2: restore the default security setting

    func restoreDefault() {
        if case .working = phase { return }
        stopPolling()
        phase = .working(L("正在恢复默认安全设置…", "Restoring the default security setting…"))
        log("执行：\(profile.turnOnCommand.displayString)（管理员）")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let result = self.service.restoreDefaultWithAdministrator()
            self.handlePrivilegedResult(
                result,
                action: .restoreDefault,
                success: L("已恢复默认安全设置。关闭窗口即完全退出，不留后台进程。",
                           "Default security restored. Close the window to quit completely."),
                mismatch: self.profile.flow == .settingsConfirmation
                    ? L("命令已执行，但系统仍显示「任何来源」开启。请在系统设置 → 隐私与安全性中手动切回。",
                        "The command ran but Gatekeeper still reports assessments disabled. Switch back manually in System Settings.")
                    : L("命令已执行，但系统状态没有变化。请点击「复制诊断信息」查看详情。",
                        "The command ran but the state did not change. Copy diagnostics for details.")
            )
        }
    }

    // MARK: - Verification

    private func handlePrivilegedResult(
        _ result: Result<String, PrivilegedError>,
        action: OneShotAction,
        success: String,
        mismatch: String
    ) {
        switch result {
        case .failure(let error):
            log("失败：\(error.displayText)")
            if error == .cancelled {
                phase = .idle
            } else {
                phase = .failed(error.displayText)
            }
            refresh()
        case .success(let output):
            if !output.isEmpty {
                log("输出：\(output)")
            }
            log("命令完成，正在验证状态…")
            verify(action: action, success: success, mismatch: mismatch)
        }
    }

    private func verify(action: OneShotAction, success: String, mismatch: String) {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = self.service.probe()
            DispatchQueue.main.async {
                self.isRefreshing = false
                self.probe = result
                self.log("验证：状态=\(result.state.label)")
                if action.reachedTarget(result.state) {
                    self.stopPolling()
                    self.phase = .completed(success)
                } else {
                    self.phase = .failed(mismatch)
                    if action == .restoreDefault, self.profile.flow == .settingsConfirmation {
                        _ = self.service.openSettingsPane()
                    }
                }
            }
        }
    }

    // MARK: - Waiting-room polling (macOS 15+)

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.pollOnce()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollOnce() {
        guard phase == .waitingInSettings, !isRefreshing else { return }
        isRefreshing = true
        workQueue.async { [weak self] in
            guard let self = self else { return }
            let result = self.service.probe()
            DispatchQueue.main.async {
                self.isRefreshing = false
                guard self.phase == .waitingInSettings else { return }
                let previous = self.probe
                self.probe = result
                if let previous = previous, previous.state != result.state {
                    self.log("状态变化：\(previous.state.label) → \(result.state.label)")
                }
                if OneShotAction.turnOffAnywhere.reachedTarget(result.state) {
                    self.finishWaitingSuccess()
                }
            }
        }
    }

    // MARK: - Lifecycle

    /// Called when the window is closing: stop polling and background work
    /// cleanly. The process itself is terminated via the last-window-closed path.
    func shutdown() {
        stopPolling()
        log("窗口关闭：停止检测并退出进程")
    }

    // MARK: - Misc

    func openSettingsPane() {
        log("请求打开系统设置（隐私与安全性）")
        if !service.openSettingsPane() {
            log("无法打开系统设置，请手动打开：系统设置 → 隐私与安全性")
        }
    }

    /// Runs a fresh probe so the copied report reflects the latest state.
    func diagnosticsText() -> String {
        let fresh = service.probe()
        let report = Diagnostics.report(profile: profile, probe: fresh)
        return Diagnostics.text(report: report)
    }

    func copyDiagnosticsToPasteboard() {
        let text = diagnosticsText()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        log("已复制诊断信息到剪贴板")
    }
}
