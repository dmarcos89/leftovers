import AppKit

/// Read-only. Nothing in here changes a file.
struct Scanner {
    var roots: [String]
    var home = NSHomeDirectory()
    var ghostMinimum = Limits.ghostMinimum
    var folderMinimum = Limits.folderMinimum

    var registry: String { home + "/Library/Application Support/Claude/git-worktrees.json" }

    static func openApps() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }

    static func isApp(_ pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
    }

    func ghosts() -> (items: [Leftover], problem: String?) { GhostFiles.scan(minimum: ghostMinimum, isApp: Self.isApp) }

    func full(progress: (String) -> Void = { _ in }) -> ScanResult {
        var result = ScanResult()
        progress("Looking for ghost files")
        let g = ghosts()
        result.items += g.items
        if let p = g.problem { result.problems.append(p) }

        let running = Running.now(bundleIDs: Self.openApps())
        let roots = roots.map(Disk.real).filter(Disk.isDirectory)
        progress("Looking through your projects")
        var walk = ProjectWalk.run(roots: roots)

        let reserved = Worktrees.reservedPaths(registry: registry)
        if reserved == nil { result.problems.append("Couldn't read which worktrees are in use, so none are offered") }
        var removable: [String] = []
        for repo in walk.repos {
            let name = (repo as NSString).lastPathComponent
            guard let entries = Worktrees.list(repo: repo) else {
                result.problems.append("Git couldn't read \(name)")
                continue
            }
            for e in entries.dropFirst() where !e.bare && !e.prunable {
                progress("Checking worktrees in \(name)")
                var item = Worktrees.evaluate(e, repo: repo, context: .init(running: running, reserved: reserved ?? []))
                if reserved == nil { item.blocked = item.blocked ?? "Couldn't check if it's in use" }
                if item.canClean { removable.append(e.path) } else { walk.visit(e.path, depth: 0) }
                result.items.append(item)
            }
        }
        for path in walk.dependencyFolders where !removable.contains(where: { Disk.isInside(path, $0) }) {
            progress("Checking \(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent)")
            if let item = Dependencies.evaluate(path, running: running, reserved: reserved), item.size >= folderMinimum {
                result.items.append(item)
            }
        }
        progress("Measuring caches")
        for place in Caches.places(home: home) {
            if let item = Caches.evaluate(place, home: home, running: running), item.size >= folderMinimum {
                result.items.append(item)
            }
        }
        result.items.sort { $0.size > $1.size }
        result.finishedAt = Date()
        return result
    }
}
