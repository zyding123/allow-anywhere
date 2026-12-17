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
      AllowAnywhere --check-update         \(L("只读查询 GitHub 最新版本（会联网）", "read-only: query the latest GitHub release (uses the network)"))
      AllowAnywhere --update-dry-run       \(L("演练更新：查询 → 下载 → SHA256 → 解压校验，不替换 App（会联网）", "dry-run update: fetch, download, SHA-256 and extract checks without installing (uses the network)"))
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

// Network diagnostic modes: only run when explicitly requested.
if arguments.contains("--check-update") {
    let sem = DispatchSemaphore(value: 0)
    let box = UpdateResultBox()
    let session = makeUpdateSession()
    fetchLatestUpdate(session) { info in
        box.info = info
        sem.signal()
    }
    let waited = sem.wait(timeout: .now() + 25)
    session.finishTasksAndInvalidate()
    guard waited == .success, let info = box.info else {
        fputs("Failed to fetch release info from GitHub.\n", stderr)
        exit(1)
    }
    let current = UpdateVersion.current
    print("current:         \(current)")
    print("latest:          \(info.version)")
    print("updateAvailable: \(UpdateVersion.isVersion(info.version, newerThan: current) ? "true" : "false")")
    print("page:            \(info.pageURL.absoluteString)")
    print("zip:             \(info.zipURL?.absoluteString ?? "(none)")")
    print("checksums:       \(info.checksumsURL?.absoluteString ?? "(none)")")
    exit(0)
}

if arguments.contains("--update-dry-run") {
    let box = UpdateResultBox()
    let sem = DispatchSemaphore(value: 0)
    let session = makeUpdateSession()
    fetchLatestUpdate(session) { info in
        box.info = info
        sem.signal()
    }
    guard sem.wait(timeout: .now() + 25) == .success, let info = box.info else {
        fputs("[update-dry-run] FAIL: cannot fetch release info from GitHub\n", stderr)
        exit(1)
    }
    session.finishTasksAndInvalidate()
    print("[update-dry-run] current \(UpdateVersion.current) · latest \(info.version)")
    guard let zipURL = info.zipURL else {
        fputs("[update-dry-run] FAIL: release has no macOS zip asset\n", stderr)
        exit(1)
    }
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("allowanywhere-dryrun-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? fm.removeItem(at: work)
    do { try fm.createDirectory(at: work, withIntermediateDirectories: true) } catch {
        fputs("[update-dry-run] FAIL: cannot create temp directory\n", stderr)
        exit(1)
    }
    defer { try? fm.removeItem(at: work) }
    let dest = work.appendingPathComponent(zipURL.lastPathComponent)
    // Use the app's real UpdateDownloader (same code path as the progress panel).
    let downloader = UpdateDownloader()
    var downloadDone = false
    var downloadedFile: URL?
    var downloadError: Error?
    var lastPrintedPct = -1
    downloader.onProgress = { fraction, received, expected in
        let pct = Int((fraction * 100).rounded(.down))
        if pct / 25 != lastPrintedPct / 25 || pct == 100 {
            lastPrintedPct = pct
            print("[update-dry-run] progress \(pct)% (\(received)/\(expected) bytes)")
        }
    }
    downloader.onFinish = { file, error in
        downloadedFile = file
        downloadError = error
        downloadDone = true
    }
    downloader.start(from: zipURL, to: dest)
    let deadline = Date().addingTimeInterval(90)
    while !downloadDone && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    guard downloadDone, downloadError == nil, let zipFile = downloadedFile else {
        fputs("[update-dry-run] FAIL: download: \(downloadError?.localizedDescription ?? "timeout")\n", stderr)
        exit(1)
    }
    let attrs = try? fm.attributesOfItem(atPath: zipFile.path)
    let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    print("[update-dry-run] downloaded \(zipURL.lastPathComponent) (\(size) bytes)")
    switch UpdateInstallPrep.verifyAndExtract(info: info, zipURL: zipFile, workDirectory: work) {
    case .failure(let f):
        fputs("[update-dry-run] FAIL: \(f.message)\n", stderr)
        exit(1)
    case .success(let newApp):
        let plist = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
        let ver = (plist?["CFBundleShortVersionString"] as? String) ?? "?"
        let bid = (plist?["CFBundleIdentifier"] as? String) ?? "?"
        print("[update-dry-run] SHA-256 + extraction + bundle checks OK: \(newApp.lastPathComponent) \(bid) v\(ver)")
        print("[update-dry-run] PASS (nothing was installed or replaced)")
        exit(0)
    }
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
