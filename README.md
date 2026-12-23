<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="DiskScout icon">
</p>

<h1 align="center">DiskScout</h1>

<p align="center">
  A fast, native storage manager and cleaner for macOS.<br>
  See what's using your disk, find new, large and duplicate files, and clean up safely.
</p>

<p align="center">
  macOS 14+ · Apple Silicon · Swift & SwiftUI · No dependencies · MIT licensed
</p>

<p align="center">
  <a href="https://github.com/vishwanath16/DiskScout/releases/latest/download/DiskScout.dmg"><b>Download DiskScout.dmg</b></a> · <a href="https://vishwanath16.github.io/DiskScout/">Website</a><br>
  or <code>brew install --cask vishwanath16/tap/diskscout</code>
</p>

---

<!-- Screenshots: add images to docs/screenshots/ (see docs/screenshots/README.md) -->
| Home | Storage Map | New Files |
|---|---|---|
| ![Home](docs/screenshots/home.png) | ![Storage Map](docs/screenshots/storage-map.png) | ![New Files](docs/screenshots/new-files.png) |

## Features

**Home dashboard**
- A card for every mounted volume (internal disk, external drives, USB sticks, SD cards) with used/free space, a usage ring, and the purgeable space macOS can reclaim.
- Drives appear and disappear live as they're connected; external drives have an **Eject** button (with a warning when other volumes on the same disk will be ejected too).
- Category tiles: Images, Videos, Audio, Documents, Archives, Installers, Apps.

**New Files**
- A timeline of recently added files, grouped by time (*A moment ago, Today, Yesterday, This week, Older*) and by source: *"7 images from Screenshots"*, *"3 files from Downloads"*, *"4 videos from WhatsApp"*.
- Quick Look thumbnails, updates live as files arrive, works on external drives (via Spotlight, or a scan for drives Spotlight doesn't index).

**Storage Analyzer** (per volume)
- Category breakdown donut, including an honest "System & other" slice for space the scan can't attribute.
- **All Files**: folders and files ranked by size, drill-down with breadcrumbs.
- **Large Files** above an adjustable threshold (default 100 MB).
- **Recent**: files created in the last day/week/month/quarter/year, with their total size.
- **Storage Map**: an interactive sunburst. Hover for size and path, click to zoom in, click the center to zoom out.

**Duplicate Finder**
- Same size → sampled hash → full SHA-256: only byte-for-byte identical files are reported.
- Auto-select: keep the newest, the oldest, or the copy in a folder you choose. One copy of every file is always kept.
- Understands APFS clones and hard links, so the "space freed" figures are real.

**Junk & Cache Cleaner**
- App caches, logs, Xcode DerivedData / Archives / device support, Simulator caches and unusable simulators, installers in Downloads, and leftovers of apps you've removed.
- Every item is labelled **Safe**, **Review** or **Advanced**, with an explanation. Nothing is selected or cleaned automatically.
- Shows and empties the Trash of each drive.

**File lists everywhere**
- Sort by size, name, kind, date created or modified; filter by type, size range, date range and name.
- Multi-select with a live "*X files selected • Y GB*" bar, Quick Look (Space), Open, Reveal in Finder, Copy Path, Move to Trash (⌘⌫).

**Native Mac app**: sidebar navigation, light/dark/system appearance, keyboard shortcuts (Help → Keyboard Shortcuts, ⌘/).

## Safety

DiskScout is built to make it hard to lose data:

- **It only moves things to the Trash.** It never deletes files directly. You can put things back until you empty the Trash. The only permanent actions are **Empty Trash** and deleting unusable Xcode simulators, and both ask first.
- **Everything asks first.** Every removal shows how many items and how much space, with warnings for iCloud files and whole photo libraries.
- **Protected locations can't be removed.** These are system files (`/System`, `/usr`, `/bin`, `/private/var/db`…), top-level and home folders, app-managed libraries (Photos, Music, Mail, Messages), keychains, and DiskScout itself. They show a 🔒 in lists.
- **Scans are careful:**
  - Symlinks are never followed, and other mounted volumes are never entered.
  - Hard links and APFS clones are counted once.
  - Apps and other bundles count as single items.
  - **iCloud / cloud files are never downloaded**, and the duplicate finder never reads cloud files.
- **External drives:** files you trash on an external drive go to *that drive's* Trash, so the drive doesn't get space back until that Trash is emptied. DiskScout tells you and offers to empty it.

## Privacy

DiskScout has no network code. It reads file names, sizes and dates; file contents are read only by the duplicate finder (to compare them) and by Quick Look previews. Scan results are cached locally in `~/Library/Application Support/DiskScout/`.

## Install

**With Homebrew:**

```bash
brew install --cask vishwanath16/tap/diskscout
```

Homebrew also removes the macOS quarantine flag, so you can skip step 3 below. Then grant Full Disk Access (step 4).

**By hand:**

1. Download [`DiskScout.dmg`](https://github.com/vishwanath16/DiskScout/releases/latest/download/DiskScout.dmg) from the [latest release](https://github.com/vishwanath16/DiskScout/releases/latest) and open it.
2. Drag **DiskScout** to **Applications**.
3. Open DiskScout. Because it's free and **not notarized by Apple**, macOS says it can't verify the app:
   1. Click **Done** (not *Move to Trash*).
   2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the DiskScout message. Confirm with your password.
   3. *(Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/DiskScout.app`)*
   Right-click → Open no longer bypasses this on recent macOS versions.
4. **Grant Full Disk Access** when asked. Without it, macOS hides folders like Mail, Messages and app containers, and sizes are incomplete. The onboarding screen opens the right settings page and detects when access is granted.

You can check the download against the `.sha256` file published with it: `shasum -a 256 DiskScout.dmg`.

## Build from source

Requirements: macOS 14+ on Apple Silicon, **Xcode** (free from the App Store), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
# one-time setup
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
scripts/setup-signing.sh     # creates a local code-signing identity (see below)

scripts/run.sh               # build (Debug) and launch
scripts/test.sh              # engine tests
scripts/make-dmg.sh          # Release build → dist/DiskScout-<version>.dmg
```

**Why `setup-signing.sh`?** macOS ties the Full Disk Access permission to the app's code signature. An ad-hoc signature changes on every build, so the permission would reset every time. The script creates a free, self-signed certificate in its own keychain (`~/.config/diskscout-signing/`, never in the repo), so the app keeps the same identity. If you publish releases, back that folder up and sign every release with the same identity, so users don't lose Full Disk Access when they update.

There's also a command-line front end to the engine (read-only):

```sh
scripts/cli.sh scan ~ --du        # scan and compare with du
scripts/cli.sh new 7              # New Files feed for the last 7 days
scripts/cli.sh dupes ~/Pictures 1 # duplicates ≥ 1 MB
scripts/cli.sh junk               # junk & cache report
```

## FAQ

**Why doesn't the total match Finder's "used" space?** macOS itself (the sealed system volume, VM and preboot volumes), local Time Machine snapshots and folders only the system can read all use space that no app can scan. DiskScout shows that remainder as **System & other** instead of hiding it.

**Why is a folder smaller than `du` says?** DiskScout counts APFS clones once (copies made with Finder's Duplicate or `cp -c` share their blocks); `du` counts them twice.

**I deleted something but free space didn't go up.** It's in the Trash. On external drives, it's in that drive's own Trash. Empty it from the result sheet or from **Junk → Trash**. Local Time Machine snapshots can also hold space for a while; macOS releases it automatically.

**Is it safe to clean "Leftovers of Removed Apps"?** They're educated guesses (tier **Advanced**). If an app lives somewhere unusual, or on a drive that isn't connected, its data can appear there. Every item explains why it's listed. Check before cleaning, and remember everything goes to the Trash first.

## Project structure

```
Packages/DiskScoutCore/   the engine: scanning, queries, duplicates, junk, trash, safety rules
                          (Foundation + system frameworks only; ~100 tests, plus diskscout-cli)
App/                      the SwiftUI app: ViewModels/ and Views/
scripts/                  build, run, test, release, signing, icon, test-volume, website helpers
website/                  the project website (static; published to GitHub Pages)
project.yml               XcodeGen spec (the .xcodeproj is generated, not committed)
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for architecture and development notes.

## License

[MIT](LICENSE)
