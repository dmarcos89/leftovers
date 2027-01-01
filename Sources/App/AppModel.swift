import SwiftUI
import ServiceManagement
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    enum Screen: Hashable {
        case setup, home, review(Kind), confirm(Kind), cleaning, result

        /// How far in from the home screen, so moving deeper slides one way and going back the other.
        var depth: Int {
            switch self {
            case .home: 0
            case .setup, .review: 1
            case .confirm: 2
            case .cleaning: 3
            case .result: 4
            }
        }
    }

    struct Report {
        var gained: Int64 = 0
        var cleaned = 0
        var skipped: [(title: String, reason: String)] = []
        var stuck: [Leftover] = []
    }

    @Published private(set) var screen: Screen
    @Published private(set) var movingForward = true
    @Published var free: Int64 = 0
    @Published var total: Int64 = 0
    @Published var result = ScanResult()
    @Published var progress: String?
    @Published var selected = Set<String>()
    @Published var report = Report()
    @Published var roots: [String] { didSet { UserDefaults.standard.set(roots, forKey: "roots") } }
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// The newest release GitHub told us about, remembered between launches.
    @Published var latestVersion: String?
    /// A short answer to "Check for updates…", shown for a few seconds.
    @Published var updateNote: String?
    @Published var checksForUpdates: Bool { didSet { UserDefaults.standard.set(checksForUpdates, forKey: "checksForUpdates") } }

    private(set) var isPicking = false
    var hideForPicker: () -> Void = {}
    var showAfterPicker: () -> Void = {}

    private var busy = false
    private var lastUpdateAttempt = Date.distantPast
    private var timer: Timer?
    private static let stateFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Leftovers/last-scan.json")

    /// `preview` starts on a fixed screen and never scans, saves or notifies.
    init(preview: Screen? = nil) {
        let live = preview == nil
        let saved = live ? UserDefaults.standard.stringArray(forKey: "roots") ?? [] : []
        roots = saved
        latestVersion = live ? UserDefaults.standard.string(forKey: "latestVersion") : nil
        checksForUpdates = live ? UserDefaults.standard.object(forKey: "checksForUpdates") as? Bool ?? true : false
        screen = preview ?? (saved.isEmpty ? .setup : .home)
        refreshSpace()
        guard live else { return }
        if let data = try? Data(contentsOf: Self.stateFile),
           let old = try? JSONDecoder().decode(ScanResult.self, from: data) { result = old }
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        Task { await tick() }
    }

    // MARK: Moving around

    func go(_ next: Screen) {
        guard next != screen else { return }
        let change = { withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { self.screen = next } }
        let forward = next.depth > screen.depth
        if forward == movingForward { return change() }
        // The page that leaves has to learn the new direction before it starts moving.
        movingForward = forward
        DispatchQueue.main.async { change() }
    }

    /// Opening the window always starts from home, except in the middle of something.
    func windowClosed() {
        switch screen {
        case .setup, .cleaning, .home: break
        case .review, .confirm, .result: selected = []; movingForward = true; screen = .home
        }
    }

    // MARK: Reading

    var hasBigGhost: Bool { size(.ghost) >= Limits.ghostAlert }
    var everScanned: Bool { result.finishedAt > .distantPast }
    var isScanning: Bool { progress != nil }

    func cleanable(_ kind: Kind) -> [Leftover] { result.of(kind).filter(\.canClean) }
    func size(_ kind: Kind) -> Int64 { cleanable(kind).reduce(0) { $0 + $1.size } }
    var chosen: [Leftover] { result.items.filter { selected.contains($0.id) && $0.canClean } }

    var readySize: Int64 { Kind.allCases.reduce(0) { $0 + size($1) } }

    func refreshSpace() {
        let now = Disk.space()
        if total != now.total { total = now.total }
        if free != now.free { withAnimation(.snappy) { free = now.free } }
    }

    // MARK: Scanning

    /// Every ten minutes: free space and ghost files. Once a day: everything.
    private func tick() async {
        refreshSpace()
        await checkForUpdatesDaily()
        guard !roots.isEmpty, !busy else { return }
        if Date().timeIntervalSince(result.finishedAt) > 86_400 { await scan() } else { await scanGhosts() }
    }

    func scan() async {
        guard !busy else { return }
        busy = true
        progress = "Starting"
        let scanner = Scanner(roots: roots)
        let fresh = await background {
            var last = Date.distantPast
            return scanner.full { text in
                // A few updates a second are enough to read, and keep the window smooth.
                guard Date().timeIntervalSince(last) > 0.25 else { return }
                last = Date()
                Task { @MainActor in if self.busy { self.progress = text } }
            }
        }
        busy = false
        progress = nil
        apply(fresh)
    }

    private func scanGhosts() async {
        guard !busy else { return }
        busy = true
        let scanner = Scanner(roots: roots)
        let g = await background { scanner.ghosts() }
        busy = false
        guard g.problem == nil else { return }
        var next = result
        next.items = (next.items.filter { $0.kind != .ghost } + g.items).sorted { $0.size > $1.size }
        apply(next)
    }

    private func apply(_ next: ScanResult) {
        withAnimation(.snappy) { result = next }
        selected.formIntersection(next.items.filter(\.canClean).map(\.id))
        refreshSpace()
        save()
        alertAboutGhosts()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(result).write(to: Self.stateFile, options: .atomic)
    }

    private func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: work()) }
        }
    }

    // MARK: Cleaning

    func open(_ kind: Kind) {
        // Caches are safe to refill, so they start ticked. Everything else is the user's pick.
        selected = kind == .cache ? Set(cleanable(.cache).map(\.id)) : []
        go(.review(kind))
    }

    func clean(force: Bool = false) async {
        let items = force ? report.stuck : chosen
        guard !items.isEmpty, !busy else { return }
        busy = true
        go(.cleaning)
        let cleaner = Cleaner(scanner: Scanner(roots: roots))
        let before = Disk.space().free
        var r = Report()
        for item in items {
            progress = item.kind == .ghost ? "Stopping \(item.title)" : "Cleaning \(item.title)"
            switch await background({ cleaner.clean(item, force: force) }) {
            case .cleaned:
                r.cleaned += 1
                result.items.removeAll { $0.id == item.id }
            case .skipped(let reason): r.skipped.append((item.title, reason))
            case .stillRunning: r.stuck.append(item)
            }
        }
        progress = "Measuring free space"
        let expected = items.filter { i in !result.items.contains { $0.id == i.id } }.reduce(0) { $0 + $1.size }
        let patience: TimeInterval = items.contains { $0.kind == .ghost } ? 60 : 15
        r.gained = expected == 0 ? 0 : await background { FreeSpace.gained(since: before, expecting: expected, patience: patience) }
        report = r
        selected = []
        progress = nil
        busy = false
        refreshSpace()
        save()
        go(.result)
    }

    // MARK: Settings

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    static func suggestedFolders() -> [String] {
        ["Sites", "Code", "Projects", "Developer", "dev", "src"]
            .map { NSHomeDirectory() + "/" + $0 }.filter(Disk.isDirectory)
    }

    func pickFolder() -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Pick the folders where you keep your projects"
        isPicking = true
        hideForPicker()
        NSApp.activate(ignoringOtherApps: true)
        let picked = panel.runModal() == .OK ? panel.urls.map(\.path) : []
        isPicking = false
        showAfterPicker()
        return picked
    }

    func finishSetup(_ folders: [String]) {
        roots = folders
        go(.home)
        Task { await scan() }
    }

    // MARK: Updates

    /// Set only while there is a newer version than the one running.
    var update: String? { latestVersion.flatMap { Updates.isNewer($0, than: Self.version) ? $0 : nil } }

    func openUpdatePage() { NSWorkspace.shared.open(Updates.page) }

    /// At most once a day. If GitHub can't be reached it stays quiet and tries again an hour later.
    private func checkForUpdatesDaily() async {
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard checksForUpdates, abs(last.timeIntervalSinceNow) > 86_400,
              abs(lastUpdateAttempt.timeIntervalSinceNow) > 3_600 else { return }
        _ = await askGitHub()
    }

    func checkForUpdatesNow() async {
        updateNote = "Checking for updates…"
        let reached = await askGitHub()
        updateNote = !reached ? "Couldn't reach GitHub" : update == nil ? "You have the latest version" : nil
        try? await Task.sleep(for: .seconds(4))
        withAnimation(.snappy) { updateNote = nil }
    }

    private func askGitHub() async -> Bool {
        lastUpdateAttempt = Date()
        guard let found = await Updates.latest(current: Self.version) else { return false }
        withAnimation(.snappy) { latestVersion = found }
        UserDefaults.standard.set(found, forKey: "latestVersion")
        UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
        return true
    }

    func setOpensAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// One notification per program, the first time it holds more than the limit.
    private func alertAboutGhosts() {
        var told = Set(UserDefaults.standard.stringArray(forKey: "alerted") ?? [])
        let big = result.of(.ghost).filter { $0.size >= Limits.ghostAlert && !told.contains($0.id) }
        guard !big.isEmpty, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        for g in big {
            told.insert(g.id)
            let content = UNMutableNotificationContent()
            content.title = "\(g.title) is holding \(formatBytes(g.size))"
            content.body = "It's a deleted file that still takes up space. Open Leftovers to free it."
            center.requestAuthorization(options: [.alert]) { ok, _ in
                if ok { center.add(UNNotificationRequest(identifier: g.id, content: content, trigger: nil)) }
            }
        }
        UserDefaults.standard.set(Array(told), forKey: "alerted")
    }
}
