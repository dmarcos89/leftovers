import Foundation

/// Installed packages in projects nobody has touched for a while.
enum Dependencies {
    static let lockfiles: [String: [String]] = [
        "node_modules": ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb"],
        "vendor": ["composer.lock"],
        "venv": ["requirements.txt", "poetry.lock", "uv.lock", "Pipfile.lock"],
        ".venv": ["requirements.txt", "poetry.lock", "uv.lock", "Pipfile.lock"],
    ]
    private static let generated: Set<String> = [
        "node_modules", "vendor", "venv", ".venv", ".git", ".next", ".nuxt", ".turbo", ".cache", "dist", "build",
        "coverage", "__pycache__", ".DS_Store",
    ]

    /// `nil` when the folder isn't something this app knows how to reinstall.
    /// `reserved` lists folders held by open sessions, or is `nil` if that couldn't be read.
    static func evaluate(_ path: String, running: Running, reserved: Set<String>?, now: Date = Date(), measure: Bool = true) -> Leftover? {
        let project = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        guard Disk.isDirectory(path), let locks = lockfiles[name],
              let lock = locks.first(where: { FileManager.default.fileExists(atPath: project + "/" + $0) }),
              looksInstalled(path, name) else { return nil }

        let top = Shell.git(["rev-parse", "--show-toplevel"], in: project)
        let repo = top.ok ? top.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if let repo {
            let tracked = Shell.git(["ls-files", "-z", "--", path], in: repo)
            // A folder saved in Git is part of the project, not a leftover.
            guard tracked.ok, tracked.out.isEmpty else { return nil }
        }
        let root = repo ?? project
        guard let days = idleDays(root, isRepo: repo != nil, now: now), days >= Limits.idleDays else { return nil }

        var item = Leftover(id: "deps:\(path)", kind: .deps, title: "\((project as NSString).lastPathComponent)/\(name)",
                            detail: "Idle for \(days) days · reinstall from \(lock)", path: path,
                            size: measure ? Disk.reclaimable(path) : 0)
        item.blocked = reservation(root, reserved) ?? running.blocker(for: root) ?? (containsRepo(path) ? "Has a Git project inside" : nil)
        return item
    }

    private static func reservation(_ root: String, _ reserved: Set<String>?) -> String? {
        guard let reserved else { return "Couldn't check if it's in use" }
        return reserved.contains(Disk.real(root)) ? "In use by an open session" : nil
    }

    private static func looksInstalled(_ path: String, _ name: String) -> Bool {
        let has = { FileManager.default.fileExists(atPath: path + "/" + $0) }
        switch name {
        case "vendor": return has("autoload.php") && has("composer")
        case "venv", ".venv": return has("pyvenv.cfg")
        default: return true
        }
    }

    /// Packages installed from source can hold commits that exist nowhere else.
    private static func containsRepo(_ path: String) -> Bool {
        let fm = FileManager.default
        for a in (try? fm.contentsOfDirectory(atPath: path)) ?? [] {
            let first = path + "/" + a
            guard Disk.isDirectory(first) else { continue }
            if fm.fileExists(atPath: first + "/.git") { return true }
            for b in (try? fm.contentsOfDirectory(atPath: first)) ?? [] where Disk.isDirectory(first + "/" + b) {
                if fm.fileExists(atPath: first + "/" + b + "/.git") { return true }
            }
        }
        return false
    }

    /// Days since the last commit, Git activity or edited file, whichever is newest.
    static func idleDays(_ root: String, isRepo: Bool, now: Date) -> Int? {
        var newest = Date.distantPast
        if isRepo {
            let log = Shell.git(["log", "-1", "--format=%ct"], in: root)
            if let t = TimeInterval(log.out.trimmingCharacters(in: .whitespacesAndNewlines)) {
                newest = Date(timeIntervalSince1970: t)
            }
            guard let used = Worktrees.lastUsed(root) else { return nil }
            newest = max(newest, used)
        }
        let cutoff = now.addingTimeInterval(-Double(Limits.idleDays) * 86_400)
        newest = max(newest, newestFile(root, stopAfter: cutoff))
        guard newest > .distantPast else { return nil }
        return Int(now.timeIntervalSince(newest) / 86_400)
    }

    /// Stops as soon as it finds a file newer than `stopAfter`, since that already means "in use".
    private static func newestFile(_ dir: String, stopAfter: Date) -> Date {
        var newest = Date.distantPast
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where !generated.contains(name) {
            let path = dir + "/" + name
            var s = stat()
            guard lstat(path, &s) == 0 else { continue }
            if (s.st_mode & S_IFMT) == S_IFDIR {
                newest = max(newest, newestFile(path, stopAfter: stopAfter))
            } else {
                newest = max(newest, Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec)))
            }
            if newest > stopAfter { return newest }
        }
        return newest
    }
}
