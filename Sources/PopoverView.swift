import SwiftUI

@MainActor
struct PopoverView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                devicesSection
                projectsSection
                if model.isBusy || model.lastRunFailed || model.logExpanded {
                    if model.busyDeviceID == nil {
                        statusSection
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()
            settingsSection
        }
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .background(PopoverSizeSync())
        .task {
            await model.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !model.isBusy {
                    await model.refresh()
                }
            }
        }
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.devices.isEmpty {
                Text("No devices")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.devices) { device in
                    DeviceRow(
                        device: device,
                        isSelected: model.hasMultipleRunningDevices
                            && device.serial != nil
                            && device.serial == model.selectedSerial,
                        isBusy: model.isBusy,
                        isActing: model.busyDeviceID == device.id
                    )
                }
            }
        }
    }

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.projects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No project yet")
                        .font(.callout)
                    Text("Add a git repo. Worktrees show up automatically — you don’t add those separately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(model.projects) { project in
                    ProjectRow(project: project)
                }
            }
        }
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if model.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(model.status ?? (model.lastRunFailed ? "Failed" : "Done"))
                    .font(.caption)
                    .foregroundStyle(model.lastRunFailed ? .red : .secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if model.isBusy {
                    Button("Cancel") {
                        model.cancel()
                    }
                    .controlSize(.mini)
                }
                if !model.log.isEmpty {
                    Button {
                        model.logExpanded.toggle()
                    } label: {
                        Image(systemName: model.logExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Build log")
                }
            }
            if model.logExpanded, !model.log.isEmpty {
                ScrollView {
                    Text(model.log)
                        .font(.system(.caption2, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 120)
            }
        }
    }

    private var settingsSection: some View {
        VStack(spacing: 0) {
            SettingsButtonRow(title: "Add project") {
                model.registerProject()
            }
            SettingsToggleRow(
                title: "Open at login",
                isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                )
            )
            SettingsButtonRow(
                title: model.updateRowTitle,
                detail: UpdateService.currentDisplayVersion
            ) {
                model.checkForUpdates(automatic: false)
            }
            .disabled(model.isUpdateInFlight)
            SettingsButtonRow(title: "Quit Sideload", isDestructive: false) {
                model.quit()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

@MainActor
private struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    var device: DeviceItem
    var isSelected: Bool
    var isBusy: Bool
    var isActing: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(device.isRunning ? Color.green : Color.secondary.opacity(0.28))
                .frame(width: 7, height: 7)
            Text(device.title)
                .font(.callout)
                .lineLimit(1)
            if device.isDefault {
                Text("Default")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            } else if let avd = device.avdName {
                Button {
                    model.setDefaultAvd(avd)
                } label: {
                    Image(systemName: "star")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Set as Default")
            }
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if device.kind == .avd {
                if isActing {
                    ProgressView()
                        .controlSize(.small)
                } else if device.isRunning, let serial = device.serial {
                    Button("Stop") {
                        model.stop(serial: serial)
                    }
                    .controlSize(.small)
                    .disabled(isBusy)
                } else if let avd = device.avdName {
                    Button("Start") {
                        model.start(avd: avd)
                    }
                    .controlSize(.small)
                    .disabled(isBusy)
                }
            } else if !device.isRunning {
                Text(device.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if device.serial != nil {
                model.select(device: device)
            }
        }
        .contextMenu {
            if let avd = device.avdName {
                Button(device.isDefault ? "Default emulator" : "Set as Default") {
                    model.setDefaultAvd(avd)
                }
                .disabled(device.isDefault)
            }
        }
    }
}

@MainActor
private struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    var project: RegisteredProject

    var body: some View {
        let worktrees = model.extraWorktrees(for: project)
        let installingMain = model.mainCheckout(for: project).map { model.installingCheckoutID == $0.id } ?? false

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(project.name)
                    .font(.headline)
                Spacer()
                Menu {
                    Button("Remove", role: .destructive) {
                        model.remove(project: project)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help("Project settings")
            }

            HStack(alignment: .center, spacing: 8) {
                if let main = model.mainCheckout(for: project) {
                    BranchPicker(
                        current: main.branch ?? main.label,
                        currentLabel: main.label,
                        branches: model.switchableBranches(for: project),
                        isDisabled: model.isBusy
                    ) { branch in
                        model.switchMainBranch(branch, project: project)
                    }
                } else {
                    Text("No checkout")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if installingMain {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Install") {
                    model.installFromMain(project: project)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isBusy || model.mainCheckout(for: project) == nil)
            }

            if !worktrees.isEmpty {
                WorktreePickerButton(
                    worktrees: worktrees,
                    isBusy: model.isBusy,
                    installingID: model.installingCheckoutID
                ) { checkout in
                    model.install(project: project, checkout: checkout)
                }
            }
        }
    }
}

@MainActor
private struct BranchPicker: View {
    var current: String
    var currentLabel: String
    var branches: [String]
    var isDisabled: Bool
    var onSelect: (String) -> Void

    @State private var isOpen = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filtered: [String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return branches }
        return branches.filter { $0.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(currentLabel)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help("Switch branch in the main checkout")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                TextField("Search branches", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .padding(10)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if filtered.isEmpty {
                            Text("No matches")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(12)
                        }
                        ForEach(filtered, id: \.self) { branch in
                            Button {
                                if branch != current {
                                    onSelect(branch)
                                }
                                isOpen = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 12)
                                        .opacity(branch == current ? 1 : 0)
                                    Text(branch)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .background(branch == current ? Color.accentColor.opacity(0.12) : Color.clear)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(width: 260, height: 280)
            .onAppear {
                query = ""
                searchFocused = true
            }
        }
    }
}

@MainActor
private struct WorktreePickerButton: View {
    @Environment(AppModel.self) private var model
    var worktrees: [Checkout]
    var isBusy: Bool
    var installingID: String?
    var onInstall: (Checkout) -> Void

    @State private var isOpen = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filtered: [Checkout] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return worktrees }
        return worktrees.filter {
            $0.label.localizedCaseInsensitiveContains(needle)
                || $0.subtitle.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 4) {
                Text("Worktrees")
                Text("\(worktrees.count)")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .buttonStyle(.plain)
        .help("Install from a local worktree without changing the main checkout")
        .popover(isPresented: Binding(
            get: { isOpen || model.screenshotWorktreesOpen },
            set: { open in
                isOpen = open
                if !open { model.screenshotWorktreesOpen = false }
            }
        ), arrowEdge: .bottom) {
            VStack(spacing: 0) {
                TextField("Search worktrees", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .padding(10)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if filtered.isEmpty {
                            Text("No matches")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(12)
                        }
                        ForEach(filtered) { checkout in
                            HStack(alignment: .center, spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(checkout.label)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(checkout.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                if installingID == checkout.id {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Button("Install") {
                                    onInstall(checkout)
                                }
                                .controlSize(.small)
                                .disabled(isBusy)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                        }
                    }
                }
            }
            .frame(
                width: 300,
                height: min(320, 56 + CGFloat(max(filtered.count, 1)) * 44)
            )
            .onAppear {
                query = ""
                searchFocused = true
            }
        }
    }
}

@MainActor
private struct SettingsToggleRow: View {
    var title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                SettingsCheckmark(isOn: isOn)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private struct SettingsButtonRow: View {
    var title: String
    var detail: String? = nil
    var isDestructive: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(isDestructive ? .red : .primary)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private struct SettingsCheckmark: View {
    var isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(isOn ? Color.accentColor : Color.clear)
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(isOn ? Color.accentColor : Color.secondary.opacity(0.55), lineWidth: 1.25)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 14, height: 14)
    }
}

private struct SizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

@MainActor
private struct PopoverSizeSync: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(key: SizeKey.self, value: geo.size)
        }
        .onPreferenceChange(SizeKey.self) { size in
            guard size.width > 0, size.height > 0 else { return }
            AppDelegate.shared.fitPopover(to: size)
        }
    }
}
