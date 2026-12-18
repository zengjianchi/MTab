import AppKit
import Foundation

public struct ReleaseInfo: Sendable, Equatable {
    public let tagName: String
    public let version: String
    public let releaseURL: URL
    public let downloadURL: URL?
    public let autoInstallURL: URL?
    public let notes: String

    public init(
        tagName: String,
        version: String,
        releaseURL: URL,
        downloadURL: URL?,
        autoInstallURL: URL? = nil,
        notes: String
    ) {
        self.tagName = tagName
        self.version = version
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.autoInstallURL = autoInstallURL ?? downloadURL
        self.notes = notes
    }
}

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: String)
    case updateAvailable(currentVersion: String, latest: ReleaseInfo)
}

public struct UpdateDownloadProgress: Sendable, Equatable {
    public let receivedBytes: Int64
    public let totalBytes: Int64

    public init(receivedBytes: Int64, totalBytes: Int64) {
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
    }

    public var fractionCompleted: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, max(0, Double(receivedBytes) / Double(totalBytes)))
    }
}

public enum UpdateInstallerError: LocalizedError, Sendable {
    case noInstallAsset
    case downloadFailed(String)
    case extractFailed(String)
    case invalidAppBundle
    case targetNotWritable(String)

    public var errorDescription: String? {
        switch self {
        case .noInstallAsset:
            return "该版本未提供自动安装包。"
        case .downloadFailed(let detail):
            return "下载失败：\(detail)"
        case .extractFailed(let detail):
            return "解压失败：\(detail)"
        case .invalidAppBundle:
            return "未找到有效的 MTab.app。"
        case .targetNotWritable(let path):
            return "无写入权限（\(path)），请手动安装。"
        }
    }
}

public enum UpdateService {
    public static let releasesPageURL = URL(string: "https://github.com/zengjianchi/MTab/releases")!
    public static let expectedBundleIdentifier = "com.mtab.app"
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/zengjianchi/MTab/releases/latest")!

    public static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    /// Strips leading `v`/`V` and compares dot-separated numeric version components.
    public static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = parseNumericComponents(normalizedVersion(candidate))
        let b = parseNumericComponents(normalizedVersion(current))
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv {
                return av > bv
            }
        }
        return false
    }

    private static func parseNumericComponents(_ version: String) -> [Int] {
        // Ignore pre-release suffixes like "-beta.1" when comparing numeric core.
        let core = version.split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
        return core.split(separator: ".").map { part in
            Int(part.prefix(while: \.isNumber)) ?? 0
        }
    }

    public static func targetInstallURL(bundleURL: URL = Bundle.main.bundleURL) -> URL {
        if bundleURL.pathExtension.lowercased() == "app" {
            return bundleURL
        }
        return URL(fileURLWithPath: "/Applications/MTab.app")
    }

    static func releaseInfo(from decoded: GitHubReleaseDTO) -> ReleaseInfo {
        let latestVersion = normalizedVersion(decoded.tagName)
        let releaseURL = URL(string: decoded.htmlURL) ?? releasesPageURL
        let dmgAsset = decoded.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
        let zipAsset = decoded.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })
        let downloadURL = (dmgAsset ?? zipAsset).flatMap { URL(string: $0.browserDownloadURL) }
        let autoInstallURL = (zipAsset ?? dmgAsset).flatMap { URL(string: $0.browserDownloadURL) }

        return ReleaseInfo(
            tagName: decoded.tagName,
            version: latestVersion,
            releaseURL: releaseURL,
            downloadURL: downloadURL,
            autoInstallURL: autoInstallURL,
            notes: decoded.body ?? ""
        )
    }

    public static func checkForUpdates(currentVersion: String = currentAppVersion) async throws -> UpdateCheckResult {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MTab/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        let info = releaseInfo(from: decoded)

        if isVersion(info.version, newerThan: currentVersion) {
            return .updateAvailable(currentVersion: normalizedVersion(currentVersion), latest: info)
        } else {
            return .upToDate(currentVersion: normalizedVersion(currentVersion))
        }
    }

    public static func makeStagingDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MTabUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func prepareAppBundle(fromArchive archiveURL: URL, stagingDir: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let ext = archiveURL.pathExtension.lowercased()
            if ext == "zip" {
                let status = try runTool("/usr/bin/ditto", arguments: ["-xk", archiveURL.path, extractDir.path])
                guard status == 0 else {
                    throw UpdateInstallerError.extractFailed("ditto 返回退出码 \(status)")
                }
            } else if ext == "dmg" {
                let mountPoint = stagingDir.appendingPathComponent("mnt", isDirectory: true)
                try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
                let attachStatus = try runTool(
                    "/usr/bin/hdiutil",
                    arguments: ["attach", archiveURL.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mountPoint.path]
                )
                guard attachStatus == 0 else {
                    throw UpdateInstallerError.extractFailed("hdiutil 挂载失败（退出码 \(attachStatus)）")
                }
                defer {
                    _ = try? runTool("/usr/bin/hdiutil", arguments: ["detach", mountPoint.path, "-quiet"])
                }

                guard let mountedApp = findValidAppBundle(in: mountPoint) else {
                    throw UpdateInstallerError.invalidAppBundle
                }
                let copiedApp = extractDir.appendingPathComponent("MTab.app", isDirectory: true)
                let copyStatus = try runTool("/usr/bin/ditto", arguments: [mountedApp.path, copiedApp.path])
                guard copyStatus == 0 else {
                    throw UpdateInstallerError.extractFailed("复制应用失败（退出码 \(copyStatus)）")
                }
            } else {
                throw UpdateInstallerError.extractFailed("不支持的安装包格式：.\(ext)")
            }

            guard let appBundle = findValidAppBundle(in: extractDir) else {
                throw UpdateInstallerError.invalidAppBundle
            }
            return appBundle
        }.value
    }

    public static func launchReplaceAndRelaunch(
        preparedAppURL: URL,
        targetAppURL: URL,
        stagingDir: URL,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) throws {
        let parentDir = targetAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw UpdateInstallerError.targetNotWritable(parentDir.path)
        }

        let backupURL = stagingDir.appendingPathComponent("MTab-backup.app", isDirectory: true)
        let script = """
        PID="$1"
        NEW_APP="$2"
        TARGET_APP="$3"
        BACKUP_APP="$4"
        STAGING_DIR="$5"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 100 ]; then
            break
          fi
          sleep 0.1
        done

        if [ -e "$TARGET_APP" ]; then
          /bin/rm -rf "$BACKUP_APP"
          /bin/mv "$TARGET_APP" "$BACKUP_APP" || exit 1
        fi

        if /usr/bin/ditto "$NEW_APP" "$TARGET_APP"; then
          /bin/rm -rf "$BACKUP_APP" "$STAGING_DIR"
          /usr/bin/open "$TARGET_APP"
        else
          if [ -e "$BACKUP_APP" ] && [ ! -e "$TARGET_APP" ]; then
            /bin/mv "$BACKUP_APP" "$TARGET_APP"
          fi
          /bin/rm -rf "$STAGING_DIR"
          exit 1
        fi
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            script,
            "mtab-updater",
            String(currentPID),
            preparedAppURL.path,
            targetAppURL.path,
            backupURL.path,
            stagingDir.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private static func findValidAppBundle(in rootDir: URL) -> URL? {
        let fm = FileManager.default
        let directCandidate = rootDir.appendingPathComponent("MTab.app", isDirectory: true)
        if isValidAppBundle(directCandidate) {
            return directCandidate
        }

        guard let enumerator = fm.enumerator(
            at: rootDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            if url.pathExtension.lowercased() == "app" {
                enumerator.skipDescendants()
                if isValidAppBundle(url) {
                    return url
                }
            }
        }
        return nil
    }

    private static func isValidAppBundle(_ appURL: URL) -> Bool {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: infoURL),
              let bundleID = plist["CFBundleIdentifier"] as? String else {
            return false
        }
        return bundleID == expectedBundleIdentifier
    }

    private static func runTool(_ executablePath: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

public final class UpdateDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destinationURL: URL?
    private var progressHandler: (@Sendable (UpdateDownloadProgress) -> Void)?
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()

    public func download(
        from remoteURL: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (UpdateDownloadProgress) -> Void
    ) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.destinationURL = destinationURL
                self.progressHandler = onProgress
                self.continuation = continuation
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 30
                config.timeoutIntervalForResource = 600
                let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                self.session = session
                var request = URLRequest(url: remoteURL)
                request.setValue("MTab/\(UpdateService.currentAppVersion)", forHTTPHeaderField: "User-Agent")
                let task = session.downloadTask(with: request)
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    public func cancel() {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let continuation = self.continuation
        let session = self.session
        self.continuation = nil
        self.progressHandler = nil
        self.task = nil
        self.session = nil
        lock.unlock()

        session?.invalidateAndCancel()
        switch result {
        case .success(let url):
            continuation?.resume(returning: url)
        case .failure(let error):
            continuation?.resume(throwing: error)
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let handler = self.progressHandler
        lock.unlock()
        handler?(UpdateDownloadProgress(receivedBytes: totalBytesWritten, totalBytes: totalBytesExpectedToWrite))
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(with: .failure(UpdateInstallerError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }

        lock.lock()
        let destination = self.destinationURL
        lock.unlock()

        guard let destination else {
            finish(with: .failure(UpdateInstallerError.downloadFailed("未指定保存路径")))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            finish(with: .success(destination))
        } catch {
            finish(with: .failure(UpdateInstallerError.downloadFailed(error.localizedDescription)))
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(UpdateInstallerError.downloadFailed(error.localizedDescription)))
        }
    }
}

struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let htmlURL: String
    let body: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case body
        case assets
    }

    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }
}
