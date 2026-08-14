import Foundation

struct AndroidVirtualDevice: Identifiable, Equatable {
    var name: String
    var id: String { name }
    var displayName: String { name.replacingOccurrences(of: "_", with: " ") }
}

enum EmulatorService {
    static func listAvds() async -> [AndroidVirtualDevice] {
        guard FileManager.default.isExecutableFile(atPath: AndroidEnvironment.emulator) else { return [] }
        guard let output = try? await ProcessRunner.run(
            executable: AndroidEnvironment.emulator,
            arguments: ["-list-avds"]
        ) else { return [] }
        return output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { AndroidVirtualDevice(name: $0) }
    }

    static func start(avd: String) throws {
        guard FileManager.default.isExecutableFile(atPath: AndroidEnvironment.emulator) else {
            throw CommandError(message: "Android emulator binary not found at \(AndroidEnvironment.emulator)")
        }
        try ProcessRunner.spawnDetached(
            executable: AndroidEnvironment.emulator,
            arguments: ["-avd", avd, "-no-audio", "-no-boot-anim", "-gpu", "host"]
        )
    }

    static func waitUntilRunning(avd: String, timeoutSeconds: Double = 180) async throws -> String {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            try Task.checkCancellation()
            if let serial = await runningSerial(for: avd) {
                if await AdbService.isBootCompleted(serial: serial) {
                    return serial
                }
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw CommandError(message: "Timed out waiting for \(avd.replacingOccurrences(of: "_", with: " ")) to boot")
    }

    static func runningSerial(for avd: String) async -> String? {
        let emulators = await AdbService.devices().filter { $0.isEmulator && $0.state == "device" }
        for device in emulators {
            if let name = await AdbService.avdName(for: device.serial), name == avd {
                return device.serial
            }
        }
        return nil
    }
}
