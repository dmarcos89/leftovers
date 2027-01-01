import Foundation

/// What is running right now. Only sees the user's own programs, because the app has no admin rights.
struct Running {
    /// Working folders of every program, or `nil` if they could not be read.
    var folders: [(pid: Int32, path: String)]?
    var commands: [String]
    var bundleIDs: Set<String>

    static func now(bundleIDs: Set<String>) -> Running {
        let r = Shell.run("lsof", ["-nP", "-a", "-d", "cwd", "-u", "\(getuid())", "-Fpn"], timeout: 60)
        var folders: [(Int32, String)] = []
        var pid: Int32 = 0
        for line in r.out.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n" { folders.append((pid, String(line.dropFirst()))) }
        }
        // lsof exits with 1 over harmless warnings, so judge it by what it printed. This app always
        // shows up in its own list: an empty list means the check failed, not that nothing is running.
        let usable = !r.timedOut && !folders.isEmpty
        let ps = Shell.run("ps", ["-axo", "command="])
        return Running(folders: usable ? folders : nil,
                       commands: ps.out.split(separator: "\n").map(String.init),
                       bundleIDs: bundleIDs)
    }

    /// A reason to leave `path` alone, or `nil` when nothing is running inside it.
    func blocker(for path: String) -> String? {
        guard let folders else { return "Couldn't check what's running" }
        let target = Disk.real(path)
        let me = ProcessInfo.processInfo.processIdentifier
        guard let hit = folders.first(where: { $0.pid != me && Disk.isInside($0.path, target) }) else { return nil }
        return "In use by \(Self.name(of: hit.pid))"
    }

    static func name(of pid: Int32) -> String {
        let path = Shell.run("ps", ["-o", "comm=", "-p", "\(pid)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? "a program" : (path as NSString).lastPathComponent
    }

    static func startTime(of pid: Int32) -> String? {
        let s = Shell.run("ps", ["-o", "lstart=", "-p", "\(pid)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
