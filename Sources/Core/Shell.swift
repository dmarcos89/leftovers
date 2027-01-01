import Foundation

struct ShellResult {
    var status: Int32
    var out: String
    var err: String
    var timedOut: Bool
    var ok: Bool { status == 0 && !timedOut }
}

enum Shell {
    /// Apps opened from Finder get a short PATH, so tools are looked up here.
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    static func find(_ tool: String) -> String? {
        searchPaths.map { "\($0)/\(tool)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs a program directly, never through a shell, so paths are always passed as plain arguments.
    static func run(_ tool: String, _ args: [String], in dir: String? = nil, timeout: TimeInterval = 30) -> ShellResult {
        guard let exe = tool.hasPrefix("/") ? tool : find(tool) else {
            return ShellResult(status: 127, out: "", err: "\(tool) not found", timedOut: false)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let dir { p.currentDirectoryURL = URL(fileURLWithPath: dir) }
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("GIT_") { env[key] = nil }
        env["PATH"] = searchPaths.joined(separator: ":")
        env["LC_ALL"] = "C"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GH_PROMPT_DISABLED"] = "1"
        p.environment = env
        p.qualityOfService = .utility
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch {
            return ShellResult(status: 126, out: "", err: error.localizedDescription, timedOut: false)
        }
        // Both pipes are drained while the program runs, otherwise a full pipe would block it.
        let box = OutputBox()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) { box.out = outPipe.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: group) { box.err = errPipe.fileHandleForReading.readDataToEndOfFile() }
        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if exited.wait(timeout: .now() + 3) == .timedOut { kill(p.processIdentifier, SIGKILL); exited.wait() }
        }
        _ = group.wait(timeout: .now() + 5)
        return ShellResult(status: p.terminationStatus,
                           out: String(decoding: box.out, as: UTF8.self),
                           err: String(decoding: box.err, as: UTF8.self),
                           timedOut: timedOut)
    }

    static func git(_ args: [String], in dir: String, timeout: TimeInterval = 60) -> ShellResult {
        run("git", ["-c", "core.fsmonitor=false"] + args, in: dir, timeout: timeout)
    }

    private final class OutputBox: @unchecked Sendable {
        var out = Data()
        var err = Data()
    }
}
