import Foundation

enum Diagnostics {

    static func warningLines(for profile: VersionProfile) -> [String] {
        switch profile.flow {
        case .legacyDirect:
            return [
                "Do not run `spctl --master-disable` on macOS 15 or later: it is no longer supported.",
                "Do not ship private APIs or privileged helpers in v0.1; the Settings confirmation is mandatory on 15+."
            ]
        case .settingsConfirmation:
            return [
                "`spctl --global-disable` only reveals the option; the actual switch is confirmed in System Settings.",
                "The tool never writes /var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist directly."
            ]
        }
    }

    private static func orNull<T>(_ value: T?) -> Any {
        if let value = value { return value }
        return NSNull()
    }

    static func report(
        profile: VersionProfile,
        probe: GatekeeperProbe,
        build: String = HostInfo.osBuild,
        arch: String = HostInfo.architecture,
        codeSignature: String? = nil
    ) -> [String: Any] {
        let prefs = GatekeeperService.policyPrefsEnabledValue()

        let appSection: [String: Any] = [
            "name": AppInfo.name,
            "displayName": AppInfo.displayName,
            "version": AppInfo.version,
            "build": AppInfo.build,
            "bundleIdentifier": AppInfo.bundleIdentifier
        ]
        let hostSection: [String: Any] = [
            "macOS": profile.osVersion.description,
            "build": build,
            "arch": arch,
            "prefsEnabled": orNull(prefs)
        ]
        let profileSection: [String: Any] = [
            "flow": profile.flow.rawValue,
            "turnOffCommand": profile.turnOffCommand.displayString,
            "turnOnCommand": profile.turnOnCommand.displayString,
            "statusCommand": profile.statusCommand.displayString,
            "disableStatusCommand": orNull(profile.disableStatusCommand?.displayString),
            "settingsURL": orNull(profile.settingsURLString)
        ]
        let statusSection: [String: Any] = [
            "state": probe.state.label,
            "raw": probe.stateRaw,
            "exitCode": Int(probe.stateExitCode)
        ]
        let optionSection: [String: Any] = [
            "available": orNull(probe.optionAvailable),
            "raw": orNull(probe.optionRaw),
            "exitCode": orNull(probe.optionExitCode.map { Int($0) })
        ]

        var dict: [String: Any] = [
            "app": appSection,
            "host": hostSection,
            "profile": profileSection,
            "status": statusSection,
            "option": optionSection
        ]
        if let signature = codeSignature {
            dict["codeSignature"] = signature
        }
        return dict
    }

    static func text(report: [String: Any]) -> String {
        func section(_ key: String) -> [String: Any] { report[key] as? [String: Any] ?? [:] }
        let app = section("app")
        let host = section("host")
        let profile = section("profile")
        let status = section("status")
        let option = section("option")
        func value(_ v: Any?) -> String {
            if let v = v { return "\(v)" }
            return "-"
        }
        var lines: [String] = []
        lines.append("AllowAnywhere \(value(app["version"])) (build \(value(app["build"]))) — diagnostics")
        lines.append("bundle:  \(value(app["bundleIdentifier"]))")
        lines.append("host:    macOS \(value(host["macOS"])) (\(value(host["build"]))) \(value(host["arch"]))")
        lines.append("flow:    \(value(profile["flow"]))")
        lines.append("commands.turnOff: \(value(profile["turnOffCommand"]))")
        lines.append("commands.turnOn:  \(value(profile["turnOnCommand"]))")
        lines.append("settingsURL:      \(value(profile["settingsURL"]))")
        lines.append("prefs.enabled:    \(value(host["prefsEnabled"]))  (/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist)")
        lines.append("")
        lines.append("spctl --status         exit=\(value(status["exitCode"])) state=\(value(status["state"])) raw=\"\(value(status["raw"]))\"")
        lines.append("spctl --disable-status available=\(value(option["available"])) exit=\(value(option["exitCode"])) raw=\"\(value(option["raw"]))\"")
        if let sig = report["codeSignature"] as? String {
            lines.append("codeSignature: \(sig)")
        }
        return lines.joined(separator: "\n")
    }

    static func json(report: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(report),
              let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    static func warningLinesText(for profile: VersionProfile) -> String {
        warningLines(for: profile).map { "- \($0)" }.joined(separator: "\n")
    }
}
