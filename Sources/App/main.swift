import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusPanel: StatusPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusPanel = StatusPanel(model: AppModel())
    }

    /// Opening the app again from Finder shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusPanel?.open()
        return false
    }
}

// `Leftovers --scan ~/Code ~/Sites` prints what a scan finds and changes nothing.
let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "--scan" {
    let roots = arguments.dropFirst().map { ($0 as NSString).expandingTildeInPath }
    let result = Scanner(roots: Array(roots)).full()
    for kind in Kind.allCases {
        print("\n\(kind.title)")
        for i in result.of(kind) {
            print("  \(i.canClean ? "ready" : "keep ") \(formatBytes(i.size))\t\(i.title) — \(i.blocked ?? i.detail)\(i.warning.map { " — \($0)" } ?? "")")
        }
    }
    result.problems.forEach { print("! \($0)") }
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
