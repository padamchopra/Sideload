import Foundation
import AppKit

@MainActor
@Observable
final class AppModel {
    var avds: [AndroidVirtualDevice] = []
    var adbDevices: [AdbDevice] = []
    var avdSerials: [String: String] = [:]
    var serialAvds: [String: String] = [:]
    var projects: [RegisteredProject] = []
    var checkouts: [UUID: [Checkout]] = [:]
    var selectedSerial: String?
    var lastUsedAvd: String?
    var defaultAvd: String?
    var log = ""
    var status: String?
    var isBusy = false
    var lastRunFailed = false
    var logExpanded = false
    var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    var installingCheckoutID: String?
    var busyDeviceID: String?
    var screenshotWorktreesOpen = false
    var screenshotMode = false
    var fixtureDevices: [DeviceItem]?
    var updatePhase: UpdatePhase = .idle

    var updateRowTitle: String {
        switch updatePhase {
        case .idle, .failed:
            return "Check for updates"
        case .checking:
            return "Checking…"
        case .upToDate:
            return "Up to date"
        case .installing(let version):
            return "Installing \(version)…"
        }
    }

    var isUpdateInFlight: Bool {
        switch updatePhase {
        case .checking, .installing:
            return true
        default:
            return false
        }
    }

    var hasMultipleRunningDevices: Bool {
        devices.filter { $0.isRunning && $0.serial != nil }.count > 1
    }

    var isAnyDeviceRunning: Bool {
        devices.contains { $0.isRunning && $0.serial != nil }
    }

    var devices: [DeviceItem] {
        if let fixtureDevices { return fixtureDevices }
        var items: [DeviceItem] = []
        var claimedSerials = Set<String>()

        for avd in avds {
            let serial = avdSerials[avd.name]
            if let serial { claimedSerials.insert(serial) }
            items.append(DeviceItem(
                id: "avd:\(avd.name)",
                title: avd.displayName,
                subtitle: serial ?? "AVD",
                serial: serial,
                kind: .avd,
                avdName: avd.name,
                isRunning: serial != nil,
                isDefault: defaultAvd == avd.name
            ))
        }

        for device in adbDevices where device.state == "device" && !claimedSerials.contains(device.serial) {
            if device.isEmulator {
                let avd = serialAvds[device.serial]
                if let avd, avds.contains(where: { $0.name == avd }) {
                    continue
                }
                items.append(DeviceItem(
                    id: avd.map { "avd:\($0)" } ?? "emu:\(device.serial)",
                    title: Self.avdDisplayName(avd) ?? device.serial,
                    subtitle: "emulator",
                    serial: device.serial,
                    kind: .avd,
                    avdName: avd,
                    isRunning: true,
                    isDefault: avd != nil && defaultAvd == avd
                ))
            } else {
                items.append(DeviceItem(
                    id: "phys:\(device.serial)",
                    title: device.serial,
                    subtitle: "physical",
                    serial: device.serial,
                    kind: .physical,
                    avdName: nil,
                    isRunning: true,
                    isDefault: false
                ))
            }
        }

        for device in adbDevices where device.state != "device" && !device.isEmulator {
            items.append(DeviceItem(
                id: "state:\(device.serial)",
                title: device.serial,
                subtitle: device.state,
                serial: device.serial,
                kind: .physical,
                avdName: nil,
                isRunning: false,
                isDefault: false
            ))
        }
        return items
    }

    private static func avdDisplayName(_ avd: String?) -> String? {
        guard let avd, !avd.isEmpty else { return nil }
        return avd.replacingOccurrences(of: "_", with: " ")
    }

    private func canonicalAvdName(_ raw: String) -> String {
        let underscored = raw.replacingOccurrences(of: " ", with: "_")
        if let match = avds.first(where: {
            $0.name == raw || $0.name == underscored || $0.displayName.caseInsensitiveCompare(raw) == .orderedSame
        }) {
            return match.name
        }
        return underscored
    }

    private var installTask: Task<Void, Never>?

    init() {
        let config = ProjectStore.load()
        projects = config.projects
        lastUsedAvd = config.lastUsedAvd
        defaultAvd = config.defaultAvd ?? config.lastUsedAvd
        selectedSerial = config.selectedSerial
        refreshCheckouts()
    }

    func refresh() async {
        if screenshotMode { return }
        async let avdList = EmulatorService.listAvds()
        async let deviceList = AdbService.devices()
        avds = await avdList
        adbDevices = await deviceList

        let previousSerials = avdSerials
        let previousNames = serialAvds
        let present = Set(adbDevices.map(\.serial))

        var mapping: [String: String] = [:]
        var names: [String: String] = [:]
        for device in adbDevices where device.isEmulator {
            if let raw = await AdbService.avdName(for: device.serial) {
                let name = canonicalAvdName(raw)
                names[device.serial] = name
                if device.state == "device" {
                    mapping[name] = device.serial
                }
            }
        }
        for (serial, name) in previousNames where present.contains(serial) && names[serial] == nil {
            names[serial] = name
        }
        for (name, serial) in previousSerials where mapping[name] == nil && present.contains(serial) {
            if adbDevices.contains(where: { $0.serial == serial && $0.state == "device" }) {
                mapping[name] = serial
                names[serial] = names[serial] ?? name
            }
        }
        avdSerials = mapping
        serialAvds = names
        refreshCheckouts()

        if defaultAvd == nil || !(avds.contains { $0.name == defaultAvd }) {
            defaultAvd = avds.first?.name
            persist()
        }

        if let selectedSerial, !adbDevices.contains(where: { $0.serial == selectedSerial && $0.state == "device" }) {
            self.selectedSerial = adbDevices.first(where: { $0.state == "device" })?.serial
            persist()
        }
    }

    func setDefaultAvd(_ avd: String) {
        defaultAvd = avd
        persist()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != launchAtLoginEnabled else { return }
        toggleLaunchAtLogin()
    }

    func select(device: DeviceItem) {
        selectedSerial = device.serial
        persist()
    }

    func start(avd: String) {
        guard !isBusy else { return }
        busyDeviceID = "avd:\(avd)"
        runExclusive {
            try EmulatorService.start(avd: avd)
            let serial = try await EmulatorService.waitUntilRunning(avd: avd)
            self.selectedSerial = serial
            self.persist()
            await self.refresh()
        }
    }

    func stop(serial: String) {
        guard !isBusy else { return }
        busyDeviceID = devices.first(where: { $0.serial == serial })?.id ?? "emu:\(serial)"
        runExclusive {
            try await AdbService.killEmulator(serial: serial)
            try await Task.sleep(for: .seconds(1))
            await self.refresh()
        }
    }

    func mainCheckout(for project: RegisteredProject) -> Checkout? {
        checkouts[project.id]?.first(where: \.isMain)
    }

    func extraWorktrees(for project: RegisteredProject) -> [Checkout] {
        (checkouts[project.id] ?? []).filter { !$0.isMain }
    }

    func switchableBranches(for project: RegisteredProject) -> [String] {
        let all = Git.localBranches(in: project.mainURL)
        let mainPath = project.mainURL.standardizedFileURL.path
        let current = mainCheckout(for: project)?.branch
        let checkedOutElsewhere = Set(
            Git.worktrees(in: project.mainURL)
                .filter { $0.path.standardizedFileURL.path != mainPath }
                .compactMap(\.branch)
        )
        return all.filter { $0 == current || !checkedOutElsewhere.contains($0) }
    }

    func switchMainBranch(_ branch: String, project: RegisteredProject) {
        guard !isBusy else { return }
        runExclusive(status: "Checking out \(branch)…") {
            try Git.checkout(branch: branch, in: project.mainURL)
            await self.refresh()
            self.status = "On \(branch)"
        }
    }

    func installFromMain(project: RegisteredProject) {
        guard let checkout = mainCheckout(for: project) else { return }
        install(project: project, checkout: checkout)
    }

    func selectedCheckout(for project: RegisteredProject) -> Checkout? {
        let rows = checkouts[project.id] ?? []
        if let path = project.selectedCheckoutPath,
           let match = rows.first(where: { $0.path.path == path }) {
            return match
        }
        return rows.first(where: \.isMain) ?? rows.first
    }

    func selectCheckout(_ checkout: Checkout, for project: RegisteredProject) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index].selectedCheckoutPath = checkout.path.path
        persist()
    }

    func installSelected(project: RegisteredProject) {
        guard let checkout = selectedCheckout(for: project) else { return }
        install(project: project, checkout: checkout)
    }

    func install(project: RegisteredProject, checkout: Checkout) {
        guard !isBusy else { return }
        installingCheckoutID = checkout.id
        log = ""
        lastRunFailed = false
        logExpanded = false
        runExclusive(status: "Installing \(checkout.label)…") {
            let serial = try await self.ensureTargetSerial()
            try await BuildService.install(
                project: project,
                checkout: checkout,
                serial: serial,
                onOutput: { chunk in
                    Task { @MainActor in
                        self.appendLog(chunk)
                    }
                }
            )
            self.status = "Installed \(checkout.label)"
        }
    }

    func cancel() {
        installTask?.cancel()
        appendLog("\nCancelled.\n")
        isBusy = false
        status = "Cancelled"
        installingCheckoutID = nil
    }

    func registerProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        panel.message = "Pick the repo (or its android/ folder). Worktrees are discovered automatically."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let project = try ProjectRegistrar.register(picked: url)
            if let existing = projects.firstIndex(where: { $0.mainPath == project.mainPath }) {
                projects[existing] = RegisteredProject(
                    id: projects[existing].id,
                    name: project.name,
                    mainPath: project.mainPath,
                    gradleRootRelative: project.gradleRootRelative,
                    assembleTask: projects[existing].assembleTask,
                    kind: project.kind,
                    selectedCheckoutPath: projects[existing].selectedCheckoutPath
                )
            } else {
                projects.append(project)
            }
            persist()
            refreshCheckouts()
            status = "Added \(project.name)"
        } catch {
            status = error.localizedDescription
        }
    }

    func remove(project: RegisteredProject) {
        projects.removeAll { $0.id == project.id }
        checkouts[project.id] = nil
        persist()
    }

    func toggleLaunchAtLogin() {
        do {
            try LaunchAtLogin.setEnabled(!launchAtLoginEnabled)
            launchAtLoginEnabled = LaunchAtLogin.isEnabled
        } catch {
            status = error.localizedDescription
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    func checkForUpdates(automatic: Bool) {
        Task { await performUpdateCheck(automatic: automatic) }
    }

    private func performUpdateCheck(automatic: Bool) async {
        if case .checking = updatePhase { return }
        if case .installing = updatePhase { return }
        if automatic && isBusy { return }

        updatePhase = .checking
        do {
            guard let release = try await UpdateService.latestRelease() else {
                updatePhase = automatic ? .idle : .upToDate
                return
            }
            if release.build <= UpdateService.currentBuild {
                updatePhase = automatic ? .idle : .upToDate
                return
            }
            if automatic && UpdateService.isLocalBuildNewer(than: release) {
                updatePhase = .idle
                return
            }
            updatePhase = .installing(release.displayVersion)
            status = "Updating to \(release.displayVersion)…"
            lastRunFailed = false
            try await UpdateService.downloadAndInstall(release)
            status = "Restarting…"
            NSApp.terminate(nil)
        } catch {
            updatePhase = .failed(error.localizedDescription)
            if !automatic {
                status = error.localizedDescription
                lastRunFailed = true
            } else {
                updatePhase = .idle
            }
        }
    }

    private func ensureTargetSerial() async throws -> String {
        if let selectedSerial,
           adbDevices.contains(where: { $0.serial == selectedSerial && $0.state == "device" }) {
            return selectedSerial
        }

        let connected = await AdbService.devices().filter { $0.state == "device" }
        if let physical = connected.first(where: { !$0.isEmulator }) {
            selectedSerial = physical.serial
            persist()
            return physical.serial
        }
        if let emulator = connected.first(where: { $0.isEmulator }) {
            selectedSerial = emulator.serial
            persist()
            return emulator.serial
        }

        let avd = defaultAvd ?? avds.first?.name
        guard let avd else {
            throw CommandError(message: "No device connected and no AVD to start")
        }
        appendLog("No device connected — starting \(avd.replacingOccurrences(of: "_", with: " "))\n")
        try EmulatorService.start(avd: avd)
        let serial = try await EmulatorService.waitUntilRunning(avd: avd)
        selectedSerial = serial
        persist()
        await refresh()
        return serial
    }

    private func runExclusive(status: String? = nil, work: @escaping () async throws -> Void) {
        isBusy = true
        if let status {
            self.status = status
        }
        installTask = Task {
            do {
                try await work()
            } catch is CancellationError {
                self.status = "Cancelled"
                self.lastRunFailed = true
            } catch {
                self.status = error.localizedDescription
                self.lastRunFailed = true
                self.logExpanded = true
                self.appendLog("\n\(error.localizedDescription)\n")
            }
            self.isBusy = false
            self.installingCheckoutID = nil
            self.busyDeviceID = nil
        }
    }

    private func refreshCheckouts() {
        var next: [UUID: [Checkout]] = [:]
        for project in projects {
            next[project.id] = ProjectRegistrar.liveCheckouts(for: project)
        }
        checkouts = next
    }

    func applyScreenshotFixture() {
        screenshotMode = true
        lastRunFailed = false
        log = ""
        logExpanded = false
        status = nil
        updatePhase = .idle
        isBusy = false
        installingCheckoutID = nil
        busyDeviceID = nil
        launchAtLoginEnabled = false
        defaultAvd = "Pixel_9_Pro"
        selectedSerial = "emulator-5554"
        fixtureDevices = [
            DeviceItem(
                id: "avd:Pixel_9_Pro",
                title: "Pixel 9 Pro",
                subtitle: "AVD",
                serial: "emulator-5554",
                kind: .avd,
                avdName: "Pixel_9_Pro",
                isRunning: true,
                isDefault: true
            )
        ]
        let project = RegisteredProject(
            name: "Acme",
            mainPath: "/Users/demo/acme",
            gradleRootRelative: "android"
        )
        projects = [project]
        let gradle = URL(fileURLWithPath: "/Users/demo/acme/android")
        func tree(_ label: String, path: String, main: Bool = false) -> Checkout {
            Checkout(
                path: URL(fileURLWithPath: path),
                label: label,
                subtitle: path.replacingOccurrences(of: "/Users/demo", with: "~"),
                isMain: main,
                gradleRoot: gradle,
                branch: label
            )
        }
        checkouts[project.id] = [
            tree("main", path: "/Users/demo/acme", main: true),
            tree("feature-login", path: "/Users/demo/.t3/worktrees/acme/feature-login"),
            tree("fix-offline-sync", path: "/Users/demo/.t3/worktrees/acme/fix-offline-sync"),
            tree("pr-1842", path: "/Users/demo/.codex/worktrees/1842/acme"),
            tree("onboarding-carousel", path: "/Users/demo/.t3/worktrees/acme/onboarding-carousel")
        ]
    }

    private func persist() {
        guard !screenshotMode else { return }
        ProjectStore.save(AppConfig(
            projects: projects,
            lastUsedAvd: lastUsedAvd,
            defaultAvd: defaultAvd,
            selectedSerial: selectedSerial
        ))
    }

    private func appendLog(_ chunk: String) {
        log += chunk
        if log.count > 80_000 {
            log = String(log.suffix(60_000))
        }
    }

}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate
    case installing(String)
    case failed(String)
}

struct DeviceItem: Identifiable, Equatable {
    enum Kind {
        case avd
        case physical
    }

    var id: String
    var title: String
    var subtitle: String
    var serial: String?
    var kind: Kind
    var avdName: String?
    var isRunning: Bool
    var isDefault: Bool
}
