import Foundation

struct ApkInfo {
    var packageName: String
    var activity: String?
}

enum ApkInspector {
    static func inspect(apk: URL) throws -> ApkInfo {
        guard let aapt = AndroidEnvironment.aapt else {
            throw CommandError(message: "Could not find aapt in the Android SDK build-tools")
        }
        let output = try ProcessRunner.runSync(
            executable: aapt,
            arguments: aapt.hasSuffix("aapt2") ? ["dump", "badging", apk.path] : ["dump", "badging", apk.path]
        )
        return try parse(output)
    }

    static func findDebugApk(gradleRoot: URL) -> URL? {
        let preferred = gradleRoot
            .appendingPathComponent("app/build/outputs/apk/debug")
        if let match = newestApk(in: preferred) {
            return match
        }
        let outputs = gradleRoot.appendingPathComponent("app/build/outputs/apk")
        return newestApk(in: outputs, recursive: true)
    }

    static func parse(_ badging: String) throws -> ApkInfo {
        var packageName: String?
        var activity: String?
        for line in badging.split(separator: "\n") {
            let text = String(line)
            if text.hasPrefix("package:") {
                packageName = capture(quotedAfter: "name=", in: text)
            } else if text.hasPrefix("launchable-activity:") {
                activity = capture(quotedAfter: "name=", in: text)
            }
        }
        guard let packageName else {
            throw CommandError(message: "Could not read package name from APK")
        }
        return ApkInfo(packageName: packageName, activity: activity)
    }

    private static func newestApk(in directory: URL, recursive: Bool = false) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return nil }
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: recursive ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )
        var best: (URL, Date)?
        while let item = enumerator?.nextObject() as? URL {
            guard item.pathExtension.lowercased() == "apk" else { continue }
            let name = item.lastPathComponent.lowercased()
            if name.contains("androidtest") || name.contains("unsigned") { continue }
            let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if best == nil || date > best!.1 {
                best = (item, date)
            }
        }
        return best?.0
    }

    private static func capture(quotedAfter key: String, in line: String) -> String? {
        guard let keyRange = line.range(of: key) else { return nil }
        let rest = line[keyRange.upperBound...]
        guard rest.hasPrefix("'") || rest.hasPrefix("\"") else { return nil }
        let quote = rest.first!
        let after = rest.dropFirst()
        guard let end = after.firstIndex(of: quote) else { return nil }
        return String(after[..<end])
    }
}
