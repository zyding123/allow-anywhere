import Foundation

// MARK: - App metadata

enum AppInfo {
    static let name = "AllowAnywhere"
    static let displayName = "允许任何来源"
    static let version = "0.1.2"
    static let build = "3"
    static let bundleIdentifier = "io.github.zyding123.allowanywhere"
    static let repositoryURL = "https://github.com/zyding123/allow-anywhere"
}

/// Product-level behaviour choices, kept in one testable place.
enum AppBehavior {
    /// After a verified success the result stays on screen and the app does NOT
    /// quit by itself; the user decides when to close the window.
    static let autoQuitAfterSuccess = false

    /// Closing the window (red traffic-light button) terminates the app completely:
    /// no process, no Dock dot, no status-bar item remains.
    static let quitWhenLastWindowClosed = true
}

// MARK: - Shell command value type

/// A command described as an absolute executable plus literal arguments.
/// Nothing in this app ever passes user input to a shell, but we still quote
/// defensively so the same type is safe if the call sites change later.
struct ShellCommand: Equatable {
    let executable: String
    let arguments: [String]

    init(executable: String, arguments: [String] = []) {
        self.executable = executable
        self.arguments = arguments
    }

    /// Human-readable preview for the UI ("/usr/sbin/spctl --global-disable").
    var displayString: String {
        ([executable] + arguments).joined(separator: " ")
    }

    /// Fully POSIX-quoted command line, safe to hand to `/bin/sh -c` / `do shell script`.
    var commandLine: String {
        ([executable] + arguments).map(Self.singleQuote).joined(separator: " ")
    }

    static func singleQuote(_ token: String) -> String {
        "'" + token.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - OS version

struct OSVersion: Equatable, Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init(_ version: OperatingSystemVersion) {
        self.major = version.majorVersion
        self.minor = version.minorVersion
        self.patch = version.patchVersion
    }

    static func < (lhs: OSVersion, rhs: OSVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }
}

enum HostInfo {
    static var osVersion: OSVersion {
        OSVersion(ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Kernel build string, e.g. "26C60" (from `kern.osversion`).
    static var osBuild: String {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: buffer)
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

// MARK: - Version profile / strategy

/// How the global "Allow applications from Anywhere" switch is toggled on a given macOS major version.
enum GatekeeperFlow: String {
    /// macOS 14 and earlier: one privileged `spctl --master-disable` flips the setting directly.
    case legacyDirect
    /// macOS 15 and later: `spctl --global-disable` only reveals the option; the user has to
    /// confirm the change in System Settings > Privacy & Security (Touch ID or password).
    case settingsConfirmation
}

struct VersionProfile: Equatable {
    let osVersion: OSVersion
    let flow: GatekeeperFlow

    /// macOS 15 Sequoia is the first release that replaced `--master-disable` with `--global-disable`
    /// and moved the actual switch into System Settings.
    static let settingsFlowMinimumMajor = 15

    init(osVersion: OSVersion) {
        self.osVersion = osVersion
        self.flow = osVersion.major >= Self.settingsFlowMinimumMajor ? .settingsConfirmation : .legacyDirect
    }

    /// Turns Gatekeeper off (i.e. turns "Anywhere" on).
    /// - legacy: `spctl --master-disable` (needs admin, effective immediately)
    /// - modern: `spctl --global-disable` (reveals the option in System Settings)
    var turnOffCommand: ShellCommand {
        switch flow {
        case .legacyDirect:
            return ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--master-disable"])
        case .settingsConfirmation:
            return ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--global-disable"])
        }
    }

    /// Turns Gatekeeper back on (restores the default secure setting).
    var turnOnCommand: ShellCommand {
        switch flow {
        case .legacyDirect:
            return ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--master-enable"])
        case .settingsConfirmation:
            return ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--global-enable"])
        }
    }

    var statusCommand: ShellCommand {
        ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--status"])
    }

    /// Only macOS 15+ knows `--disable-status`.
    var disableStatusCommand: ShellCommand? {
        guard flow == .settingsConfirmation else { return nil }
        return ShellCommand(executable: GatekeeperPaths.spctl, arguments: ["--disable-status"])
    }

    /// Deep link into System Settings > Privacy & Security (the Security section).
    var settingsURLString: String? {
        guard flow == .settingsConfirmation else { return nil }
        return "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security"
    }

    /// Fallback deep link that only opens Privacy & Security without the section anchor.
    var settingsFallbackURLString: String? {
        guard flow == .settingsConfirmation else { return nil }
        return "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    }
}

enum GatekeeperPaths {
    static let spctl = "/usr/sbin/spctl"
    /// World-readable state file written by syspolicyd. `enabled = "no"` matches "assessments disabled".
    static let policyPrefs = "/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist"
    static let systemSettingsApp = "/System/Applications/System Settings.app"
}

// MARK: - Gatekeeper state

enum GatekeeperState: Equatable {
    /// Gatekeeper is doing its normal job (App Store + identified developers).
    case enabled
    /// Assessment system is off: "Anywhere" is active.
    case disabled
    case unknown(String)

    var isAnywhereActive: Bool { self == .disabled }

    var label: String {
        switch self {
        case .enabled: return "enabled"
        case .disabled: return "disabled"
        case .unknown: return "unknown"
        }
    }
}

struct GatekeeperProbe: Equatable {
    let state: GatekeeperState
    let stateRaw: String
    let stateExitCode: Int32
    /// nil on systems without `--disable-status` (macOS 14 and earlier).
    let optionAvailable: Bool?
    let optionRaw: String?
    let optionExitCode: Int32?
}

enum GatekeeperOutputParser {
    /// Parses `spctl --status`. Note: the exit code is 1 when assessments are disabled,
    /// so we only ever parse the text.
    static func state(from output: String) -> GatekeeperState? {
        let text = output.lowercased()
        if text.contains("assessments disabled") { return .disabled }
        if text.contains("assessments enabled") { return .enabled }
        return nil
    }

    /// Parses `spctl --disable-status` on macOS 15+.
    /// Observed strings: "The option ... is currently available in System Settings."
    /// and (when hidden) "... is currently not available in System Settings."
    static func optionAvailable(from output: String) -> Bool {
        let text = output.lowercased()
        if text.contains("not available") { return false }
        return text.contains("available")
    }
}

// MARK: - Workflow phase

enum WorkflowPhase: Equatable {
    case idle
    case working(String)
    case waitingInSettings
    case completed(String)
    case failed(String)
}

// MARK: - One-shot action

/// The two one-shot operations this utility performs.
/// Each launch does at most one of them, then exits as soon as the target state is observed.
enum OneShotAction: Equatable {
    /// Turn "Allow applications from Anywhere" on (Gatekeeper assessment off).
    case turnOffAnywhere
    /// Restore the default security setting (Gatekeeper assessment on).
    case restoreDefault

    /// Gatekeeper state that proves the action succeeded.
    var expectedState: GatekeeperState {
        switch self {
        case .turnOffAnywhere: return .disabled
        case .restoreDefault: return .enabled
        }
    }

    /// True only when a fresh probe equals the expected state.
    /// `unknown` or the opposite state never counts as success, so the app
    /// stays open on errors instead of exiting silently.
    func reachedTarget(_ state: GatekeeperState) -> Bool {
        state == expectedState
    }
}
