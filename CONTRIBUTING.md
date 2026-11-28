# Contributing to DiskScout

## Architecture

```
Views ──▶ ViewModels ──▶ DiskScoutCore (engine)
```

- **DiskScoutCore** (`Packages/DiskScoutCore`) is a Swift package with no UI code. It uses only Foundation and system frameworks (CoreServices, DiskArbitration, CryptoKit, UniformTypeIdentifiers). Everything in it can be tested with `swift test`.
  - `Scanning/`: `Scanner` with parallel `getattrlistbulk(2)` readers on dedicated threads. Results go into a compact `FileTree`: a flat array of 72-byte `FileNode`s with children stored contiguously.
  - `Model/`: `FileTree`, `TreeEdits` (items trashed since the scan), `Sunburst` layout.
  - `Query/`: `FileQuery` filtering and sorting (runs off the main actor).
  - `Safety/`: `PathGuard`, the rules for what may never be trashed.
  - `Trash/`: `TrashService` (move to Trash, measure and empty a volume's Trash).
  - `NewFiles/`: feed rules and grouping, Spotlight and scan sources, `FileEventWatcher` (FSEvents, including history replay).
  - `Duplicates/`, `Junk/`, `Volumes/`, `Permissions/`, `Persistence/` (binary scan cache).
- **App** (`App/`): `@Observable @MainActor` view models and SwiftUI views. The app layer is the only place that uses AppKit.

Rules worth keeping:

- Never delete user files directly. Removal goes through `TrashService` (move to Trash) after a confirmation sheet, and `PathGuard` is checked in the service, not only in the UI.
- Never follow symlinks or cross into other volumes while scanning. Never read cloud placeholder files: the scanner and hasher set `IOPOL_MATERIALIZE_DATALESS_FILES_OFF`.
- Long-running work stays off the main actor. The UI polls progress snapshots instead of receiving per-file callbacks.

## Building and testing

```sh
scripts/run.sh                             # Debug build + launch
scripts/test.sh                            # all engine tests
DISKSCOUT_SKIP_INTEGRATION=1 scripts/test.sh   # skip tests that mount temporary disk images
scripts/cli.sh --help                      # engine CLI
```

Tests never touch real user files. They build fixtures in temporary folders, and the eject and mount-point tests use throwaway disk images.

### Trying destructive features safely

```sh
scripts/make-test-volume.sh   # mounts a disposable "DSTest" image with duplicates, a clone, a hard link, big files
```

Turn on **Settings → Show mounted disk images**, then use DSTest to try Move to Trash, Empty Trash and the duplicate finder. Clean up with `hdiutil detach /Volumes/DSTest && rm ~/Downloads/DSTest.dmg`.

### Debug launch options

Debug builds (not Release; `scripts/make-dmg.sh` checks this) accept environment variables that open a screen directly. This is handy for screenshots:

```sh
open --env DISKSCOUT_OPEN=boot --env DISKSCOUT_TAB=map build/DiskScout.app
open --env DISKSCOUT_OPEN=newFiles build/DiskScout.app
open --env DISKSCOUT_OPEN=junk --env DISKSCOUT_JUNK_SCAN=1 build/DiskScout.app
```

`DISKSCOUT_OPEN`: `boot`, a volume name, `newFiles`, `duplicates` or `junk`. `DISKSCOUT_TAB`: `overview`, `allFiles`, `largeFiles`, `recent` or `map`. `DISKSCOUT_DEMO_HOME`: a folder that New Files and Junk treat as the home folder instead of the real one. It's used with `scripts/make-demo-volume.sh` for the public screenshots; see [docs/screenshots/README.md](docs/screenshots/README.md).

These hooks never open a removal confirmation. Keep it that way: a dialog that pops up in front of someone gets clicked.

## Releasing

1. Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` and add a `CHANGELOG.md` entry.
2. Run `scripts/make-dmg.sh`. It builds Release, checks that the Debug hooks are absent, and writes `dist/DiskScout-<version>.dmg` with its `.sha256`. It also writes a fixed-name copy, `dist/DiskScout.dmg`, with its own `.sha256`.
3. Sign every release with the **same** identity (`scripts/setup-signing.sh`, backed up). Otherwise users' Full Disk Access permission resets on update.
4. Create a GitHub release with the tag `v<version>`, the changelog entry as its notes, and **`DiskScout.dmg` + `DiskScout.dmg.sha256`** as assets. Publish it as a normal release, not a draft or prerelease. The website's and README's download links point to `releases/latest/download/DiskScout.dmg`.
5. Push the version bump. The website workflow republishes the site with the new version number.

## Website

`website/` is a static page that is published to GitHub Pages by `.github/workflows/pages.yml`. To preview it, run `scripts/build-website.sh --serve`. See [website/README.md](website/README.md) for screenshots, Pages setup and the diskscout.duckdns.org redirect.

## App icon

`scripts/make-icon.swift` draws the icon with Core Graphics and writes the asset catalog and `docs/icon.png`. Edit it and run `swift scripts/make-icon.swift`.
