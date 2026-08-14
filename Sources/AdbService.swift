import Foundation

struct AdbDevice: Identifiable, Equatable {
    var serial: String
    var state: String
    var isEmulator: Bool { serial.hasPrefix("emulator-") }
    var id: String { serial }
}

enum AdbService {
    static func devices() async -> [AdbDevice] {
        guard FileManager.default.isExecutableFile(atPath: AndroidEnvironment.adb) else { return [] }
        guard let output = try? await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["devices"]
        ) else { return [] }

        return output
            .split(separator: "\n")
            .dropFirst()
            .compactMap { line in
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                guard parts.count >= 2 else { return nil }
                let serial = String(parts[0])
                let state = String(parts[1])
                return AdbDevice(serial: serial, state: state)
            }
    }

    static func avdName(for serial: String) async -> String? {
        let props = [
            "ro.boot.qemu.avd_name",
            "qemu.avd.name",
            "ro.kernel.qemu.avd_name"
        ]
        for prop in props {
            if let value = try? await shell(serial: serial, command: "getprop \(prop)") {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        if let output = try? await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["-s", serial, "emu", "avd", "name"]
        ) {
            let name = output
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != "OK" }
            return name
        }
        return nil
    }

    static func isBootCompleted(serial: String) async -> Bool {
        let value = try? await shell(serial: serial, command: "getprop sys.boot_completed")
        return value?.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    static func waitForBoot(serial: String, timeoutSeconds: Double = 180) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        _ = try? await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["-s", serial, "wait-for-device"]
        )
        while Date() < deadline {
            try Task.checkCancellation()
            if await isBootCompleted(serial: serial) { return }
            try await Task.sleep(for: .seconds(2))
        }
        throw CommandError(message: "Timed out waiting for \(serial) to boot")
    }

    static func install(apk: URL, serial: String, onOutput: (@Sendable (String) -> Void)? = nil) async throws {
        _ = try await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["-s", serial, "install", "-r", "-t", apk.path],
            onOutput: onOutput
        )
    }

    static func launch(packageName: String, activity: String, serial: String) async throws {
        _ = try await shell(serial: serial, command: "am force-stop \(packageName)")
        let component = "\(packageName)/\(activity)"
        let output = try await shell(
            serial: serial,
            command: "am start -n \(component)"
        )
        if output.lowercased().contains("error") {
            throw CommandError(message: output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static func killEmulator(serial: String) async throws {
        _ = try await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["-s", serial, "emu", "kill"]
        )
    }

    @discardableResult
    static func shell(serial: String, command: String) async throws -> String {
        try await ProcessRunner.run(
            executable: AndroidEnvironment.adb,
            arguments: ["-s", serial, "shell", command]
        )
    }
}
