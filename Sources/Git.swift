import Foundation

struct GitWorktree: Equatable {
    var path: URL
    var head: String
    var branch: String?
}

enum Git {
    static func toplevel(at url: URL) -> URL? {
        guard let output = try? run(in: url, arguments: ["rev-parse", "--show-toplevel"]) else { return nil }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(fileURLWithPath: trimmed)
    }

    static func mainCheckout(from url: URL) -> URL {
        guard let common = try? run(in: url, arguments: ["rev-parse", "--git-common-dir"]) else {
            return toplevel(at: url) ?? url
        }
        let commonPath = common.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: URL
        if commonPath.hasPrefix("/") {
            resolved = URL(fileURLWithPath: commonPath)
        } else {
            resolved = url.appendingPathComponent(commonPath)
        }
        let standardized = resolved.standardizedFileURL
        if standardized.lastPathComponent == ".git" {
            return standardized.deletingLastPathComponent()
        }
        return toplevel(at: url) ?? url
    }

    static func worktrees(in repo: URL) -> [GitWorktree] {
        guard let output = try? run(in: repo, arguments: ["worktree", "list", "--porcelain"]) else {
            return [GitWorktree(path: repo, head: "", branch: nil)]
        }
        return parsePorcelain(output)
    }

    static func run(in directory: URL, arguments: [String]) throws -> String {
        let git = "/usr/bin/git"
        return try ProcessRunner.runSync(
            executable: FileManager.default.isExecutableFile(atPath: git) ? git : "/usr/bin/git",
            arguments: arguments,
            directory: directory
        )
    }

    static func parsePorcelain(_ text: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var currentPath: String?
        var currentHead: String?
        var currentBranch: String?
        var detached = false

        func flush() {
            guard let path = currentPath else { return }
            result.append(GitWorktree(
                path: URL(fileURLWithPath: path),
                head: currentHead ?? "",
                branch: detached ? nil : currentBranch
            ))
            currentPath = nil
            currentHead = nil
            currentBranch = nil
            detached = false
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.isEmpty {
                flush()
                continue
            }
            if line.hasPrefix("worktree ") {
                currentPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("HEAD ") {
                currentHead = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst("branch ".count))
                currentBranch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            } else if line == "detached" {
                detached = true
            }
        }
        flush()
        return result
    }

    static func localBranches(in repo: URL) -> [String] {
        guard let output = try? run(
            in: repo,
            arguments: ["for-each-ref", "--format=%(refname:short)", "refs/heads/"]
        ) else { return [] }
        return output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func checkout(branch: String, in repo: URL) throws {
        _ = try run(in: repo, arguments: ["checkout", branch])
    }

    static func label(for worktree: GitWorktree, mainPath: URL) -> String {
        if let branch = worktree.branch {
            return stripAgentPrefix(branch)
        }
        let short = String(worktree.head.prefix(7))
        let last = worktree.path.lastPathComponent
        let parent = worktree.path.deletingLastPathComponent().lastPathComponent
        if short.isEmpty {
            return "\(parent)/\(last)"
        }
        return "\(parent)/\(last) · \(short)"
    }

    static func abbreviatedPath(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let path = url.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private static func stripAgentPrefix(_ branch: String) -> String {
        let prefixes = ["t3code/", "padam/", "claude/", "cursor/", "codex/"]
        for prefix in prefixes where branch.hasPrefix(prefix) {
            return String(branch.dropFirst(prefix.count))
        }
        return branch
    }
}
