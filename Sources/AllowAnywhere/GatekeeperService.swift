import Foundation
import AppKit

struct RevealOutcome {
    let ok: Bool
    let escalated: Bool
    let output: String
}

/// Abstraction over the Gatekeeper commands so the state machine is easy to
/// test with a stub service, without touching the real system state.
protocol GatekeeperServicing {
    func probe() -> GatekeeperProbe
    func revealAnywhereOption() -> RevealOutcome
    func restoreDefaultWithAdministrator() -> Result<String, PrivilegedError>
    func turnOffWithAdministrator() -> Result<String, PrivilegedError>
    func openSettingsPane() -> Bool
}

/// Thin, testable layer over `/usr/sbin/spctl` for the current `VersionProfile`.
struct GatekeeperService: GatekeeperServicing {
    let profile: VersionProfile

    init(profile: VersionProfile) {
        self.profile = profile
    }

    // MARK: Queries (never require privileges)

    func probe() -> GatekeeperProbe {
        let status = Shell.run(profile.statusCommand)
        let stateText = status.combinedOutput
        let state = GatekeeperOutputParser.state(from: stateText)
            ?? .unknown(stateText.isEmpty ? "exit \(status.exitCode)" : stateText)

        var optionAvailable: Bool?
        var optionRaw: String?
        var optionExit: Int32?
        if let cmd = profile.disableStatusCommand {
            let option = Shell.run(cmd)
            optionRaw = option.combinedOutput
            optionExit = option.exitCode
            optionAvailable = GatekeeperOutputParser.optionAvailable(from: option.combinedOutput)
        }

        return GatekeeperProbe(
            state: state,
            stateRaw: stateText,
            stateExitCode: status.exitCode,
            optionAvailable: optionAvailable,
            optionRaw: optionRaw,
            optionExitCode: optionExit
        )
    }

    private func optionAvailableNow() -> Bool? {
        guard let cmd = profile.disableStatusCommand else { return nil }
        let result = Shell.run(cmd)
        return GatekeeperOutputParser.optionAvailable(from: result.combinedOutput)
    }

    // MARK: macOS 15+ : reveal the "Anywhere" option

    /// Runs `spctl --global-disable` unprivileged first. If the option is still not
    /// available afterwards, retries with administrator rights. Only the `spctl`
    /// command is ever elevated; the change itself stays gated by System Settings.
    ///
    /// - Important: call on the main thread (`PrivilegedRunner` uses NSAppleScript).
    func revealAnywhereOption() -> RevealOutcome {
        let command = profile.turnOffCommand
        let first = Shell.run(command)

        // Already revealed (now or by a previous run): nothing privileged is needed.
        if optionAvailableNow() == true {
            return RevealOutcome(ok: true, escalated: false, output: first.combinedOutput)
        }

        // Escalate through the standard administrator dialog.
        switch PrivilegedRunner.runAsAdministrator(command) {
        case .success(let output):
            let escalatedOut = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if optionAvailableNow() == true {
                return RevealOutcome(ok: true, escalated: true, output: escalatedOut)
            }
            let combined = [first.combinedOutput, escalatedOut].filter { !$0.isEmpty }.joined(separator: "\n")
            return RevealOutcome(ok: false, escalated: true, output: combined)
        case .failure(let error):
            return RevealOutcome(ok: false, escalated: true, output: error.displayText)
        }
    }

    // MARK: Administrator commands (legacy toggle / restore default)

    /// Runs the profile's "turn Gatekeeper on" command as root (`--master-enable` / `--global-enable`).
    func restoreDefaultWithAdministrator() -> Result<String, PrivilegedError> {
        PrivilegedRunner.runAsAdministrator(profile.turnOnCommand)
    }

    /// Legacy flow only: turns Gatekeeper off as root (`--master-disable`).
    func turnOffWithAdministrator() -> Result<String, PrivilegedError> {
        PrivilegedRunner.runAsAdministrator(profile.turnOffCommand)
    }

    // MARK: System Settings deep link

    @discardableResult
    func openSettingsPane() -> Bool {
        if let primary = profile.settingsURLString, let url = URL(string: primary), NSWorkspace.shared.open(url) {
            return true
        }
        if let fallback = profile.settingsFallbackURLString, let url = URL(string: fallback), NSWorkspace.shared.open(url) {
            return true
        }
        let appURL = URL(fileURLWithPath: GatekeeperPaths.systemSettingsApp)
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            return true
        }
        return false
    }

    // MARK: Supplementary state file (diagnostics only)

    /// Reads the world-readable Gatekeeper state plist. Used as corroborating
    /// evidence in diagnostics, never as the primary status.
    static func policyPrefsEnabledValue() -> String? {
        guard let dict = NSDictionary(contentsOfFile: GatekeeperPaths.policyPrefs) else { return nil }
        if let value = dict["enabled"] as? String { return value }
        return nil
    }
}
