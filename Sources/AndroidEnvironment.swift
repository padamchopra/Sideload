import Foundation

enum AndroidEnvironment {
    static var home: String {
        let candidates = [
            ProcessInfo.processInfo.environment["ANDROID_HOME"],
            ProcessInfo.processInfo.environment["ANDROID_SDK_ROOT"],
            NSHomeDirectory() + "/Library/Android/sdk"
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
            ?? NSHomeDirectory() + "/Library/Android/sdk"
    }

    static var javaHome: String? {
        let studioJbrs = [
            NSHomeDirectory() + "/Applications/Android Studio.app/Contents/jbr/Contents/Home",
            "/Applications/Android Studio.app/Contents/jbr/Contents/Home"
        ]
        if let match = studioJbrs.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            return match
        }
        if let existing = ProcessInfo.processInfo.environment["JAVA_HOME"], !existing.isEmpty {
            return existing
        }
        return nil
    }

    static var adb: String { home + "/platform-tools/adb" }
    static var emulator: String { home + "/emulator/emulator" }

    static var aapt: String? {
        let buildTools = URL(fileURLWithPath: home).appendingPathComponent("build-tools")
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: buildTools.path) else {
            return nil
        }
        let latest = versions
            .filter { !$0.hasPrefix(".") }
            .sorted()
            .last
        guard let latest else { return nil }
        for tool in ["aapt", "aapt2"] {
            let path = buildTools.appendingPathComponent(latest).appendingPathComponent(tool).path
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func processEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["ANDROID_HOME"] = home
        env["ANDROID_SDK_ROOT"] = home
        if let javaHome {
            env["JAVA_HOME"] = javaHome
        }
        let extras = [
            javaHome.map { "\($0)/bin" },
            "\(home)/platform-tools",
            "\(home)/emulator",
            "\(home)/cmdline-tools/latest/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ].compactMap { $0 }
        let existing = env["PATH"] ?? ""
        env["PATH"] = (extras + [existing]).joined(separator: ":")
        return env
    }
}
