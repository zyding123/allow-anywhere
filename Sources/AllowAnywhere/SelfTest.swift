import Foundation

/// Dependency-free unit tests, runnable from the shipped binary:
///     AllowAnywhere --self-test
/// None of these touch the real Gatekeeper state; privileged paths are only
/// exercised for command construction and escaping.
enum SelfTest {

    static func run() -> Bool {
        var total = 0
        var failures = 0

        func check(_ condition: Bool, _ name: String) {
            total += 1
            if condition {
                print("PASS  \(name)")
            } else {
                failures += 1
                print("FAIL  \(name)")
            }
        }

        func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ name: String) {
            total += 1
            if lhs == rhs {
                print("PASS  \(name)")
            } else {
                failures += 1
                print("FAIL  \(name)\n      expected: \(rhs)\n      actual:   \(lhs)")
            }
        }

        // MARK: Version -> flow selection

        for major in [11, 12, 13, 14] {
            let profile = VersionProfile(osVersion: OSVersion(major: major, minor: 7, patch: 1))
            check(profile.flow == .legacyDirect, "macOS \(major) uses legacyDirect")
        }
        for major in [15, 26, 27, 30] {
            let profile = VersionProfile(osVersion: OSVersion(major: major, minor: 0))
            check(profile.flow == .settingsConfirmation, "macOS \(major) uses settingsConfirmation")
        }
        check(OSVersion(major: 14, minor: 8) < OSVersion(major: 15, minor: 0), "OSVersion ordering 14.8 < 15.0")
        check(OSVersion(major: 27, minor: 3, patch: 0) < OSVersion(major: 27, minor: 3, patch: 1), "OSVersion ordering patch")

        // MARK: Commands per flow

        let legacy = VersionProfile(osVersion: OSVersion(major: 14, minor: 5))
        checkEqual(legacy.turnOffCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--master-disable"]), "legacy turn-off command")
        checkEqual(legacy.turnOnCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--master-enable"]), "legacy turn-on command")
        check(legacy.disableStatusCommand == nil, "legacy has no --disable-status")
        check(legacy.settingsURLString == nil, "legacy has no Settings deep link")

        let modern = VersionProfile(osVersion: OSVersion(major: 27, minor: 3))
        checkEqual(modern.turnOffCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--global-disable"]), "modern turn-off command")
        checkEqual(modern.turnOnCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--global-enable"]), "modern turn-on command")
        checkEqual(modern.disableStatusCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--disable-status"]), "modern --disable-status command")
        checkEqual(modern.statusCommand, ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--status"]), "status command")
        checkEqual(modern.settingsURLString, "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security", "modern Settings deep link")

        // MARK: Output parsers (fixtures captured from macOS 27.3, build 26C60)

        checkEqual(GatekeeperOutputParser.state(from: "assessments disabled\n"), .disabled, "parse: assessments disabled")
        checkEqual(GatekeeperOutputParser.state(from: "assessments enabled\n"), .enabled, "parse: assessments enabled")
        checkEqual(GatekeeperOutputParser.state(from: "Assessments Disabled"), .disabled, "parse: case-insensitive")
        checkEqual(GatekeeperOutputParser.state(from: "assessments enabled\nassessments disabled\n"), .disabled, "parse: disabled takes precedence if both appear")
        check(GatekeeperOutputParser.state(from: "unexpected output") == nil, "parse: garbage -> nil")
        check(GatekeeperOutputParser.state(from: "") == nil, "parse: empty -> nil")

        check(GatekeeperOutputParser.optionAvailable(from: "The option to globally disable the assessment system is currently available in System Settings.\n"), "disable-status: available")
        check(!GatekeeperOutputParser.optionAvailable(from: "The option to globally disable the assessment system is currently not available in System Settings.\n"), "disable-status: not available")
        check(!GatekeeperOutputParser.optionAvailable(from: ""), "disable-status: empty -> not available")

        // MARK: Quoting / escaping

        checkEqual(ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--global-disable"]).commandLine,
                   "'/usr/sbin/spctl' '--global-disable'", "shell quoting: simple")
        checkEqual(ShellCommand(executable: "/bin/echo", arguments: ["it's ok"]).commandLine,
                   "'/bin/echo' 'it'\\''s ok'", "shell quoting: single quote")
        checkEqual(ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--global-disable"]).displayString,
                   "/usr/sbin/spctl --global-disable", "display string")

        let script = PrivilegedRunner.appleScriptSource(for: ShellCommand(executable: "/usr/sbin/spctl", arguments: ["--global-disable"]))
        checkEqual(script, "do shell script \"'/usr/sbin/spctl' '--global-disable'\" with administrator privileges", "AppleScript source")
        checkEqual(PrivilegedRunner.appleScriptStringLiteral("a\"b\\c"), "a\\\"b\\\\c", "AppleScript literal escaping")
        check(!script.contains("\"\"") || script.hasPrefix("do shell script \""), "AppleScript source keeps literal quoting")

        // MARK: One-shot policy (success condition for each action)

        checkEqual(OneShotAction.turnOffAnywhere.expectedState, .disabled, "turnOff expects disabled")
        checkEqual(OneShotAction.restoreDefault.expectedState, .enabled, "restore expects enabled")
        check(OneShotAction.turnOffAnywhere.reachedTarget(.disabled), "turnOff: disabled -> success")
        check(!OneShotAction.turnOffAnywhere.reachedTarget(.enabled), "turnOff: enabled -> not success")
        check(!OneShotAction.turnOffAnywhere.reachedTarget(.unknown("x")), "turnOff: unknown -> not success")
        check(OneShotAction.restoreDefault.reachedTarget(.enabled), "restore: enabled -> success")
        check(!OneShotAction.restoreDefault.reachedTarget(.disabled), "restore: disabled -> not success")
        check(!OneShotAction.restoreDefault.reachedTarget(.unknown("x")), "restore: unknown -> not success")

        // MARK: Behaviour choices (v0.1.1: no auto-quit; closing the window quits completely)

        check(!AppBehavior.autoQuitAfterSuccess, "success does not auto-quit the app")
        check(AppBehavior.quitWhenLastWindowClosed, "closing the last window quits the app completely")

        // MARK: Diagnostics

        let probe = GatekeeperProbe(state: .disabled, stateRaw: "assessments disabled", stateExitCode: 1,
                                    optionAvailable: true, optionRaw: "The option to globally disable the assessment system is currently available in System Settings.",
                                    optionExitCode: 0)
        let report = Diagnostics.report(profile: modern, probe: probe, build: "26C60", arch: "arm64")
        let json = Diagnostics.json(report: report)
        let text = Diagnostics.text(report: report)
        check(json.contains("\"flow\" : \"settingsConfirmation\""), "diagnostics JSON contains flow")
        check(json.contains("\"settingsURL\""), "diagnostics JSON contains settingsURL")
        check(text.contains("macOS 27.3"), "diagnostics text contains macOS version")
        check(text.contains("state=disabled"), "diagnostics text contains parsed state")

        print("SelfTest: \(total - failures)/\(total) passed")
        return failures == 0
    }
}
