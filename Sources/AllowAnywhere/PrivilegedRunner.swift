import Foundation

enum PrivilegedError: Error, Equatable {
    case cancelled
    case scriptError(code: Int, message: String)

    var displayText: String {
        switch self {
        case .cancelled:
            return L("已取消授权", "Authorization was cancelled.")
        case .scriptError(let code, let message):
            return L("管理员授权失败（\(code)）：\(message)", "Administrator authorization failed (\(code)): \(message)")
        }
    }
}

/// Runs a single command as root through macOS's standard administrator
/// authorization prompt (`do shell script ... with administrator privileges`).
///
/// Why this API:
/// - No privileged helper, no launchd job, no standing root access.
/// - The prompt is drawn by macOS itself (SecurityAgent), never by this app,
///   so credentials can't be phished by us.
/// - On macOS 15+ the "Anywhere" switch itself has to be confirmed by the user
///   in System Settings anyway; we only need real admin rights for the legacy
///   flow and for turning Gatekeeper back on.
enum PrivilegedRunner {

    /// - Important: `NSAppleScript` must be used from the main thread.
    static func runAsAdministrator(_ command: ShellCommand) -> Result<String, PrivilegedError> {
        let source = appleScriptSource(for: command)
        guard let script = NSAppleScript(source: source) else {
            return .failure(.scriptError(code: -1, message: "Unable to compile authorization script"))
        }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)

        if let info = errorInfo {
            let code = (info["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? -1
            let message = (info["NSAppleScriptErrorMessage"] as? String)
                ?? (info["NSAppleScriptErrorBriefMessage"] as? String)
                ?? "Unknown AppleScript error"
            if code == -128 || message.lowercased().contains("cancel") || message.contains("取消") {
                return .failure(.cancelled)
            }
            return .failure(.scriptError(code: code, message: message))
        }

        return .success(descriptor.stringValue ?? "")
    }

    /// Builds the AppleScript source for a command. The shell command is
    /// single-quote-escaped by `ShellCommand.commandLine`; here we only escape
    /// the AppleScript string literal itself.
    static func appleScriptSource(for command: ShellCommand) -> String {
        let literal = appleScriptStringLiteral(command.commandLine)
        return "do shell script \"\(literal)\" with administrator privileges"
    }

    static func appleScriptStringLiteral(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
