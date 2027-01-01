import Foundation

/// Finds Git repositories and dependency folders inside the folders the user picked.
struct ProjectWalk {
    var repos: [String] = []
    var dependencyFolders: [String] = []

    static let dependencyNames: Set<String> = ["node_modules", "vendor", "venv", ".venv"]
    private static let skipped: Set<String> = ["Library", "dist", "build", "target", "Pods", "DerivedData"]

    static func run(roots: [String]) -> ProjectWalk {
        var walk = ProjectWalk()
        for root in roots { walk.visit(root, depth: 0) }
        return walk
    }

    mutating func visit(_ dir: String, depth: Int) {
        guard depth <= 6, let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        if names.contains(".git"), Disk.isDirectory(dir + "/.git"), !repos.contains(dir) { repos.append(dir) }
        for name in names {
            let path = dir + "/" + name
            guard Disk.isDirectory(path) else { continue }
            if Self.dependencyNames.contains(name) {
                if !dependencyFolders.contains(path) { dependencyFolders.append(path) }
            } else if !name.hasPrefix("."), !Self.skipped.contains(name) {
                visit(path, depth: depth + 1)
            }
        }
    }
}
