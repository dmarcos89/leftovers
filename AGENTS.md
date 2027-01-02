# Notes for working on Leftovers

What the code doesn't tell you by itself. See the [README](README.md) for what the app does.

## Commands

```sh
./build.sh         # build/Leftovers.app for this Mac
./build.sh test    # checks the rules
./build.sh dmg     # build/Leftovers.dmg for Apple silicon and Intel
build/Leftovers.app/Contents/MacOS/Leftovers --scan ~/Code   # read-only scan
```

- Apple's Command Line Tools are enough. Keep it that way: no Xcode project and no dependencies.
- `build.sh` replaces the app bundle. Quit a copy running from `build/` first, and open it again afterwards.
- "redefinition of module SwiftBridging" comes from an old file left behind by a Command Line Tools update. `build.sh` hides it for the build, so call that script and not `swiftc` directly. Don't change files on the system.

## Deleting safely

This app deletes people's files, and they don't go to the Trash.

- Only `Cleaner.swift` may delete files or stop programs, and only through `Effects`. `Scanner` is read-only.
- Everything is checked again right before it is cleaned. A scan can be hours old.
- If a check can't be completed, keep the item and say why. Unknown never means safe.
- `mayDelete` is the last guard. Don't loosen it to make a case work.
- Tests must never use `Effects.live`. Use recorders, even for cases that should be refused: a bug there would delete real files.
- Every new rule about what can go needs a test for a case it must refuse.

Cases that were easy to miss:

- File dates don't show whether a project is in use. Packages inside a worktree also need its Git activity and the list of worktrees held by open sessions.
- A process ID can be reused, so its start time has to match too.
- Ignored files such as `.env`, local databases and keys disappear with a worktree. List them by name first, never under "and N more".
- A squash-merged branch doesn't look merged to Git. That's why `gh` is asked about pull requests, when it's available.
- Deleted files that are still open don't show up in folder sizes. `lsof +L1` finds them.
- macOS gives space back a little after a delete, so measure the gain once it settles.

## The window

- `StatusPanel` replaces SwiftUI's `MenuBarExtra`, which felt slow: it opens when the mouse button is released and prepares its window on the click. Ours opens on press and is drawn in advance. Keep slow work out of `open()`.
- The window has a fixed size (340 × 350). Check light and dark mode, and that the update notice still fits.
- `AppModel(preview:)` fills the window with sample data. Use it for pictures, so real project names never end up in `docs/`.

## Releasing

1. Raise both `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
2. Run `./build.sh test`, then `./build.sh dmg`. Open the DMG and check the app's version and that it has both architectures.
3. Commit, push, and create a GitHub release tagged `v1.2.3` with `build/Leftovers.dmg` attached, marked as the latest.
4. Download it from the public link and compare checksums.

Things that would break for people who already have the app:

- **The file name `Leftovers.dmg`.** The download link in the README depends on it.
- **The tag format.** The update check only reads plain versions such as `v1.2.3` and ignores anything else, including `-beta`.
- **The bundle ID `uy.dami.leftovers`.** Settings are stored under it.

GitHub caches its answer for about a minute, so a new release can take a moment to show up in the update check.

The app is only ad-hoc signed, so macOS blocks it until people choose **Open Anyway**, and they may have to do that again after an update. That's also why it only points to new versions and doesn't install them. Changing that needs an Apple Developer account and notarization.

## Not tested yet

- Approving a freshly downloaded copy with **Open Anyway**
- A real Intel Mac (only tried through Rosetta)
- **Open at login**, and the notification for large ghost files
- Stopping a real program that holds a ghost file (only tested with recorders)

## Privacy

The repo is public. Keep real project names, personal paths and real screenshots out of code, tests, docs and commits. If the app goes online for anything new, add it to the README's Privacy section.
