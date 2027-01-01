import Foundation

enum Kind: String, Codable, CaseIterable, Identifiable {
    case ghost, worktree, deps, cache
    var id: String { rawValue }
}

/// One thing that could be cleaned up.
struct Leftover: Identifiable, Codable, Hashable {
    let id: String
    let kind: Kind
    var title: String
    var detail: String
    var path: String
    var size: Int64
    /// Why it must be left alone. `nil` means it passed every check.
    var blocked: String? = nil
    /// Something the user should know before agreeing to remove it.
    var warning: String? = nil
    /// The main checkout a worktree belongs to.
    var repo: String? = nil
    /// The commit a worktree was on when it was checked.
    var head: String? = nil
    /// The program holding a ghost file.
    var process: ProcessRef? = nil

    var canClean: Bool { blocked == nil }
}

struct ProcessRef: Codable, Hashable {
    var pid: Int32
    var name: String
    /// Start time as printed by `ps`. Together with the pid it identifies one run of a program.
    var startedAt: String
    /// A normal app with a window and a Quit command, rather than a background program.
    var isApp: Bool
}

struct ScanResult: Codable {
    var items: [Leftover] = []
    var problems: [String] = []
    var finishedAt: Date = .distantPast

    func of(_ kind: Kind) -> [Leftover] { items.filter { $0.kind == kind } }
}

enum Limits {
    /// Ghost files smaller than this are normal and not worth showing.
    static let ghostMinimum: Int64 = 100_000_000
    static let ghostAlert: Int64 = 5_000_000_000
    static let folderMinimum: Int64 = 20_000_000
    static let idleDays = 60
    static let worktreeQuietDays = 3
}

func formatBytes(_ n: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: max(0, n))
}

/// For places where the number is read at a glance, such as the menu bar.
func formatWholeGB(_ n: Int64) -> String {
    n < 10_000_000_000 ? formatBytes(n / 100_000_000 * 100_000_000) : "\((n + 500_000_000) / 1_000_000_000) GB"
}
