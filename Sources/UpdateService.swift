import Foundation

struct AppRelease: Equatable {
    var tag: String
    var build: Int
    var displayVersion: String
    var assetURL: URL
    var assetName: String
    var publishedAt: Date?
}

enum UpdateService {
    static let repository = "padamchopra/Sideload"
    static let preferredAssets = ["Sideload.dmg", "Sideload.zip"]

    static var currentBuild: Int {
        buildNumber(from: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }

    static var currentDisplayVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        if let short, !short.isEmpty { return short }
        return "\(currentBuild)"
    }

    static func buildNumber(from tag: String) -> Int? {
        let parts = tag.split { !$0.isNumber }
            .compactMap { Int($0) }
        return parts.last
    }

    static func latestRelease() async throws -> AppRelease? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("Sideload", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CommandError(message: "Could not reach GitHub")
        }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw CommandError(message: "GitHub returned \(http.statusCode)")
        }

        let decoded = try decoder.decode(GitHubRelease.self, from: data)
        if decoded.draft || decoded.prerelease { return nil }
        guard let asset = preferredAssets.compactMap({ name in decoded.assets.first(where: { $0.name == name }) }).first else {
            throw CommandError(message: "Latest release has no Sideload.dmg")
        }
        guard let build = buildNumber(from: decoded.tagName) else {
            throw CommandError(message: "Could not parse version \(decoded.tagName)")
        }
        return AppRelease(
            tag: decoded.tagName,
            build: build,
            displayVersion: displayVersion(tag: decoded.tagName, build: build),
            assetURL: asset.browserDownloadUrl,
            assetName: asset.name,
            publishedAt: decoded.publishedAt
        )
    }

    static func isLocalBuildNewer(than release: AppRelease) -> Bool {
        guard let published = release.publishedAt else { return false }
        let path = Bundle.main.bundlePath
        guard let mtime = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date else {
            return false
        }
        return mtime > published
    }

    static func downloadAndInstall(_ release: AppRelease) async throws {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("sideload-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let (downloaded, response) = try await URLSession.shared.download(from: release.assetURL)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CommandError(message: "Download failed (\(http.statusCode))")
        }

        let archive = work.appendingPathComponent(release.assetName)
        if FileManager.default.fileExists(atPath: archive.path) {
            try FileManager.default.removeItem(at: archive)
        }
        try FileManager.default.moveItem(at: downloaded, to: archive)

        let hostEnv = ProcessInfo.processInfo.environment
        let app = work.appendingPathComponent("Sideload.app")
        if release.assetName.hasSuffix(".dmg") {
            try extractApp(fromDMG: archive, to: app, environment: hostEnv)
        } else {
            _ = try ProcessRunner.runSync(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archive.path, work.path],
                environment: hostEnv
            )
        }
        guard FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/Sideload").path) else {
            throw CommandError(message: "Downloaded archive did not contain Sideload.app")
        }

        let dest = "/Applications/Sideload.app"
        let script = work.appendingPathComponent("install.sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        let body = """
        #!/bin/bash
        set -euo pipefail
        PID=\(pid)
        SRC=\(shQuote(app.path))
        DEST=\(shQuote(dest))
        WORK=\(shQuote(work.path))
        while /bin/kill -0 "$PID" 2>/dev/null; do sleep 0.15; done
        sleep 0.4
        rm -rf "$DEST"
        /usr/bin/ditto "$SRC" "$DEST"
        /usr/bin/xattr -dr com.apple.quarantine "$DEST" || true
        /usr/bin/open "$DEST"
        rm -rf "$WORK"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try ProcessRunner.spawnDetached(
            executable: "/bin/bash",
            arguments: [script.path],
            environment: hostEnv
        )
    }

    private static func extractApp(fromDMG dmg: URL, to destination: URL, environment: [String: String]) throws {
        let mount = dmg.deletingLastPathComponent().appendingPathComponent("volume")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer {
            _ = try? ProcessRunner.runSync(
                executable: "/usr/bin/hdiutil",
                arguments: ["detach", mount.path, "-quiet", "-force"],
                environment: environment
            )
        }
        _ = try ProcessRunner.runSync(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmg.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mount.path],
            environment: environment
        )
        let mountedApp = mount.appendingPathComponent("Sideload.app")
        guard FileManager.default.fileExists(atPath: mountedApp.appendingPathComponent("Contents/MacOS/Sideload").path) else {
            throw CommandError(message: "Disk image did not contain Sideload.app")
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        _ = try ProcessRunner.runSync(
            executable: "/usr/bin/ditto",
            arguments: [mountedApp.path, destination.path],
            environment: environment
        )
    }

    private static func displayVersion(tag: String, build: Int) -> String {
        let trimmed = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return trimmed.isEmpty ? "0.\(build)" : trimmed
    }

    private static func shQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private struct GitHubRelease: Decodable {
    var tagName: String
    var draft: Bool
    var prerelease: Bool
    var publishedAt: Date?
    var assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }

    struct Asset: Decodable {
        var name: String
        var browserDownloadUrl: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadUrl = "browser_download_url"
        }
    }
}
