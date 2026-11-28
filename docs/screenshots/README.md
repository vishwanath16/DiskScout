# Screenshots

The main README and the website (`website/`) use these images:

| File | Screen | Used by |
|---|---|---|
| `home.png` | Home | README, website |
| `storage-map.png` | Analyzer → Map | README, website |
| `new-files.png` | New Files | README, website |
| `analyzer.png` | Analyzer → Overview | website |
| `duplicates.png` | Duplicates | website |
| `junk.png` | Junk | website |

These images are public, so they're taken on a demo drive full of fake files, never on real data.

## Retaking them

1. **Create the demo drive:**
   ```sh
   scripts/make-demo-volume.sh
   ```
   This mounts "Media Drive", a 16 GB disk image with about 9 GB of fake photos, videos, duplicates, and a fake home folder at `Users/alex` with recent downloads, screenshots, WhatsApp media, caches and Xcode junk. The content is written by `scripts/demo-content.swift`. The file dates are set relative to now, so make the drive just before taking screenshots.

2. **Build Debug and turn on disk images:**
   ```sh
   scripts/build.sh
   defaults write com.diskscout.DiskScout showDiskImages -bool true
   ```

3. **Open each screen.** `DISKSCOUT_DEMO_HOME` makes New Files and Junk read the fake home folder instead of yours. Use it for every screen.
   ```sh
   D="DISKSCOUT_DEMO_HOME=/Volumes/Media Drive/Users/alex"
   open --env DISKSCOUT_OPEN=newFiles --env "$D" build/DiskScout.app
   open --env "DISKSCOUT_OPEN=Media Drive" --env DISKSCOUT_TAB=overview --env DISKSCOUT_SCAN=1 --env "$D" build/DiskScout.app
   open --env "DISKSCOUT_OPEN=Media Drive" --env DISKSCOUT_TAB=map --env "$D" build/DiskScout.app
   open --env DISKSCOUT_OPEN=duplicates --env "DISKSCOUT_DUPES_VOLUME=Media Drive" --env DISKSCOUT_DUPES_RUN=1 --env DISKSCOUT_DUPES_SELECT=newest --env "$D" build/DiskScout.app
   open --env DISKSCOUT_OPEN=junk --env DISKSCOUT_JUNK_SCAN=1 --env DISKSCOUT_JUNK_EXPAND=1 --env "$D" build/DiskScout.app
   open --env "$D" build/DiskScout.app   # Home
   ```
   Quit DiskScout between screens.

4. **Capture the window without its shadow.** Press ⇧⌘4, then Space, then ⌥-click the window. Or run `screencapture -o -l <window id>`. The website frames the images at 1180 × 760, which is the app's default window size.

5. **Clean up:**
   ```sh
   defaults delete com.diskscout.DiskScout showDiskImages
   diskutil eject "/Volumes/Media Drive" && rm ~/Downloads/DiskScout-Demo.sparseimage
   ```

The Home screen still shows your real drives, their names and sizes, and the category totals of your Mac's own disk. Check it before publishing.
