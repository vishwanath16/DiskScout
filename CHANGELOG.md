# Changelog

## Unreleased

- Optional "Buy me a coffee" button at the bottom of the sidebar, next to the appearance switcher. It opens buymeacoffee.com in your browser.

## 1.0.0

First release.

- Home dashboard: every mounted volume with usage ring, live mount/unmount, Eject; category tiles.
- Full Disk Access onboarding with live detection.
- Fast parallel scanner (~1M files in ~15 s on an Apple Silicon SSD), counting hard links and APFS clones once, never following symlinks or downloading iCloud files; per-volume scan cache.
- Storage Analyzer: category donut, All Files drill-down, Large Files, Recent, Storage Map (sunburst).
- New Files feed grouped by time and source, live via FSEvents, with Quick Look thumbnails.
- Duplicate finder (size → sampled hash → SHA-256) with clone-aware "space freed" and auto-select.
- Junk & cache cleaner with Safe / Review / Advanced tiers and per-drive Trash emptying.
- Move-to-Trash-only removal with confirmation, protected paths and space-freed reporting.
- Light / Dark / System appearance; keyboard shortcuts (Help → Keyboard Shortcuts).
