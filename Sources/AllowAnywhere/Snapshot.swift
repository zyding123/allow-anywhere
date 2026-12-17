import AppKit
import SwiftUI

/// Renders ContentView offscreen for every UI state so layout can be reviewed
/// without clicking through real system dialogs.
///
///     AllowAnywhere --snapshot <output-directory>
enum Snapshot {

    private struct Scenario {
        let name: String
        let profile: VersionProfile
        let dark: Bool
        let configure: (AppState) -> Void
    }

    private static func probe(_ state: GatekeeperState, option: Bool?, optionRaw: String? = nil) -> GatekeeperProbe {
        switch state {
        case .disabled:
            return GatekeeperProbe(
                state: .disabled,
                stateRaw: "assessments disabled",
                stateExitCode: 1,
                optionAvailable: option,
                optionRaw: optionRaw ?? "The option to globally disable the assessment system is currently available in System Settings.",
                optionExitCode: option == nil ? nil : 0
            )
        case .enabled:
            return GatekeeperProbe(
                state: .enabled,
                stateRaw: "assessments enabled",
                stateExitCode: 0,
                optionAvailable: option,
                optionRaw: optionRaw ?? (option == false
                    ? "The option to globally disable the assessment system is currently not available in System Settings."
                    : "The option to globally disable the assessment system is currently available in System Settings."),
                optionExitCode: option == nil ? nil : 0
            )
        case .unknown(let raw):
            return GatekeeperProbe(state: .unknown(raw), stateRaw: raw, stateExitCode: 1, optionAvailable: nil, optionRaw: nil, optionExitCode: nil)
        }
    }

    static func run(outputDirectory: String) -> Int32 {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)
        } catch {
            fputs("Cannot create \(outputDirectory): \(error)\n", stderr)
            return 1
        }

        let modern27 = VersionProfile(osVersion: OSVersion(major: 27, minor: 3))
        let legacy14 = VersionProfile(osVersion: OSVersion(major: 14, minor: 6))

        let scenarios: [Scenario] = [
            Scenario(name: "01_modern_off_light", profile: modern27, dark: false) { state in
                state.probe = probe(.enabled, option: false)
                state.phase = .idle
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:01] 检测：状态=enabled，选项可用=false"
                ]
            },
            Scenario(name: "02_modern_off_dark", profile: modern27, dark: true) { state in
                state.probe = probe(.enabled, option: false)
                state.phase = .idle
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:01] 检测：状态=enabled，选项可用=false"
                ]
            },
            Scenario(name: "03_modern_waiting_light", profile: modern27, dark: false) { state in
                state.probe = probe(.enabled, option: true)
                state.phase = .waitingInSettings
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:01] 检测：状态=enabled，选项可用=false",
                    "[11:20:07] 执行：/usr/sbin/spctl --global-disable（先以普通权限尝试，必要时再请求管理员授权）",
                    "[11:20:07] 输出：Globally disabling the assessment system needs to be confirmed in System Settings.",
                    "[11:20:07] 打开系统设置 → 隐私与安全性"
                ]
            },
            Scenario(name: "04_modern_waiting_dark", profile: modern27, dark: true) { state in
                state.probe = probe(.enabled, option: true)
                state.phase = .waitingInSettings
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:01] 检测：状态=enabled，选项可用=false",
                    "[11:20:07] 执行：/usr/sbin/spctl --global-disable（先以普通权限尝试，必要时再请求管理员授权）",
                    "[11:20:07] 输出：Globally disabling the assessment system needs to be confirmed in System Settings.",
                    "[11:20:07] 打开系统设置 → 隐私与安全性"
                ]
            },
            Scenario(name: "05_modern_on_light", profile: modern27, dark: false) { state in
                state.probe = probe(.disabled, option: true)
                state.phase = .completed("已开启「任何来源」。关闭窗口即完全退出，不留后台进程。")
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:07] 检测：状态=enabled，选项可用=false",
                    "[11:20:07] 执行：/usr/sbin/spctl --global-disable（先以普通权限尝试，必要时再请求管理员授权）",
                    "[11:20:07] 打开系统设置 → 隐私与安全性",
                    "[11:20:25] 状态变化：enabled → disabled",
                    "[11:20:25] 检测到「任何来源」已开启，操作成功"
                ]
            },
            Scenario(name: "06_legacy_off_light", profile: legacy14, dark: false) { state in
                state.probe = probe(.enabled, option: nil)
                state.phase = .idle
                state.logLines = [
                    "[11:20:01] 启动：macOS 14.6（23G93）· arm64 · flow=legacyDirect",
                    "[11:20:01] 检测：状态=enabled"
                ]
            },
            Scenario(name: "07_failed_dark", profile: modern27, dark: true) { state in
                state.probe = probe(.disabled, option: true)
                state.phase = .failed("命令已执行，但系统仍显示「任何来源」开启。请在系统设置 → 隐私与安全性中手动切回。")
                state.logLines = [
                    "[11:20:01] 启动：macOS 27.3（26C60）· arm64 · flow=settingsConfirmation",
                    "[11:20:30] 执行：/usr/sbin/spctl --global-enable（管理员）",
                    "[11:20:36] 命令完成，正在验证状态…",
                    "[11:20:36] 验证：状态=disabled"
                ]
            }
        ]

        var failures = 0
        for scenario in scenarios {
            let state = AppState(profile: scenario.profile, autoProbe: false)
            scenario.configure(state)
            let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent(scenario.name + ".png")
            if render(state: state, size: NSSize(width: 480, height: 560), dark: scenario.dark, to: url) {
                print("wrote \(url.path)")
            } else {
                failures += 1
                fputs("failed to render \(scenario.name)\n", stderr)
            }
        }
        return failures == 0 ? 0 : 1
    }

    private static func render(state: AppState, size: NSSize, dark: Bool, to url: URL) -> Bool {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = ContentView().environmentObject(state)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance
        hosting.wantsLayer = true

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return false }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url)
            window.orderOut(nil)
            return true
        } catch {
            window.orderOut(nil)
            return false
        }
    }
}
