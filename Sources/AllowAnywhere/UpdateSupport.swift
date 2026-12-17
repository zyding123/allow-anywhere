import Foundation

// MARK: - Update configuration & models

struct UpdateInfo: Equatable {
    let version: String
    let pageURL: URL
    let zipURL: URL?
    let checksumsURL: URL?
}

enum UpdateConfig {
    static let repo = "zyding123/allow-anywhere"
    static let homePageURL = URL(string: "https://github.com/\(repo)")!
    static let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    static let atomURL = URL(string: "https://github.com/\(repo)/releases.atom")!
    static let releasesPageURL = URL(string: "https://github.com/\(repo)/releases/latest")!
    static let bundleIdentifier = "io.github.zyding123.allowanywhere"

    static func assetURL(version: String, fileName: String) -> URL? {
        URL(string: "https://github.com/\(repo)/releases/download/v\(version)/\(fileName)")
    }
}

enum UpdateVersion {
    /// Version of the running app (Info.plist first, AppInfo as fallback).
    static var current: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? AppInfo.version
    }

    /// Dot-separated numeric comparison (1.10.0 > 1.9.9). Returns true when `a` is newer.
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: ".")
                .map { Int($0) ?? 0 }
        }
        let x = parts(a)
        let y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

// MARK: - Parsing (pure, unit-tested)

enum UpdateParser {
    /// Parses GitHub Releases API `/releases/latest` JSON.
    static func latestRelease(from data: Data) -> UpdateInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard !version.isEmpty else { return nil }
        guard let pageURL = (obj["html_url"] as? String).flatMap({ URL(string: $0) })
                ?? URL(string: "https://github.com/\(UpdateConfig.repo)/releases/tag/v\(version)") else { return nil }

        var zip: URL?
        var sums: URL?
        if let assets = obj["assets"] as? [[String: Any]] {
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let url = (asset["browser_download_url"] as? String).flatMap({ URL(string: $0) }) else { continue }
                if name.hasSuffix(".zip") && name.contains("macOS") { zip = url }
                if name == "SHA256SUMS.txt" { sums = url }
            }
        }
        return UpdateInfo(version: version, pageURL: pageURL, zipURL: zip, checksumsURL: sums)
    }

    /// Fallback: parse `releases.atom`, take the first entry's `releases/tag/<tag>`.
    static func atomLatestVersion(from data: Data) -> String? {
        guard let s = String(data: data, encoding: .utf8),
              let start = s.range(of: "<entry>") else { return nil }
        let rest = s[start.upperBound...]
        guard let r = rest.range(of: #"releases/tag/([^"]+)"#, options: .regularExpression) else { return nil }
        let tag = String(rest[r]).replacingOccurrences(of: "releases/tag/", with: "")
        return tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }

    /// Finds the lowercase SHA-256 for `file` in a `shasum -a 256` style SHA256SUMS.txt.
    static func expectedSHA256(from sums: String, file: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            let raw = parts.last!.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            let name = (raw as NSString).lastPathComponent
            if name == file { return parts[0].lowercased() }
        }
        return nil
    }
}

// MARK: - Networking

func makeUpdateSession() -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 10
    cfg.timeoutIntervalForResource = 300
    cfg.httpAdditionalHeaders = ["User-Agent": "AllowAnywhere/\(UpdateVersion.current)"]
    return URLSession(configuration: cfg)
}

/// Queries the latest release: GitHub API first, atom feed as fallback.
func fetchLatestUpdate(_ session: URLSession, completion: @escaping (UpdateInfo?) -> Void) {
    func atomFallback() {
        session.dataTask(with: UpdateConfig.atomURL) { data, _, _ in
            guard let data = data, let version = UpdateParser.atomLatestVersion(from: data) else {
                completion(nil)
                return
            }
            let page = URL(string: "https://github.com/\(UpdateConfig.repo)/releases/tag/v\(version)") ?? UpdateConfig.releasesPageURL
            completion(UpdateInfo(
                version: version,
                pageURL: page,
                zipURL: UpdateConfig.assetURL(version: version, fileName: "AllowAnywhere-\(version)-macOS-universal-adhoc.zip"),
                checksumsURL: UpdateConfig.assetURL(version: version, fileName: "SHA256SUMS.txt")
            ))
        }.resume()
    }

    var request = URLRequest(url: UpdateConfig.apiURL)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    session.dataTask(with: request) { data, _, _ in
        if let data = data, let info = UpdateParser.latestRelease(from: data) {
            completion(info)
        } else {
            atomFallback()
        }
    }.resume()
}

final class UpdateResultBox: @unchecked Sendable {
    var info: UpdateInfo?
}

final class UpdateDownloadResultBox: @unchecked Sendable {
    var error: Error?
}

// MARK: - Download (with progress)

final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destination: URL?
    private var savedFile: URL?
    var onProgress: ((Double, Int64, Int64) -> Void)?
    var onFinish: ((URL?, Error?) -> Void)?

    func start(from url: URL, to destination: URL) {
        self.destination = destination
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        cfg.httpAdditionalHeaders = ["User-Agent": "AllowAnywhere/\(UpdateVersion.current)"]
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        let t = s.downloadTask(with: url)
        task = t
        t.resume()
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction: Double = totalBytesExpectedToWrite > 0
            ? min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : 0
        let progress = onProgress
        DispatchQueue.main.async { progress?(fraction, totalBytesWritten, totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = destination else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: dest)
        if (try? fm.moveItem(at: location, to: dest)) != nil { savedFile = dest }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let file = savedFile
        let finish = onFinish
        DispatchQueue.main.async { finish?(file, error) }
        session.finishTasksAndInvalidate()
    }
}

func formatByteCount(_ n: Int64) -> String {
    if n >= 1_048_576 { return String(format: "%.1f MB", Double(n) / 1_048_576.0) }
    if n >= 1024 { return String(format: "%.0f KB", Double(n) / 1024.0) }
    return "\(n) B"
}

// MARK: - Verification, extraction & in-place install script

struct UpdateInstallFailure: Error {
    let message: String
}

enum UpdateInstallPrep {
    /// Synchronous (call off the main thread):
    /// SHA256SUMS.txt lookup + SHA-256 check → ditto extract → verify app version & bundle id.
    /// Fails closed: without a matching checksum entry nothing is extracted or installed.
    static func verifyAndExtract(info: UpdateInfo, zipURL: URL, workDirectory: URL) -> Result<URL, UpdateInstallFailure> {
        // 1. Checksums
        guard let sumsURL = info.checksumsURL else {
            return .failure(UpdateInstallFailure(message: L("该版本缺少 SHA256SUMS.txt，已放弃自动安装。",
                                                             "This release has no SHA256SUMS.txt; automatic installation was aborted.")))
        }
        let session = makeUpdateSession()
        var sumsData: Data?
        let sem = DispatchSemaphore(value: 0)
        session.dataTask(with: sumsURL) { data, _, _ in
            sumsData = data
            sem.signal()
        }.resume()
        let waitResult = sem.wait(timeout: .now() + 20)
        session.finishTasksAndInvalidate()
        guard waitResult == .success, let data = sumsData, let sumsText = String(data: data, encoding: .utf8) else {
            return .failure(UpdateInstallFailure(message: L("无法获取校验文件（SHA256SUMS.txt），已放弃自动安装。",
                                                             "Could not fetch SHA256SUMS.txt; automatic installation was aborted.")))
        }
        guard let expected = UpdateParser.expectedSHA256(from: sumsText, file: zipURL.lastPathComponent) else {
            return .failure(UpdateInstallFailure(message: L("校验文件中没有 \(zipURL.lastPathComponent) 的记录，已放弃自动安装。",
                                                             "SHA256SUMS.txt has no entry for \(zipURL.lastPathComponent); automatic installation was aborted.")))
        }
        let sumResult = Shell.run(executable: "/usr/bin/shasum", arguments: ["-a", "256", zipURL.path])
        let actual = sumResult.stdout.split(whereSeparator: \.isWhitespace).first.map { String($0).lowercased() } ?? ""
        guard sumResult.exitCode == 0, actual == expected else {
            return .failure(UpdateInstallFailure(message: L("下载的更新包与 SHA256SUMS.txt 不一致，已放弃安装。",
                                                             "Downloaded update does not match SHA256SUMS.txt; installation was aborted.")))
        }

        // 2. Extract
        let extract = workDirectory.appendingPathComponent("extract")
        try? FileManager.default.removeItem(at: extract)
        do {
            try FileManager.default.createDirectory(at: extract, withIntermediateDirectories: true)
        } catch {
            return .failure(UpdateInstallFailure(message: L("无法创建解压目录：\(error.localizedDescription)",
                                                             "Could not create extraction directory: \(error.localizedDescription)")))
        }
        let extractResult = Shell.run(executable: "/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extract.path])
        guard extractResult.exitCode == 0 else {
            return .failure(UpdateInstallFailure(message: L("解压更新包失败：\(extractResult.combinedOutput)",
                                                             "Could not extract the update archive: \(extractResult.combinedOutput)")))
        }

        // 3. Bundle checks
        guard let appName = (try? FileManager.default.contentsOfDirectory(atPath: extract.path))?.first(where: { $0.hasSuffix(".app") }) else {
            return .failure(UpdateInstallFailure(message: L("更新包里没有找到 App。", "No .app bundle was found in the update archive.")))
        }
        let newApp = extract.appendingPathComponent(appName)
        guard let plist = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              let newVersion = plist["CFBundleShortVersionString"] as? String,
              newVersion == info.version,
              (plist["CFBundleIdentifier"] as? String) == UpdateConfig.bundleIdentifier else {
            return .failure(UpdateInstallFailure(message: L("更新包里的 App 版本或标识与预期不符，已放弃。",
                                                             "The app inside the update has an unexpected version or bundle identifier; aborted.")))
        }
        return .success(newApp)
    }

    /// Shell script run after this process exits: swap the bundle, relaunch, roll back on failure.
    static func makeApplyScript(pid: Int32, appPath: String, newAppPath: String) -> String {
        let oldPath = appPath + ".old"
        let q: (String) -> String = { ShellCommand.singleQuote($0) }
        return """
        i=0
        while kill -0 \(pid) 2>/dev/null; do
          i=$((i+1)); [ "$i" -gt 200 ] && exit 2
          sleep 0.1
        done
        rm -rf \(q(oldPath)) 2>/dev/null
        if mv \(q(appPath)) \(q(oldPath)); then :; else open \(q(appPath)); exit 3; fi
        if cp -R \(q(newAppPath)) \(q(appPath)); then
          rm -rf \(q(oldPath))
          open \(q(appPath))
        else
          rm -rf \(q(appPath))
          mv \(q(oldPath)) \(q(appPath))
          open \(q(appPath))
          exit 4
        fi
        """
    }
}
