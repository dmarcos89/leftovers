import Foundation

// Checks every decision against made-up projects in a new temporary folder. The delete and stop steps are
// replaced by recorders, so nothing here removes a file or stops a program. macOS clears the folder later.
setvbuf(stdout, nil, _IOLBF, 0)
let fm = FileManager.default
let sandbox = Disk.real(NSTemporaryDirectory()) + "/leftovers-tests-\(UUID().uuidString)"
let home = sandbox + "/home", code = home + "/Code"
var failures = 0, checks = 0
var recorded: [String] = []

func expect(_ ok: Bool, _ what: String, _ got: Any? = nil) {
    checks += 1
    if !ok { failures += 1 }
    print(ok ? "ok    \(what)" : "FAIL  \(what)\(got.map { " — got \($0)" } ?? "")")
}
func write(_ p: String, _ text: String = "x", bytes: Int = 0) {
    try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! (bytes > 0 ? Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }) : Data(text.utf8)).write(to: URL(fileURLWithPath: p))
}
@discardableResult func sh(_ script: String, in dir: String = sandbox) -> String {
    let r = Shell.run("/bin/bash", ["-c", "set -e\n" + script], in: dir, timeout: 60)
    if !r.ok { print("setup failed: \(script)\n\(r.err)"); exit(1) }
    return r.out.trimmingCharacters(in: .whitespacesAndNewlines)
}

try! fm.createDirectory(atPath: code, withIntermediateDirectories: true)
let id = "-c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false"
let old = "GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' GIT_AUTHOR_DATE='2026-01-01T00:00:00Z'"
let scanner = Scanner(roots: [code], home: home, ghostMinimum: 1_000_000, folderMinimum: 1_000)
let recorder = Effects(
    delete: { recorded.append("delete \($0)") },
    removeWorktree: { recorded.append("worktree \($1)"); return ShellResult(status: 0, out: "", err: "", timedOut: false) },
    stop: { recorded.append("stop \($0.pid) force=\($1)"); return true })
let cleaner = Cleaner(scanner: scanner, effects: recorder, stopPatience: 1)
/// What cleaning this item would do, and the answer the app would show.
func attempt(_ item: Leftover, with c: Cleaner = cleaner, force: Bool = false) -> (did: [String], outcome: Outcome) {
    recorded = []
    let o = c.clean(item, force: force)
    return (recorded, o)
}

// MARK: Worktrees
sh("""
git init -q --bare remote.git -b main
git clone -q remote.git home/Code/app 2>/dev/null
cd home/Code/app
git checkout -q -b main 2>/dev/null || true
printf '.env\\nnode_modules\\n*.log\\n*.sqlite\\n' > .gitignore; echo hi > a.txt; git add .; git \(id) commit -qm first; git push -q origin main; git remote set-head origin main
for n in merged dirty untracked unpushed recent unmerged busy locked reserved secret racing; do git worktree add -q ../wt/$n -b $n; done
echo changed > ../wt/dirty/a.txt
echo new > ../wt/untracked/new.txt
(cd ../wt/unpushed; echo b > b; git add b; git \(id) commit -qm local)
(cd ../wt/unmerged; echo c > c; git add c; git \(id) commit -qm pushed; git push -q origin unmerged)
echo KEY=1 > ../wt/secret/.env; touch ../wt/secret/{a,b,c,d}.log ../wt/secret/z.sqlite
git worktree lock ../wt/locked
for d in .git/worktrees/*; do [ "$(basename $d)" = recent ] || touch -t 202601010000 $d/HEAD $d/index $d/logs/HEAD; done
""")
let registry = home + "/Library/Application Support/Claude/git-worktrees.json"
write(registry, "{\"worktrees\":{\"a\":{\"path\":\"\(code)/wt/reserved\",\"leasedBy\":\"s1\"},\"b\":{\"path\":\"\(code)/wt/merged\",\"leasedBy\":null}}}")
let sleeper = Process() // Ends by itself.
sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleeper.arguments = ["45"]
sleeper.currentDirectoryURL = URL(fileURLWithPath: code + "/wt/busy"); try! sleeper.run()

var scan = scanner.full()
func tree(_ n: String) -> Leftover { scan.items.first { $0.path == "\(code)/wt/\(n)" }! }
expect(scan.of(.worktree).count == 11, "finds all 11 worktrees, not the main checkout", scan.of(.worktree).map(\.title))
expect(tree("merged").canClean, "offers a merged, clean, quiet worktree", tree("merged").blocked)
let kept = [("dirty", "unsaved"), ("untracked", "unsaved"), ("unpushed", "only on this Mac"), ("recent", "Used in the last"),
            ("unmerged", "Not merged"), ("busy", "In use by sleep"), ("locked", "Locked"), ("reserved", "open session")]
for (n, why) in kept {
    expect(tree(n).blocked?.contains(why) == true, "keeps the \(n) worktree", tree(n).blocked)
    var lie = tree(n); lie.blocked = nil
    let a = attempt(lie)
    expect(a.did.isEmpty && a.outcome != .cleaned, "still refuses \(n) when told it is ready", a)
}
expect(tree("secret").warning?.contains(".env") == true, "warns that .env would be deleted", tree("secret").warning)
expect(tree("secret").warning?.hasPrefix("Also deletes .env, z.sqlite") == true, "names settings and databases first", tree("secret").warning)
var silent = tree("secret"); silent.warning = nil
expect(attempt(silent).did.isEmpty, "refuses if the user never saw the .env warning")
expect(attempt(tree("secret")).did == ["worktree \(code)/wt/secret"], "goes ahead once the warning was shown")
expect(attempt(tree("merged")).did == ["worktree \(code)/wt/merged"], "removes exactly the merged worktree")
write(code + "/wt/racing/new-work.txt")
expect(attempt(tree("racing")).did.isEmpty, "notices work added after the scan")
var moved = tree("merged"); moved.head = "0000"
expect(attempt(moved).did.isEmpty, "notices a commit made after the scan")
let main = Leftover(id: "worktree:main", kind: .worktree, title: "app", detail: "", path: code + "/app", size: 0, repo: code + "/app", head: tree("merged").head)
expect(attempt(main).did.isEmpty, "never removes the main checkout")
write(registry, "not json")
expect(attempt(tree("merged")).did.isEmpty, "keeps worktrees when the session list can't be read")
expect(scanner.full().of(.worktree).allSatisfy { !$0.canClean }, "offers none when the session list can't be read")
write(registry, "{\"worktrees\":{}}")

// MARK: Dependencies
func project(_ n: String, lock: String? = "package-lock.json", dep: String = "node_modules", age: String = old, touch: Bool = true) {
    write("\(code)/\(n)/index.js"); write("\(code)/\(n)/.gitignore", "\(dep)\n")
    if let lock { write("\(code)/\(n)/\(lock)") }
    write("\(code)/\(n)/\(dep)/pkg/big.bin", bytes: 400_000)
    sh("git init -q -b main; git add .; \(age) git \(id) commit -qm x" + (touch ? "; find . -not -path './\(dep)*' -exec touch -h -t 202601010000 {} +" : ""), in: "\(code)/\(n)")
}
project("idle"); project("fresh", age: "", touch: false); project("nolock", lock: nil); project("edited"); project("nested"); project("raced")
write(code + "/edited/index.js", "new")
write(code + "/nested/node_modules/pkg/.git/HEAD")
project("tracked"); sh("git add -f node_modules; \(old) git \(id) commit -qm deps; find . -exec touch -h -t 202601010000 {} +", in: code + "/tracked")
project("php", lock: "composer.lock", dep: "vendor"); write(code + "/php/vendor/autoload.php"); write(code + "/php/vendor/composer/installed.json")
project("notphp", lock: "composer.lock", dep: "vendor")
write(sandbox + "/elsewhere/node_modules/keep.txt")
write(code + "/linkdep/package-lock.json"); try! fm.createSymbolicLink(atPath: code + "/linkdep/node_modules", withDestinationPath: sandbox + "/elsewhere/node_modules")

scan = scanner.full()
let deps = scan.of(.deps)
func dep(_ t: String) -> Leftover { deps.first { $0.title == t }! }
expect(Set(deps.filter(\.canClean).map(\.title)) == ["idle/node_modules", "raced/node_modules", "php/vendor"], "offers only idle, reinstallable packages", deps.map(\.title))
expect(deps.first { $0.title == "nested/node_modules" }?.blocked?.contains("Git project") == true, "keeps packages with a Git project inside")
expect((400_000...420_000).contains(dep("idle/node_modules").size), "measures size", dep("idle/node_modules").size)
expect(attempt(dep("idle/node_modules")).did == ["delete \(code)/idle/node_modules"], "deletes exactly the idle node_modules")
expect(attempt(dep("php/vendor")).did == ["delete \(code)/php/vendor"], "deletes exactly the idle vendor")
write(code + "/raced/index.js", "back to work")
expect(attempt(dep("raced/node_modules")).did.isEmpty, "notices a project edited after the scan")
for n in ["tracked", "nolock", "linkdep", "fresh"] {
    let p = "\(code)/\(n)/node_modules"
    expect(attempt(Leftover(id: "deps:\(p)", kind: .deps, title: n, detail: "", path: p, size: 0)).did.isEmpty, "refuses \(n)/node_modules")
}
let elsewhere = Cleaner(scanner: Scanner(roots: [home + "/Other"], home: home), effects: recorder)
expect(attempt(dep("idle/node_modules"), with: elsewhere).did.isEmpty, "refuses packages outside the picked folders")

write(registry, "{\"worktrees\":{\"a\":{\"path\":\"\(code)/idle\",\"leasedBy\":\"s1\"}}}")
expect(attempt(dep("idle/node_modules")).outcome == .skipped("In use by an open session"), "keeps packages an open session is using")
write(registry, "not json")
expect(attempt(dep("idle/node_modules")).did.isEmpty, "keeps packages when the session list can't be read")
write(registry, "{\"worktrees\":{}}")
sh("touch .git/index", in: code + "/php")
expect(attempt(dep("php/vendor")).did.isEmpty, "counts recent Git activity as being used")

// MARK: Last guard
for p in ["", "/", "relative", "/Users", home, home + "/", code, home + "/Documents", sandbox + "/elsewhere/node_modules", code + "/idle/../../x/y", code + "/linkdep/node_modules/keep.txt"] {
    expect(!cleaner.mayDelete(p), "guard refuses '\(p.replacingOccurrences(of: sandbox, with: "…"))'")
}
expect(cleaner.mayDelete(code + "/idle/node_modules"), "guard allows a folder inside a project")
expect(cleaner.mayDelete(code + "/linkdep/node_modules"), "guard sees a link as the link itself")

// MARK: Size
write(sandbox + "/size/a", bytes: 1_000_000); sh("cp -c size/a size/clone; ln size/a size/hard")
expect(Disk.reclaimable(sandbox + "/size") < 1_100_000, "doesn't count shared copies twice", Disk.reclaimable(sandbox + "/size"))

// MARK: Caches
write(home + "/.npm/_cacache/x.bin", bytes: 5_000); write(home + "/.npm/keep.txt")
write(home + "/Library/Caches/com.example.App.ShipIt/update.zip", bytes: 5_000)
write(home + "/Library/Caches/Precious/keep.txt")
let quiet = Running(folders: [(1, "/")], commands: ["/sbin/launchd"], bundleIDs: [])
func open(_ app: String) -> Running { Running(folders: [(1, "/")], commands: ["/sbin/launchd"], bundleIDs: [app]) }
let places = Caches.places(home: home), updater = places.first { $0.bundleID == "com.example.App" }!
let npm = Caches.evaluate(Caches.known[0], home: home, running: quiet)!
expect(Caches.evaluate(updater, home: home, running: quiet)?.canClean == true, "offers an old updater when its app is closed")
expect(Caches.evaluate(updater, home: home, running: open("com.example.app"))?.canClean == false, "keeps it while the app is open")
expect(Caches.evaluate(Caches.known[0], home: home, running: Running(folders: [], commands: ["node /opt/homebrew/bin/npm install"], bundleIDs: []))?.blocked == "npm is running", "keeps npm's cache while npm runs")
expect(attempt(Caches.evaluate(updater, home: home, running: quiet)!).did == ["delete \(home)/Library/Caches/com.example.App.ShipIt/update.zip"], "empties only the old updater")
let npmTry = attempt(npm)
expect(npmTry.did == ["delete \(home)/.npm/_cacache/x.bin"] || npmTry.outcome == .skipped("npm is running"), "empties only npm's cache", npmTry)
expect(attempt(Leftover(id: "cache:Documents", kind: .cache, title: "", detail: "", path: home, size: 0)).did.isEmpty, "refuses caches that aren't on the list")

// MARK: Ghost files
let holder = Process() // Holds a deleted 2 MB file, then ends by itself.
holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
holder.arguments = ["-e", "use IO::Handle; open(F,'>',$ARGV[0]); print F 'x' x 2000000; F->flush; unlink $ARGV[0]; sleep 25", sandbox + "/ghost"]
try! holder.run()
Thread.sleep(forTimeInterval: 1.5)
if let g = scanner.ghosts().items.first(where: { $0.process?.pid == holder.processIdentifier }) {
    expect(g.size == 2_000_000 && g.canClean, "finds a deleted file that is still open", g)
    let a = attempt(g)
    expect(a.did == ["stop \(holder.processIdentifier) force=false"], "asks exactly that program to stop", a)
    expect(a.outcome == .stillRunning, "says so when the program keeps running, without forcing it", a)
    expect(attempt(g, force: true).did == ["stop \(holder.processIdentifier) force=true"], "forces only when asked")
    var reused = g; reused.process!.startedAt = "Thu Jan  1 00:00:00 1970"
    expect(attempt(reused).did.isEmpty, "won't stop a different program with the same number")
    for pid in [Int32(-1), 0, 1, getpid()] {
        var p = g; p.process!.pid = pid
        expect(attempt(p).did.isEmpty, "won't stop process \(pid == getpid() ? "of its own" : "\(pid)")")
    }
} else { expect(false, "finds a deleted file that is still open") }
expect(GhostFiles.isSystem("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"), "treats Finder as part of macOS")
expect(GhostFiles.readable(etime: "12-03:04:05") == "12 days" && GhostFiles.readable(etime: "01:04:05") == "1 hour" && GhostFiles.readable(etime: "00:05") == "under a minute", "reads uptimes")

// MARK: Updates
for (a, b) in [("1.1.0", "1.0.0"), ("1.10.0", "1.9.9"), ("2", "1.9"), ("1.0.0.1", "1.0.0")] {
    expect(Updates.isNewer(a, than: b) && !Updates.isNewer(b, than: a), "\(a) is newer than \(b)")
}
expect(!Updates.isNewer("1.1", than: "1.1.0") && !Updates.isNewer("1.1.0", than: "1.1.0"), "the same version isn't newer")
expect(!Updates.isNewer("2.0.0-beta", than: "1.0.0") && !Updates.isNewer("2.0.0", than: "dev"), "ignores versions it can't read")
func answer(_ s: String) -> String? { Updates.version(in: Data(s.utf8)) }
expect(answer("{\"tag_name\":\"v1.2.3\",\"draft\":false}") == "1.2.3", "reads GitHub's answer")
for bad in ["", "not json", "{}", "{\"tag_name\":\"<b>9</b>\"}", "{\"tag_name\":\"v\"}", "{\"tag_name\":\"1..2\"}", "{\"tag_name\":\"99999999999999999999.0\"}"] {
    expect(answer(bad) == nil, "ignores a bad answer: \(bad.isEmpty ? "empty" : bad)")
}

print("\n\(checks - failures) of \(checks) passed")
exit(failures == 0 ? 0 : 1)
