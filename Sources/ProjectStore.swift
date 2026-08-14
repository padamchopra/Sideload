import Foundation

enum ProjectKind: String, Codable {
    case android
}

struct RegisteredProject: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var mainPath: String
    var gradleRootRelative: String
    var assembleTask: String
    var kind: ProjectKind
    var selectedCheckoutPath: String?

    var mainURL: URL { URL(fileURLWithPath: mainPath) }

    init(
        id: UUID = UUID(),
        name: String,
        mainPath: String,
        gradleRootRelative: String,
        assembleTask: String = "assembleDebug",
        kind: ProjectKind = .android,
        selectedCheckoutPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.mainPath = mainPath
        self.gradleRootRelative = gradleRootRelative
        self.assembleTask = assembleTask
        self.kind = kind
        self.selectedCheckoutPath = selectedCheckoutPath
    }
}

struct AppConfig: Codable {
    var projects: [RegisteredProject]
    var lastUsedAvd: String?
    var defaultAvd: String?
    var selectedSerial: String?
}

struct Checkout: Identifiable, Equatable {
    var id: String { path.path }
    var path: URL
    var label: String
    var subtitle: String
    var isMain: Bool
    var gradleRoot: URL
    var branch: String?
}

enum ProjectStore {
    static var configURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Sideload", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("config.json")
    }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL) else {
            return AppConfig(projects: [], lastUsedAvd: nil, selectedSerial: nil)
        }
        return (try? JSONDecoder().decode(AppConfig.self, from: data))
            ?? AppConfig(projects: [], lastUsedAvd: nil, selectedSerial: nil)
    }

    static func save(_ config: AppConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        try? data.write(to: configURL, options: .atomic)
    }
}

enum ProjectRegistrar {
    static func register(picked: URL) throws -> RegisteredProject {
        let (main, gradleRelative) = try resolveAndroidProject(picked: picked)
        let name = displayName(main: main, gradleRelative: gradleRelative)
        return RegisteredProject(
            name: name,
            mainPath: main.path,
            gradleRootRelative: gradleRelative
        )
    }

    static func liveCheckouts(for project: RegisteredProject) -> [Checkout] {
        let main = project.mainURL
        guard FileManager.default.fileExists(atPath: main.path) else { return [] }

        let trees = Git.worktrees(in: main)
        let checkouts: [Checkout] = trees.compactMap { tree in
            guard FileManager.default.fileExists(atPath: tree.path.path) else { return nil }
            guard let gradleRoot = gradleRoot(in: tree.path, relative: project.gradleRootRelative) else {
                return nil
            }
            let isMain = tree.path.standardizedFileURL.path == main.standardizedFileURL.path
            return Checkout(
                path: tree.path,
                label: Git.label(for: tree, mainPath: main),
                subtitle: Git.abbreviatedPath(tree.path),
                isMain: isMain,
                gradleRoot: gradleRoot,
                branch: tree.branch
            )
        }

        return checkouts.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }

    static func gradleRoot(in checkout: URL, relative: String) -> URL? {
        let root = relative == "." ? checkout : checkout.appendingPathComponent(relative)
        return hasSettings(root) ? root : nil
    }

    private static func resolveAndroidProject(picked: URL) throws -> (main: URL, gradleRelative: String) {
        var candidate = picked.standardizedFileURL
        if candidate.hasDirectoryPath == false {
            candidate = candidate.deletingLastPathComponent()
        }

        let gradleDir: URL
        if hasSettings(candidate) {
            gradleDir = candidate
        } else if hasSettings(candidate.appendingPathComponent("android")) {
            gradleDir = candidate.appendingPathComponent("android")
        } else {
            throw CommandError(message: "No Android Gradle project at \(Git.abbreviatedPath(picked))")
        }

        let gitRoot = Git.toplevel(at: gradleDir) ?? Git.toplevel(at: candidate)
        let main = gitRoot.map { Git.mainCheckout(from: $0) } ?? candidate
        let relative = relativePath(from: main, to: gradleDir)
        return (main, relative.isEmpty ? "." : relative)
    }

    private static func displayName(main: URL, gradleRelative: String) -> String {
        let gradleRoot = gradleRelative == "." ? main : main.appendingPathComponent(gradleRelative)
        if let name = rootProjectName(at: gradleRoot), !name.isEmpty {
            return name
        }
        return main.lastPathComponent
    }

    private static func rootProjectName(at gradleRoot: URL) -> String? {
        let files = ["settings.gradle.kts", "settings.gradle"]
        for file in files {
            let url = gradleRoot.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if let match = text.range(of: #"rootProject\.name\s*=\s*"([^"]+)""#, options: .regularExpression) {
                let snippet = String(text[match])
                if let start = snippet.firstIndex(of: "\""),
                   let end = snippet.lastIndex(of: "\""),
                   start < end {
                    let innerStart = snippet.index(after: start)
                    return String(snippet[innerStart..<end])
                }
            }
        }
        return nil
    }

    private static func hasSettings(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent("settings.gradle.kts").path)
            || fm.fileExists(atPath: url.appendingPathComponent("settings.gradle").path)
    }

    private static func relativePath(from base: URL, to url: URL) -> String {
        let baseParts = base.standardizedFileURL.pathComponents
        let urlParts = url.standardizedFileURL.pathComponents
        guard urlParts.starts(with: baseParts) else { return url.lastPathComponent }
        let rel = urlParts.dropFirst(baseParts.count)
        return rel.joined(separator: "/")
    }
}
