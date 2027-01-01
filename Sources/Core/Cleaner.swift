import AppKit

enum Outcome: Equatable {
    case cleaned
    case skipped(String)
    /// The program was asked to stop but is still running.
    case stillRunning
}

/// The only steps that change anything. Tests replace them with recorders, so tests can't delete or stop anything.
struct Effects {
    var delete: (_ path: String) throws -> Void
    var removeWorktree: (_ repo: String, _ path: String) -> ShellResult
    var stop: (_ process: ProcessRef, _ force: Bool) -> Bool

    static let live = Effects(
        // Links are removed, never followed.
        delete: { try FileManager.default.removeItem(atPath: $0) },
        // Without --force, Git itself also refuses if there is unsaved work. The branch is kept.
        removeWorktree: { Shell.git(["worktree", "remove", "--", $1], in: $0, timeout: 600) },
        stop: { p, force in
            if p.isApp, let app = NSRunningApplication(processIdentifier: p.pid) {
                return force ? app.forceTerminate() : app.terminate()
            }
            return kill(p.pid, force ? SIGKILL : SIGTERM) == 0
        })
}

/// Decides what may go. Every item is checked again right before it is cleaned.
struct Cleaner {
    var scanner: Scanner
    var effects = Effects.live
    var stopPatience: TimeInterval = 20

    func clean(_ item: Leftover, force: Bool = false) -> Outcome {
        switch item.kind {
        case .ghost: return stop(item, force: force)
        case .worktree: return removeWorktree(item)
        case .deps: return removeDependencies(item)
        case .cache: return emptyCache(item)
        }
    }

    private func running() -> Running { Running.now(bundleIDs: Scanner.openApps()) }

    private func stop(_ item: Leftover, force: Bool) -> Outcome {
        guard let p = item.process, p.pid > 1, p.pid != getpid() else { return .skipped("Nothing to stop") }
        // The pid may belong to another program by now, so the start time has to match too.
        guard Running.startTime(of: p.pid) == p.startedAt else { return .skipped("It already stopped") }
        let now = scanner.ghosts()
        if let problem = now.problem { return .skipped(problem) }
        guard let fresh = now.items.first(where: { $0.id == item.id }) else { return .skipped("It no longer holds the file") }
        if let reason = fresh.blocked { return .skipped(reason) }

        guard effects.stop(p, force) else { return .skipped("macOS didn't allow it") }
        let deadline = Date().addingTimeInterval(stopPatience)
        while Date() < deadline {
            if Running.startTime(of: p.pid) != p.startedAt { return .cleaned }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return .stillRunning
    }

    private func removeWorktree(_ item: Leftover) -> Outcome {
        guard let repo = item.repo, let entries = Worktrees.list(repo: repo) else { return .skipped("Git couldn't read it") }
        guard let e = entries.dropFirst().first(where: { $0.path == item.path }) else { return .skipped("Already gone") }
        guard e.head == item.head else { return .skipped("It changed since the scan") }
        guard let reserved = Worktrees.reservedPaths(registry: scanner.registry) else {
            return .skipped("Couldn't check if it's in use")
        }
        let fresh = Worktrees.evaluate(e, repo: repo, context: .init(running: running(), reserved: reserved), measure: false)
        if let reason = fresh.blocked { return .skipped(reason) }
        guard fresh.warning == item.warning else { return .skipped("It changed since the scan") }
        let r = effects.removeWorktree(repo, e.path)
        return r.ok ? .cleaned : .skipped(firstLine(r.err) ?? "Git refused to remove it")
    }

    private func removeDependencies(_ item: Leftover) -> Outcome {
        let path = item.path
        guard ProjectWalk.dependencyNames.contains((path as NSString).lastPathComponent),
              path == Disk.real(path), isAllowed(path) else { return .skipped("Outside your project folders") }
        guard Disk.isDirectory(path) else { return .skipped("Already gone") }
        guard let fresh = Dependencies.evaluate(path, running: running(),
                                                 reserved: Worktrees.reservedPaths(registry: scanner.registry), measure: false) else {
            return .skipped("The project changed since the scan")
        }
        if let reason = fresh.blocked { return .skipped(reason) }
        return delete([path])
    }

    /// Worktrees can live outside the picked folders, so those found through Git count as allowed too.
    private func isAllowed(_ path: String) -> Bool {
        let roots = scanner.roots.map(Disk.real)
        if roots.contains(where: { path != $0 && Disk.isInside(path, $0) }) { return true }
        let common = Shell.git(["rev-parse", "--path-format=absolute", "--git-common-dir"],
                               in: (path as NSString).deletingLastPathComponent)
        let main = Disk.real(common.out.trimmingCharacters(in: .whitespacesAndNewlines))
        return common.ok && roots.contains { Disk.isInside(main, $0) }
    }

    private func emptyCache(_ item: Leftover) -> Outcome {
        guard let place = Caches.places(home: scanner.home).first(where: { "cache:\($0.folders[0])" == item.id }),
              let fresh = Caches.evaluate(place, home: scanner.home, running: running(), measure: false) else {
            return .skipped("Already gone")
        }
        if let reason = fresh.blocked { return .skipped(reason) }
        let folders = place.folders.map { scanner.home + "/" + $0 }.filter { Disk.isDirectory($0) }
        return delete(folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 }
        })
    }

    /// A last guard that holds even if a check above has a bug: only things inside the home folder or a
    /// picked folder, and never one of those folders, a folder around them, or something directly in home.
    func mayDelete(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("/../"), !path.hasSuffix("/..") else { return false }
        let home = Disk.real(scanner.home), roots = scanner.roots.map(Disk.real)
        let parent = Disk.real((path as NSString).deletingLastPathComponent)
        let real = parent + "/" + (path as NSString).lastPathComponent
        guard !([home] + roots).contains(where: { Disk.isInside($0, real) }), parent != home, parent != "/" else { return false }
        return ([home] + roots).contains { Disk.isInside(real, $0) }
    }

    private func delete(_ paths: [String]) -> Outcome {
        guard paths.allSatisfy(mayDelete) else { return .skipped("Outside your project folders") }
        var failed = 0
        for path in paths {
            do { try effects.delete(path) } catch { failed += 1 }
        }
        return failed == 0 ? .cleaned : .skipped("Some files couldn't be deleted")
    }

    private func firstLine(_ s: String) -> String? { s.split(separator: "\n").first.map(String.init) }
}

enum FreeSpace {
    /// macOS hands space back a little after files are deleted, so wait for the number to settle.
    static func gained(since before: Int64, expecting: Int64, patience: TimeInterval) -> Int64 {
        let deadline = Date().addingTimeInterval(patience)
        var gain = Disk.space().free - before
        while gain < expecting * 9 / 10, Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            gain = Disk.space().free - before
        }
        return max(0, gain)
    }
}
