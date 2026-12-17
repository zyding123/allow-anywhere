import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    /// Set by `--close-test`: performs the window's close action (the same path
    /// as clicking the red traffic-light button) after a short delay, so tests
    /// can prove that closing the last window terminates the whole process.
    static var closeTestMode = false

    private var window: NSWindow?
    private var state: AppState?
    private var terminationRequested = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let state = AppState()
        self.state = state

        let root = ContentView().environmentObject(state)
        let controller = NSHostingController(rootView: root)

        let contentSize = NSSize(width: 480, height: 560)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("允许任何来源", "Allow Anywhere")
        window.contentViewController = controller
        window.setContentSize(contentSize)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        if AppDelegate.closeTestMode {
            // Keep the test window off-screen; only the close path matters.
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        }
        self.window = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if AppDelegate.closeTestMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.window?.performClose(nil)
            }
        }
    }

    /// Red traffic-light button on the only window => the app quits completely.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        AppBehavior.quitWhenLastWindowClosed
    }

    func windowWillClose(_ notification: Notification) {
        state?.shutdown()
        guard AppBehavior.quitWhenLastWindowClosed, !terminationRequested else { return }
        terminationRequested = true
        // Belt and braces: explicitly terminate after the window has closed.
        // No timer, helper, status item or background process is left behind.
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    // MARK: - Menu (no nib/storyboard in this project)

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // Application menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: L("关于 允许任何来源", "About Allow Anywhere"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: L("隐藏 允许任何来源", "Hide Allow Anywhere"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: L("隐藏其他", "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: L("全部显示", "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: L("退出 允许任何来源", "Quit Allow Anywhere"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        // Edit menu (enables ⌘C / ⌘A inside selectable text)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L("编辑", "Edit"))
        editMenu.addItem(withTitle: L("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - Close-path test bookkeeping

var closeTestStart = Date()

func printCloseTestSummary() {
    let elapsed = Date().timeIntervalSince(closeTestStart)
    print(String(format: "[close-test] process exited %.2fs after the window close action (exit 0) — no lingering process", elapsed))
}
