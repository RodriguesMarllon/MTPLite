# MTP Lite

A lean native macOS app to browse and transfer files to/from a Nintendo Switch (and other MTP devices) over MTP. macOS has no built-in MTP support — Finder simply won't show these devices — and the existing cross-platform options felt heavier than they needed to be for this one workflow, so this is a from-scratch Swift/SwiftUI alternative.

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.10%2B-orange?logo=swift)
![License](https://img.shields.io/badge/license-MIT-blue)

---

## Features

- **Connect** to any MTP device over USB (tested against a Nintendo Switch running [DBI](https://github.com/rashevskyv/dbi)'s MTP responder)
- **Browse** folders with breadcrumb navigation
- **Storage picker** — switch between the device's storages (SD Card, NAND, installed games, saves, etc.) without reconnecting
- **Download** files to `~/Downloads`, with per-file progress
- **Upload** a single file or an entire folder recursively (creates the folder structure on the device), with aggregated byte-based progress. Automatically skips macOS metadata junk (`.DS_Store`, `._*`) that devices typically reject
- **Move** files/folders between directories on the device (cut → navigate → paste)
- **Copy folder tree** — copies a `tree`-style ASCII listing of the current folder to the clipboard
- **Disconnect** — cleanly resets all UI state (connection, transfers, errors)

---

## Install

### Option A — Build from source

```bash
# Requires Xcode 15+ (Swift 5.10+) and libmtp:
brew install libmtp

git clone https://github.com/RodriguesMarllon/MTPLite.git
cd MTPLite
make run          # builds Release, installs to ~/Applications, and opens
```

Other make targets:

```
make build        # build only (Release, via swift build -c release)
make install      # build + copy to ~/Applications/MTPLite.app
make run          # install + open
make test         # run the test suite
make clean        # remove build artifacts and ~/Applications/MTPLite.app
```

Once installed to `~/Applications`, the app is discoverable via Spotlight (⌘Space → "MTPLite").

---

## Why

MTP support on macOS is close to nonexistent, and the one popular cross-platform GUI option (OpenMTP) didn't quite fit this specific workflow (developing and testing homebrew for the Switch). MTP Lite is intentionally narrow in scope: one window, one device at a time, the handful of operations that workflow actually needs.

---

## A note on the DBI MTP responder

If you're working against [DBI](https://github.com/rashevskyv/dbi) on a Switch, its MTP responder has a notable quirk worth knowing if you're extending this code: it does **not** implement per-folder listing — `LIBMTP_Get_Files_And_Folders` always returns empty, for any parent id tried. Only the global, flat file listing (`LIBMTP_Get_Filelisting_With_Callback`) works, and folders never appear as entries in it — they only exist implicitly as some file's `parent_id`. MTP Lite works around this by caching the global listing once per connection and resolving each unknown parent folder recursively via `LIBMTP_Get_Filemetadata`, walking up until it hits the storage id itself (the real root on this device — not the usual `0xFFFFFFFF`). See `MTPCore/MTPSession.swift` for the implementation.

---

## Requirements

- macOS 13 Ventura or later
- [libmtp](https://libmtp.sourceforge.io/) (`brew install libmtp`)
- Xcode 15+ / Swift 5.10+ (build from source only)

---

## License

MIT — see [LICENSE](LICENSE).
