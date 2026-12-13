# Mihon for Mac

An unofficial, personal fork of [Mihon](https://github.com/mihonapp/mihon) for macOS 14 and later.
The reader and library are written in Swift with SwiftUI, AppKit, Image I/O and Core Graphics.
The app uses the archive library shipped with macOS.

## Build and run

With Xcode 15.3 or later selected, run these commands from the repository root.

```sh
swift test
./build-app.sh
open .build/Mihon.app
```

You can also open `Package.swift` in Xcode. The build script creates an ad hoc signed app for
your Mac's architecture. Copy it to Applications to keep it outside the build directory.

## Read

Drag in a CBZ, ZIP, CBR, RAR, CB7, 7Z, PDF, individual image or folder. Images in the same
folder become a chapter. For a series, put chapter folders or archives inside one folder and
add the series folder. Keep local files at their original paths. Encrypted archives and some
RAR variants are unsupported.

Portrait pages open in right-to-left pairs, with the first page on the right. Wide artwork
appears alone. Choose **First Page Alone** to realign a volume with a separate cover. Click
the outer thirds of the page to turn, click the middle to hide controls, and double-click
or pinch to zoom. The reader menu includes scaling and background options.

| Shortcut | Action |
| --- | --- |
| ⌘O | Add manga |
| ⌘R | Scan watched folders |
| ⌘L or Esc | Return to library, or leave distraction-free reading with Esc |
| ← / → | Turn according to reading direction |
| Space / ⇧Space | Next / previous spread |
| ⌘] / ⌘[ | Next / previous chapter |
| Home / End | First / last page |
| ⌘G | Jump to a page |
| ⌘B | Toggle a bookmark |
| ⌘I | Chapters and saved pages |
| ⌘1 / ⌘2 / ⌘3 | Two pages / single page / continuous |
| ⇧⌘D / ⇧⌘P | Reverse direction / shift pairing |
| ⌘= / ⌘− / ⌘0 | Zoom in / out / reset |
| ⇧⌘H / ⌃⌘F | Hide controls / toggle full screen |
| ⌘, / ⌘/ | Settings / keyboard shortcuts |

## Library and downloads

Right-click a cover to assign categories or mark it read. Set a folder check interval in
Settings to discover new chapters while the app is running. **Browse** accepts HTTPS links
to public OPDS 1 catalogs and supported book files. No sources are bundled. Use content
you have permission to read. This version does not run Android extensions or sync external trackers.

Library data and downloads live in `~/Library/Application Support/MihonMac/`. **File → Back Up Library**
saves paths, history, bookmarks, categories and reading settings as JSON. Back up the actual
books separately. Restore replaces library data and expects the original paths. This format
is specific to the Mac version.

## Credits

Based on Mihon, copyright 2015 Javier Tomás and 2024 Mihon Open Source Project.
The app icon uses the original Mihon logo. Distributed under the [Apache License 2.0](LICENSE).
