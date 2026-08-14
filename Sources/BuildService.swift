import Foundation

enum BuildService {
    static func install(
        project: RegisteredProject,
        checkout: Checkout,
        serial: String,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        try Task.checkCancellation()
        onOutput("Installing \(checkout.label) → \(serial)\n")

        let initScript = checkout.path.appendingPathComponent(".claude/scripts/init-worktree.sh")
        if FileManager.default.isExecutableFile(atPath: initScript.path)
            || FileManager.default.fileExists(atPath: initScript.path)
        {
            onOutput("Running init-worktree.sh\n")
            do {
                _ = try await ProcessRunner.run(
                    executable: "/bin/bash",
                    arguments: [initScript.path],
                    directory: checkout.path,
                    onOutput: onOutput
                )
            } catch {
                onOutput("init-worktree.sh failed — continuing\n\(error.localizedDescription)\n")
            }
        }

        let gradlew = checkout.gradleRoot.appendingPathComponent("gradlew")
        guard FileManager.default.fileExists(atPath: gradlew.path) else {
            throw CommandError(message: "No gradlew at \(Git.abbreviatedPath(checkout.gradleRoot))")
        }

        onOutput("\n./gradlew \(project.assembleTask)\n")
        _ = try await ProcessRunner.run(
            executable: "/bin/bash",
            arguments: [gradlew.path, project.assembleTask, "--console=plain"],
            directory: checkout.gradleRoot,
            onOutput: onOutput
        )

        guard let apk = ApkInspector.findDebugApk(gradleRoot: checkout.gradleRoot) else {
            throw CommandError(message: "Build succeeded but no debug APK was found")
        }
        onOutput("\nAPK \(apk.lastPathComponent)\n")

        let info = try ApkInspector.inspect(apk: apk)
        onOutput("Package \(info.packageName)\n")

        onOutput("adb install -r\n")
        try await AdbService.install(apk: apk, serial: serial, onOutput: onOutput)

        let activity: String
        if let known = info.activity {
            activity = known
        } else if let resolved = try await resolvedActivity(packageName: info.packageName, serial: serial) {
            activity = resolved
        } else {
            throw CommandError(message: "Installed, but could not resolve a launcher activity")
        }

        onOutput("Launch \(info.packageName)/\(activity)\n")
        try await AdbService.launch(packageName: info.packageName, activity: activity, serial: serial)
        onOutput("Done.\n")
    }

    private static func resolvedActivity(packageName: String, serial: String) async throws -> String? {
        let output = try await AdbService.shell(
            serial: serial,
            command: "cmd package resolve-activity --brief \(packageName)"
        )
        let line = output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.contains("/") }
        guard let line else { return nil }
        let parts = line.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return String(parts[1])
    }
}
