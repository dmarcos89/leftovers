import Foundation

/// Extra Git checkouts left behind after their branch was merged.
enum Worktrees {
    struct Entry: Equatable {
        var path: String
        var head = ""
        var branch: String?
        var locked = false
        var prunable = false
        var bare = false
    }

    struct Context {
        var running: Running
        /// Worktrees that another app has reserved for an open session.
        var reserved: Set<String>
        var now = Date()
    }

    static func list(repo: String) -> [Entry]? {
        let r = Shell.git(["worktree", "list", "--porcelain", "-z"], in: repo)
        return r.ok ? parse(r.out) : nil
    }

    static func parse(_ out: String) -> [Entry] {
        var entries: [Entry] = []
        for field in out.split(separator: "\0", omittingEmptySubsequences: true) {
            let parts = field.split(separator: " ", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            if parts[0] == "worktree" { entries.append(Entry(path: value)); continue }
            guard !entries.isEmpty else { continue }
            let i = entries.count - 1
            switch parts[0] {
            case "HEAD": entries[i].head = value
            case "branch": entries[i].branch = value.hasPrefix("refs/heads/") ? String(value.dropFirst(11)) : value
            case "locked": entries[i].locked = true
            case "prunable": entries[i].prunable = true
            case "bare": entries[i].bare = true
            default: break
            }
        }
        return entries
    }

    /// Every check, cheapest first. Any doubt keeps the worktree.
    static func evaluate(_ e: Entry, repo: String, context: Context, measure: Bool = true) -> Leftover {
        let repoName = (repo as NSString).lastPathComponent
        var item = Leftover(id: "worktree:\(e.path)", kind: .worktree,
                            title: (e.path as NSString).lastPathComponent, detail: repoName, path: e.path,
                            size: measure ? Disk.reclaimable(e.path) : 0)
        item.repo = repo
        item.head = e.head
        let verdict = check(e, context: context)
        item.blocked = verdict.blocked
        item.detail = verdict.note.map { "\(repoName) · \($0)" } ?? repoName
        if item.blocked == nil { item.warning = privateFiles(in: e.path) }
        return item
    }

    private static func check(_ e: Entry, context: Context) -> (blocked: String?, note: String?) {
        if e.locked { return ("Locked in Git", nil) }
        if Disk.isSymlink(e.path) || !Disk.isDirectory(e.path) { return ("Folder is missing", nil) }
        if context.reserved.contains(Disk.real(e.path)) { return ("In use by an open session", nil) }
        if let busy = context.running.blocker(for: e.path) { return (busy, nil) }

        let status = Shell.git(["status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none"], in: e.path)
        guard status.ok else { return ("Git couldn't read it", nil) }
        let changes = status.out.split(separator: "\n").count
        if changes > 0 { return ("\(changes) unsaved change\(changes == 1 ? "" : "s")", nil) }

        guard let used = lastUsed(e.path) else { return ("Couldn't tell when it was last used", nil) }
        let days = Int(context.now.timeIntervalSince(used) / 86_400)
        if days < Limits.worktreeQuietDays { return ("Used in the last \(Limits.worktreeQuietDays) days", nil) }

        if let pr = mergedPullRequest(e) { return (nil, "PR #\(pr) merged") }
        let ahead = Shell.git(["rev-list", "--count", "HEAD", "--not", "--remotes"], in: e.path)
        guard ahead.ok, let n = Int(ahead.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return ("Git couldn't compare it with the remote", nil)
        }
        if n > 0 { return ("\(n) commit\(n == 1 ? "" : "s") only on this Mac", nil) }
        let merged = Shell.git(["merge-base", "--is-ancestor", "HEAD", "refs/remotes/origin/HEAD"], in: e.path)
        return merged.ok ? (nil, "merged") : ("Not merged yet", nil)
    }

    /// When a checkout last changed branch, commit or staged files.
    static func lastUsed(_ path: String) -> Date? {
        let r = Shell.git(["rev-parse", "--absolute-git-dir"], in: path)
        guard r.ok else { return nil }
        let dir = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["HEAD", "index", "logs/HEAD"].compactMap {
            (try? FileManager.default.attributesOfItem(atPath: dir + "/" + $0))?[.modificationDate] as? Date
        }.max()
    }

    /// The merged pull request for this exact commit. A PR merged from an older commit doesn't count,
    /// because newer work would be lost.
    private static func mergedPullRequest(_ e: Entry) -> Int? {
        guard let branch = e.branch, Shell.find("gh") != nil else { return nil }
        let url = Shell.git(["remote", "get-url", "origin"], in: e.path).out
        guard url.contains("github.com") else { return nil }
        let r = Shell.run("gh", ["pr", "list", "--head", branch, "--state", "merged", "--limit", "10",
                                 "--json", "number,headRefOid"], in: e.path, timeout: 20)
        struct PR: Decodable { var number: Int; var headRefOid: String }
        guard r.ok, let prs = try? JSONDecoder().decode([PR].self, from: Data(r.out.utf8)) else { return nil }
        return prs.first { $0.headRefOid == e.head }?.number
    }

    /// Files Git ignores are deleted too. Name the ones that can't simply be downloaded or built again.
    private static func privateFiles(in path: String) -> String? {
        let r = Shell.git(["status", "--porcelain", "-z", "--ignored=traditional"], in: path)
        guard r.ok else { return "Couldn't list the files Git ignores" }
        let rebuilt = ProjectWalk.dependencyNames.union(
            ["dist", "build", ".next", ".nuxt", ".turbo", ".cache", "coverage", ".DS_Store", "__pycache__"])
        let names = r.out.split(separator: "\0").filter { $0.hasPrefix("!! ") }.map { String($0.dropFirst(3)) }
            .map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .filter { !rebuilt.contains(($0 as NSString).lastPathComponent) }
            .sorted { (isPrecious($0) ? 0 : 1, $0) < (isPrecious($1) ? 0 : 1, $1) }
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", ")
        return "Also deletes \(shown)" + (names.count > 3 ? " and \(names.count - 3) more files Git ignores" : "")
    }

    /// Settings, keys and local databases are named first, so a long list can't hide them.
    private static func isPrecious(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name.hasPrefix(".env") || ["sqlite", "sqlite3", "db", "pem", "key", "p12"].contains((name as NSString).pathExtension)
    }

    /// Reads which worktrees the desktop coding app holds for its sessions.
    /// Returns `nil` if the list exists but can't be understood.
    static func reservedPaths(registry: String) -> Set<String>? {
        guard FileManager.default.fileExists(atPath: registry) else { return [] }
        guard let data = FileManager.default.contents(atPath: registry),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let trees = json["worktrees"] as? [String: Any] else { return nil }
        var paths = Set<String>()
        for case let tree as [String: Any] in trees.values {
            if let path = tree["path"] as? String, let lease = tree["leasedBy"], !(lease is NSNull) {
                paths.insert(Disk.real(path))
            }
        }
        return paths
    }
}
