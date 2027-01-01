import Foundation

/// Deleted files whose space is still taken because a program keeps them open.
enum GhostFiles {
    struct Held { var pid: Int32; var name: String; var size: Int64; var path: String; var key: String }

    static func scan(minimum: Int64, isApp: (Int32) -> Bool) -> (items: [Leftover], problem: String?) {
        let r = Shell.run("lsof", ["-nP", "-a", "+L1", "-u", "\(getuid())", "-FpcftDsin"], timeout: 60)
        if r.timedOut || r.status > 1 { return ([], "Couldn't check for ghost files") }
        var byProcess: [Int32: [Held]] = [:]
        var seen = Set<String>()
        // Several programs can hold the same file. Count it once, for the first one.
        for h in parse(r.out) where seen.insert(h.key).inserted { byProcess[h.pid, default: []].append(h) }
        var items: [Leftover] = []
        for (pid, files) in byProcess {
            let size = files.reduce(0) { $0 + $1.size }
            guard size >= minimum, let started = Running.startTime(of: pid) else { continue }
            let exe = Shell.run("ps", ["-o", "comm=", "-p", "\(pid)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = exe.isEmpty ? files[0].name : (exe as NSString).lastPathComponent
            let biggest = files.max { $0.size < $1.size }!
            var item = Leftover(id: "ghost:\(pid):\(started)", kind: .ghost, title: name,
                                detail: describe(pid: pid, files: files.count),
                                path: biggest.path, size: size)
            item.process = ProcessRef(pid: pid, name: name, startedAt: started, isApp: isApp(pid))
            if isSystem(exe) { item.blocked = "Part of macOS. Restarting your Mac frees this." }
            items.append(item)
        }
        return (items.sorted { $0.size > $1.size }, nil)
    }

    static func parse(_ out: String) -> [Held] {
        var found: [Held] = []
        var pid: Int32 = 0, command = "", type = "", device = "", inode = "", size: Int64 = 0
        for line in out.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": command = value
            case "f": type = ""; device = ""; inode = ""; size = 0
            case "t": type = value
            case "D": device = value
            case "s": size = Int64(value) ?? 0
            case "i": inode = value
            case "n":
                if type == "REG", size > 0 {
                    found.append(Held(pid: pid, name: command, size: size, path: value, key: "\(device):\(inode)"))
                }
            default: break
            }
        }
        return found
    }

    static func isSystem(_ exe: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { exe.hasPrefix($0) }
    }

    private static func describe(pid: Int32, files: Int) -> String {
        let up = Shell.run("ps", ["-o", "etime=", "-p", "\(pid)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let net = Shell.run("lsof", ["-nP", "-a", "-p", "\(pid)", "-i", "-sTCP:ESTABLISHED", "-Fn"], timeout: 15).out
        let connections = net.split(separator: "\n").filter { $0.first == "n" }.count
        let c = connections == 0 ? "nothing connected" : connections == 1 ? "1 connection" : "\(connections) connections"
        return "Running for \(readable(etime: up)) · \(c)"
    }

    /// Turns `ps` uptime such as `12-03:04:05` into words.
    static func readable(etime: String) -> String {
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let dayParts = etime.split(separator: "-")
        if dayParts.count == 2, let d = Int(dayParts[0]) { return unit(d, "day") }
        let t = etime.split(separator: ":").compactMap { Int($0) }
        if t.count == 3 { return unit(t[0], "hour") }
        if t.count == 2 { return t[0] == 0 ? "under a minute" : unit(t[0], "minute") }
        return "an unknown time"
    }
}
