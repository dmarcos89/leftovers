import Foundation

/// Known folders that apps and tools fill again by themselves.
enum Caches {
    struct Place {
        var title: String
        var detail: String
        /// Folders relative to the home folder. Their contents are deleted, not the folders themselves.
        var folders: [String]
        /// The app that must be closed first.
        var bundleID: String? = nil
        /// Command line tools that must not be running.
        var tools: [String] = []
    }

    static let known: [Place] = [
        Place(title: "npm", detail: "Downloaded packages", folders: [".npm/_cacache", ".npm/_npx"], tools: ["npm", "npx"]),
        Place(title: "Yarn", detail: "Downloaded packages", folders: ["Library/Caches/Yarn"], tools: ["yarn"]),
        Place(title: "pnpm", detail: "Download information", folders: ["Library/Caches/pnpm"], tools: ["pnpm"]),
        Place(title: "Bun", detail: "Downloaded packages", folders: [".bun/install/cache"], tools: ["bun"]),
        Place(title: "Composer", detail: "Downloaded packages", folders: ["Library/Caches/composer", ".composer/cache"], tools: ["composer"]),
        Place(title: "pip", detail: "Downloaded packages", folders: ["Library/Caches/pip"], tools: ["pip", "pip3"]),
        Place(title: "Go", detail: "Build cache", folders: ["Library/Caches/go-build"], tools: ["go"]),
        Place(title: "Homebrew", detail: "Downloaded installers", folders: ["Library/Caches/Homebrew"], tools: ["brew", "brew.sh", "brew.rb"]),
        Place(title: "Electron", detail: "Downloaded builds", folders: ["Library/Caches/electron", "Library/Caches/node-gyp"], tools: ["npm", "yarn", "pnpm"]),
        Place(title: "Chrome", detail: "Web cache", folders: ["Library/Caches/Google/Chrome"], bundleID: "com.google.Chrome"),
        Place(title: "Brave", detail: "Web cache", folders: ["Library/Caches/BraveSoftware/Brave-Browser"], bundleID: "com.brave.Browser"),
        Place(title: "Spotify", detail: "Streaming cache", folders: ["Library/Caches/com.spotify.client"], bundleID: "com.spotify.client"),
        electron("Slack", "Slack", "com.tinyspeck.slackmacgap"),
        electron("VS Code", "Code", "com.microsoft.VSCode", extra: ["CachedData", "CachedExtensionVSIXs"]),
        electron("Notion", "Notion", "notion.id"),
        electron("Linear", "Linear", "com.linear"),
        electron("Postman", "Postman", "com.postmanlabs.mac"),
    ]

    private static func electron(_ title: String, _ folder: String, _ id: String, extra: [String] = []) -> Place {
        Place(title: title, detail: "App cache",
              folders: (["Cache", "Code Cache", "GPUCache"] + extra).map { "Library/Application Support/\(folder)/\($0)" },
              bundleID: id)
    }

    /// The known list, plus the folder each app's updater leaves its old installers in.
    static func places(home: String) -> [Place] {
        let suffix = ".ShipIt"
        let caches = (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Caches")) ?? []
        return known + caches.filter { $0.hasSuffix(suffix) }.sorted().map { name in
            let id = String(name.dropLast(suffix.count))
            return Place(title: id.split(separator: ".").last.map(String.init) ?? id, detail: "Old update installers",
                         folders: ["Library/Caches/\(name)"], bundleID: id, tools: ["ShipIt"])
        }
    }

    static func evaluate(_ p: Place, home: String, running: Running, measure: Bool = true) -> Leftover? {
        let folders = p.folders.map { home + "/" + $0 }.filter { Disk.isDirectory($0) }
        guard let first = folders.first else { return nil }
        var item = Leftover(id: "cache:\(p.folders[0])", kind: .cache, title: p.title, detail: p.detail, path: first,
                            size: measure ? folders.reduce(0) { $0 + Disk.reclaimable($1) } : 0)
        if let id = p.bundleID, running.bundleIDs.contains(id.lowercased()) {
            item.blocked = "Quit \(p.title) first"
        } else if running.commands.isEmpty {
            item.blocked = "Couldn't check what's running"
        } else if let tool = p.tools.first(where: { running.isRunning(tool: $0) }) {
            item.blocked = "\(tool) is running"
        }
        return item
    }
}

extension Running {
    /// Looks at the program and the script it was given, so `node /opt/homebrew/bin/npm install` counts as npm.
    func isRunning(tool: String) -> Bool {
        commands.contains { line in
            line.split(separator: " ").prefix(2).contains {
                let name = ($0 as NSString).lastPathComponent
                return name == tool || name == tool + "-cli.js" || name == tool + ".js" || name == tool + ".cjs"
            }
        }
    }
}
