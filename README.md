# Leftovers

**A tiny Mac menu bar app that finds the disk space developers leave behind.**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/menu-bar-dark.png">
  <img src="docs/menu-bar-light.png" alt="Leftovers open from the Mac menu bar, showing 38 GB free and four kinds of leftovers ready to clean">
</picture>

It started with a Mac that had 2.5 GB free. The biggest culprit was a 40 GB log file that had already been deleted, but a forgotten database server still had it open. Finder couldn't show it, and neither could the usual disk tools. Leftovers looks for exactly that kind of thing.

## What it finds

| | What | When it's offered |
|---|---|---|
| 👻 | **Ghost files**: deleted files that a running program still holds open | Over 100 MB. You see which program it is, how long it's been running and whether anything is connected |
| 🌳 | **Old worktrees**: extra Git checkouts you're done with | The branch is merged, nothing is unsaved or only on your Mac, and nothing is using it |
| 📦 | **Idle dependencies**: `node_modules`, `vendor`, `venv` and `.venv` | The project hasn't been touched in 60 days and has a lockfile to reinstall from |
| 🧹 | **Caches & installers**: from a [fixed list](Sources/Core/Caches.swift) of apps and tools | The app or tool that owns it is closed |

Your free space is always in the menu bar, and you get a notification if a ghost file grows past 5 GB.

You pick what goes, and you always see the full list before anything is deleted:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screens-dark.png">
  <img src="docs/screens-light.png" alt="Three Leftovers screens: free space with four kinds of leftovers, a list of old worktrees, and a confirmation before deleting">
</picture>

## Install

**[Download Leftovers](https://github.com/dmarcos89/leftovers/releases/latest/download/Leftovers.dmg)** for macOS 14 or newer, on Apple silicon or Intel.

1. Open the download and drag **Leftovers** onto **Applications**.
2. Open Leftovers from Applications. macOS will say it couldn't check the app. Click **Done**.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Leftovers.

You only approve it once per version. macOS asks because the app isn't signed with a paid Apple Developer account. If you'd rather not approve it, [build it yourself](#build-it-yourself): it's quick, and there's no warning.

Then click the disk icon in your menu bar, pick the folders where you keep your projects and press **Save and scan**. To start it with your Mac, turn on **Open at login** in the gear menu.

If you have the [GitHub CLI](https://cli.github.com) set up, Leftovers can also recognise branches that were squash-merged through a pull request.

### Updates

Once a day, Leftovers checks GitHub for a newer version and shows a small line in its window if there is one. Click it to get the download, then install it over the old one. Your settings are kept.

It never downloads or installs anything by itself. You can turn the daily check off in the gear menu. Version 1.0.0 doesn't have this check, so update that one by hand.

### Build it yourself

You need Apple's Command Line Tools, but **not Xcode**.

```sh
xcode-select --install   # skip this if you already have them
git clone https://github.com/dmarcos89/leftovers.git
cd leftovers
./build.sh
cp -R build/Leftovers.app /Applications/
open /Applications/Leftovers.app
```

It has been tested on macOS 15 with Apple silicon. The Intel version has only been tried through Rosetta.

## Is it safe?

It deletes things, so it's built to be careful:

- **Scanning only reads.** Nothing changes until you pick items and confirm.
- **Everything is checked again right before it's deleted.** If you went back to a project after the scan, it's left alone.
- **When in doubt, it keeps.** If Git can't answer or a check fails, the item isn't offered.
- **Your work stays.** Worktrees with unsaved changes or commits that exist only on your Mac are never offered, and branches are never deleted.
- **It warns you about ignored files.** If a worktree has a `.env` or a local database, you see that before you confirm.
- **It asks programs to stop, and never forces them** unless you say so.

Deleted items **don't go to the Trash**, because that wouldn't free any space. This is a young project that comes with no warranty, so read the confirmation screen before you press Delete.

### Privacy

There's no tracking, and no account. Leftovers only goes online for two things:

- **Update check:** once a day it asks GitHub for the newest release. It sends only the app's name and version, though like any website, GitHub sees your IP address. You can turn it off.
- **Pull request check:** if you use the GitHub CLI, it asks GitHub about your branch names through your own `gh` login.

## What it can't see

- Ghost files held by macOS or by another user, because it doesn't ask for admin rights
- Space used by Photos, Mail, backups and other protected folders
- Dependencies in a workspace package whose lockfile is in a parent folder

## Development

```sh
./build.sh         # builds build/Leftovers.app
./build.sh test    # checks the rules
./build.sh dmg     # builds build/Leftovers.dmg for Apple silicon and Intel
```

Print a scan in the terminal, without changing anything:

```sh
build/Leftovers.app/Contents/MacOS/Leftovers --scan ~/Code
```

It's plain Swift with no dependencies:

| | |
|---|---|
| [`Sources/Core`](Sources/Core) | Finding, checking and cleaning |
| [`Sources/Core/Cleaner.swift`](Sources/Core/Cleaner.swift) | The only code that deletes files or stops programs |
| [`Sources/Core/Model.swift`](Sources/Core/Model.swift) | Limits, such as the 60 days and the 5 GB alert |
| [`Sources/App`](Sources/App) | The menu bar window |
| [`Tests`](Tests) | Runs the rules on made-up projects, with the delete and stop steps replaced by recorders |

Ideas and fixes are welcome. An easy first one is adding an app or tool to the [cache list](Sources/Core/Caches.swift). If you change what can be deleted, please add a test for a case it must refuse.

## License

[MIT](LICENSE)
