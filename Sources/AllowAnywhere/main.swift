import Foundation
import AppKit

func printUsage() {
    let usage = """
    \(AppInfo.name) \(AppInfo.version) — \(L("一键开启或恢复 macOS「任何来源」", "toggle macOS \"Allow applications from Anywhere\""))

    \(L("用法", "Usage")):
      AllowAnywhere                        \(L("启动图形界面（关闭窗口即完全退出）", "launch the GUI (closing the window quits completely)"))
      AllowAnywhere --diagnose [--json]    \(L("只读检测：系统版本、执行策略、当前 Gatekeeper 状态", "read-only report: OS version, strategy, Gatekeeper state"))
      AllowAnywhere --self-test            \(L("运行内置单元测试（不会修改系统）", "run built-in unit tests (no system changes)"))
      AllowAnywhere --close-test           \(L("验证「关闭窗口 → 进程完全退出」（离屏窗口，约 1 秒）", "verify that closing the window terminates the process (off-screen window)"))
      AllowAnywhere --version              \(L("显示版本号", "print version"))
      AllowAnywhere --help                 \(L("显示本帮助", "show this help"))
    """
    print(usage)
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--help") || arguments.contains("-h") {
    printUsage()
    exit(0)
}

if arguments.contains("--version") {
    print("\(AppInfo.name) \(AppInfo.version) (\(AppInfo.build))")
    exit(0)
}

if arguments.contains("--self-test") {
    let ok = SelfTest.run()
    exit(ok ? 0 : 1)
}

if arguments.contains("--diagnose") {
    let profile = VersionProfile(osVersion: HostInfo.osVersion)
    let service = GatekeeperService(profile: profile)
    let probe = service.probe()
    let report = Diagnostics.report(profile: profile, probe: probe)

    if arguments.contains("--json") {
        print(Diagnostics.json(report: report))
    } else {
        print(Diagnostics.text(report: report))
        print("")
        print("notes for this macOS generation:")
        print(Diagnostics.warningLinesText(for: profile))
    }
    exit(0)
}

// Developer mode: render every UI state offscreen (used for design review / README screenshots).
if let snapshotIndex = arguments.firstIndex(of: "--snapshot") {
    let outputDirectory = arguments.count > snapshotIndex + 1 ? arguments[snapshotIndex + 1] : "build/snapshots"
    _ = NSApplication.shared
    exit(Snapshot.run(outputDirectory: outputDirectory))
}

var closeTestRequested = false
if arguments.contains("--close-test") {
    closeTestRequested = true
    AppDelegate.closeTestMode = true
    closeTestStart = Date()
    atexit(printCloseTestSummary)
    // Hard stop: the window closes after ~0.8s and the process must be gone
    // shortly after; if it is still alive at 4s, the app is lingering.
    DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
        fputs("[close-test] FAIL: process still alive 4s after the window close action\n", stderr)
        exit(2)
    }
}

let unknownArguments = arguments.filter { $0 != "--close-test" }
if !unknownArguments.isEmpty {
    fputs("Unknown option: \(unknownArguments.joined(separator: " "))\n\n", stderr)
    printUsage()
    exit(2)
}

// GUI mode
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
_ = closeTestRequested
app.run()
