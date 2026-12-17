import AppKit
import Foundation

/// Drives the two footer actions: "Check for Updates" (check → prompt → in-app
/// download with progress → SHA-256 verified install → relaunch) and "Project Page".
final class UpdateManager: NSObject, ObservableObject, NSWindowDelegate {

    @Published var checkTitle: String = L("检查更新", "Check for Updates")
    @Published var isWorking: Bool = false

    /// Optional hook into the app's run log.
    var logHandler: ((String) -> Void)?

    private let idleTitle = L("检查更新", "Check for Updates")
    private var checkSession: URLSession?
    private var pending: UpdateInfo?
    private var downloader: UpdateDownloader?
    private var activeWorkDirectory: URL?

    // Download progress panel (same approach as the Shouye app's floating panel).
    private var progressPanel: NSPanel?
    private var progressBar: NSProgressIndicator?
    private var progressLabel: NSTextField?
    private var progressTitleLabel: NSTextField?

    // MARK: - Logging

    private func log(_ message: String) {
        logHandler?(message)
    }

    // MARK: - Project page

    func openHomePage() {
        log("打开项目主页：\(UpdateConfig.homePageURL.absoluteString)")
        NSWorkspace.shared.open(UpdateConfig.homePageURL)
    }

    // MARK: - Check for updates

    func checkForUpdates() {
        guard !isWorking else { return }
        isWorking = true
        checkTitle = L("正在检查…", "Checking…")
        log("检查更新（当前版本 \(UpdateVersion.current)）")
        let session = makeUpdateSession()
        checkSession = session
        fetchLatestUpdate(session) { [weak self] info in
            DispatchQueue.main.async { self?.finishCheck(info) }
        }
    }

    private func finishCheck(_ info: UpdateInfo?) {
        checkSession?.finishTasksAndInvalidate()
        checkSession = nil
        isWorking = false
        checkTitle = idleTitle

        guard let info = info else {
            log("检查更新失败：无法获取版本信息")
            _ = showAlert(
                title: L("检查更新失败", "Update Check Failed"),
                message: L("无法从 GitHub 获取版本信息，请检查网络后重试。",
                           "Could not fetch release information from GitHub. Check your network and try again."),
                buttons: [L("好", "OK")]
            )
            return
        }

        log("最新版本：\(info.version)（当前 \(UpdateVersion.current)）")
        if UpdateVersion.isVersion(info.version, newerThan: UpdateVersion.current) {
            pending = info
            promptUpdate(info)
        } else {
            pending = nil
            _ = showAlert(
                title: L("已是最新版本", "You're Up to Date"),
                message: L("当前版本 \(UpdateVersion.current) 已是最新。",
                           "Version \(UpdateVersion.current) is the latest."),
                buttons: [L("好", "OK")]
            )
        }
    }

    private func promptUpdate(_ info: UpdateInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("发现新版本 \(info.version)", "New Version \(info.version) Available")
        alert.informativeText = L(
            "当前版本 \(UpdateVersion.current)。\n可在应用内下载并安装（带进度条），安装完成后会自动重启 AllowAnywhere；也可以前往 Release 页面手动下载。",
            "Current version: \(UpdateVersion.current).\nDownload and install inside the app (with a progress bar); AllowAnywhere restarts automatically afterwards. You can also open the release page manually."
        )
        alert.addButton(withTitle: L("下载并安装", "Download & Install"))
        alert.addButton(withTitle: L("稍后", "Later"))
        alert.addButton(withTitle: L("查看发布说明", "Release Notes"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            startDownload(info)
        } else if response == .alertThirdButtonReturn {
            NSWorkspace.shared.open(info.pageURL)
        }
    }

    // MARK: - Download

    private func startDownload(_ info: UpdateInfo) {
        guard let zipURL = info.zipURL else {
            log("该版本没有 zip 附件，改为打开 Release 页面")
            let r = showAlert(
                title: L("无法应用内更新", "In-App Update Unavailable"),
                message: L("这个版本没有找到可下载的 zip 附件。可以打开 Release 页面手动下载。",
                           "This release has no downloadable zip asset. You can open the release page to download it manually."),
                buttons: [L("打开下载页面", "Open Download Page"), L("取消", "Cancel")]
            )
            if r == .alertFirstButtonReturn { NSWorkspace.shared.open(info.pageURL) }
            return
        }
        guard downloader == nil else { return }

        isWorking = true
        checkTitle = L("准备下载…", "Preparing…")
        log("开始下载更新 \(info.version)：\(zipURL.absoluteString)")

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(
            "allowanywhere-update-\(info.version)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? fm.removeItem(at: work)
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            isWorking = false
            checkTitle = idleTitle
            _ = showAlert(title: L("更新失败", "Update Failed"),
                          message: L("无法创建临时目录：\(error.localizedDescription)", "Could not create a temporary directory: \(error.localizedDescription)"),
                          buttons: [L("好", "OK")])
            return
        }
        activeWorkDirectory = work
        let dest = work.appendingPathComponent(zipURL.lastPathComponent)

        let d = UpdateDownloader()
        downloader = d
        d.onProgress = { [weak self] fraction, received, expected in
            self?.showDownloadProgress(fraction: fraction, received: received, expected: expected, version: info.version)
        }
        d.onFinish = { [weak self] file, error in
            self?.didDownloadUpdate(info, temp: file, error: error)
        }
        showDownloadPanel(version: info.version)
        d.start(from: zipURL, to: dest)
    }

    private func showDownloadPanel(version: String) {
        let w: CGFloat = 380
        let h: CGFloat = 132
        if progressPanel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = L("正在更新 AllowAnywhere", "Updating AllowAnywhere")
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovableByWindowBackground = true
            panel.delegate = self
            let content = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
            panel.contentView = content

            let title = NSTextField(labelWithString: L("正在下载更新", "Downloading update"))
            title.frame = NSRect(x: 20, y: h - 40, width: w - 40, height: 22)
            title.font = .systemFont(ofSize: 14, weight: .semibold)
            content.addSubview(title)

            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = 0
            bar.frame = NSRect(x: 20, y: h - 72, width: w - 40, height: 18)
            content.addSubview(bar)

            let label = NSTextField(labelWithString: "0%")
            label.frame = NSRect(x: 20, y: 18, width: w - 40 - 96, height: 18)
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
            content.addSubview(label)

            let cancel = NSButton(title: L("取消", "Cancel"), target: self, action: #selector(cancelDownload))
            cancel.bezelStyle = .rounded
            cancel.frame = NSRect(x: w - 20 - 76, y: 12, width: 76, height: 28)
            content.addSubview(cancel)

            progressPanel = panel
            progressBar = bar
            progressLabel = label
            progressTitleLabel = title
        }
        progressTitleLabel?.stringValue = L("正在下载更新 \(version)…", "Downloading update \(version)…")
        progressBar?.doubleValue = 0
        progressLabel?.stringValue = "0%"
        progressPanel?.center()
        NSApp.activate(ignoringOtherApps: true)
        progressPanel?.makeKeyAndOrderFront(nil)
    }

    private func hideDownloadPanel() {
        progressPanel?.orderOut(nil)
    }

    private func showDownloadProgress(fraction: Double, received: Int64, expected: Int64, version: String) {
        progressBar?.doubleValue = fraction
        let pct = Int((fraction * 100).rounded(.down))
        var text = "\(pct)%"
        if expected > 0 {
            text += "  ·  \(formatByteCount(received)) / \(formatByteCount(expected))"
        }
        progressLabel?.stringValue = text
        checkTitle = L("下载中 \(pct)%", "Downloading \(pct)%")
    }

    @objc private func cancelDownload() {
        guard downloader != nil else { return }
        log("取消下载更新")
        downloader?.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        // Closing the progress panel counts as cancelling the download.
        if downloader != nil { cancelDownload() }
    }

    private func didDownloadUpdate(_ info: UpdateInfo, temp: URL?, error: Error?) {
        downloader = nil
        hideDownloadPanel()

        if let e = error as? URLError, e.code == .cancelled {
            log("已取消下载更新 \(info.version)")
            cleanupWorkDirectory()
            isWorking = false
            checkTitle = idleTitle
            return
        }
        guard let temp = temp else {
            let desc = error?.localizedDescription ?? L("未知错误", "Unknown error")
            log("下载更新失败：\(desc)")
            cleanupWorkDirectory()
            isWorking = false
            checkTitle = idleTitle
            let r = showAlert(
                title: L("更新下载失败", "Update Download Failed"),
                message: desc + "\n" + L("请检查网络后重试。", "Check your network and try again."),
                buttons: [L("好", "OK"), L("打开下载页面", "Open Download Page")]
            )
            if r == .alertSecondButtonReturn { NSWorkspace.shared.open(info.pageURL) }
            return
        }

        checkTitle = L("正在安装…", "Installing…")
        log("更新包下载完成，开始校验与解压")
        let work = temp.deletingLastPathComponent()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = UpdateInstallPrep.verifyAndExtract(info: info, zipURL: temp, workDirectory: work)
            DispatchQueue.main.async { self?.handlePreparedUpdate(info, result: result, workDirectory: work) }
        }
    }

    // MARK: - Verify, install, relaunch

    private func handlePreparedUpdate(_ info: UpdateInfo, result: Result<URL, UpdateInstallFailure>, workDirectory: URL) {
        switch result {
        case .failure(let failure):
            log("更新校验失败：\(failure.message)")
            cleanupWorkDirectory()
            isWorking = false
            checkTitle = idleTitle
            let r = showAlert(
                title: L("更新失败", "Update Failed"),
                message: failure.message,
                buttons: [L("好", "OK"), L("打开下载页面", "Open Download Page")]
            )
            if r == .alertSecondButtonReturn { NSWorkspace.shared.open(info.pageURL) }

        case .success(let newApp):
            let appURL = Bundle.main.bundleURL
            guard appURL.pathExtension == "app" else {
                updateInstallFailure(L("无法确定当前 App 的路径，已放弃自动安装。", "Could not determine the current app path; aborted."), info: info)
                return
            }
            let parent = appURL.deletingLastPathComponent()
            guard FileManager.default.isWritableFile(atPath: parent.path) else {
                updateInstallFailure(L("当前 App 所在目录不可写。请把 AllowAnywhere.app 移到「应用程序」等可写目录后再试。",
                                       "The folder containing this app is not writable. Move AllowAnywhere.app to Applications and try again."), info: info)
                return
            }
            let script = UpdateInstallPrep.makeApplyScript(pid: getpid(), appPath: appURL.path, newAppPath: newApp.path)
            let scriptURL = workDirectory.appendingPathComponent("apply-update.sh")
            do {
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            } catch {
                updateInstallFailure(L("无法写入安装脚本：\(error.localizedDescription)", "Could not write the install script: \(error.localizedDescription)"), info: info)
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [scriptURL.path]
            do {
                try process.run()
            } catch {
                updateInstallFailure(L("无法启动安装脚本：\(error.localizedDescription)", "Could not launch the install script: \(error.localizedDescription)"), info: info)
                return
            }
            log("更新 \(info.version) 已校验并解压，退出后将替换 App 并重启")
            checkTitle = L("正在重启…", "Restarting…")
            NSApp.terminate(nil)
            // Termination is synchronous from our point of view; if we get here it did not happen.
            isWorking = false
            checkTitle = idleTitle
            _ = showAlert(title: L("未能重启", "Could Not Restart"),
                          message: L("请手动退出并重新打开 AllowAnywhere 以完成更新。", "Quit and reopen AllowAnywhere manually to finish the update."),
                          buttons: [L("好", "OK")])
        }
    }

    private func updateInstallFailure(_ message: String, info: UpdateInfo) {
        log("更新安装失败：\(message)")
        cleanupWorkDirectory()
        isWorking = false
        checkTitle = idleTitle
        let r = showAlert(title: L("更新失败", "Update Failed"), message: message,
                          buttons: [L("好", "OK"), L("打开下载页面", "Open Download Page")])
        if r == .alertSecondButtonReturn { NSWorkspace.shared.open(info.pageURL) }
    }

    // MARK: - Helpers

    private func cleanupWorkDirectory() {
        if let dir = activeWorkDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
        activeWorkDirectory = nil
    }

    @discardableResult
    private func showAlert(title: String, message: String, buttons: [String]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for b in buttons { alert.addButton(withTitle: b) }
        return alert.runModal()
    }
}
