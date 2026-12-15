# Mihon for Mac

An unofficial, personal fork of [Mihon](https://github.com/mihonapp/mihon) for macOS 14 and later.
The reader and library are written in Swift with SwiftUI, AppKit, Image I/O and Core Graphics.
The app uses the archive library shipped with macOS.

See the [Android feature comparison](ANDROID-FEATURES.md) for migration steps, Mac equivalents and remaining gaps.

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

Pages open one at a time, reading right to left. Choose **Two Pages** for pairs with wide artwork shown alone. Choose **First Page Alone** to realign a volume with a separate cover. Click
the outer thirds of the page to turn, click the middle to hide controls, and double-click
or pinch to zoom.

Use the reading mode menu at the lower left to choose **Paged (left to right)**, **Paged (right to left)**,
**Paged (vertical)**, **Long strip** or **Long strip with gaps**. The horizontal modes support either
one page or a pair. The vertical pager turns one page per gesture. In either strip, scrolling is continuous
and the arrow keys and Space advance three quarters of the window. The remaining overlap keeps your place
in tall panels. The slider and page overview still jump by page.

Mihon prepares the next chapter on the final page and opens it automatically after the
**Auto turn delay** (10 seconds by default). The countdown waits for the bottom of a long strip
or the second half of a split page. Click the countdown to continue immediately, or choose
**Stay** to keep reading. **Reader Settings → General** lets you change the delay or turn off
**Open next chapter automatically**. If **Show chapter transition** is on, Mihon asks before opening.

For online titles, Mihon uses the open source list, a followed series or the extension’s saved
chapter list. Change **Settings → General → Download upcoming chapters** to start earlier or
turn off automatic downloads. Incognito and Downloaded Only skip automatic downloads.

Press **⌘I** to search the chapter sidebar. For a followed title or a title open in Browse,
the cloud icon marks chapters you can download and read. The bookmark beside an online
chapter also appears in the series window. **⌘[** opens the previous chapter at its last
page, even if it still needs to download. **⌘]** opens the next chapter at its first page.

Under **Reader Settings → General → Chapter navigation**, **Skip filtered chapters** is on
by default. It applies the series’ saved filters to navigation, the sidebar and automatic
downloads. The current chapter stays visible. Reading order follows the series’ sort field
from oldest to newest or lowest to highest, even when the chapter list is reversed.
**Skip duplicate chapters** prefers the current translation group when several releases
have the same chapter number. With **Not Downloaded** selected, chapters download when
you open them so they stay in the list until you reach them.

Open the gear at the lower right for **Reading mode**, **General** and **Custom filter**. The pin saves
mode, direction, scale and pairing for the series. Tap zones, border cropping, wide-page handling and
display settings are shared, with separate controls for paged and long-strip reading.

| Shortcut | Action |
| --- | --- |
| ⌘O | Add manga |
| ⌘R | Reload the open chapter, or check watched folders and followed series in the library |
| ⇧⌘L | Remember this series’ layout or return to the default |
| ⌘J | Manage queued downloads |
| ⇧⌘K | Lock Mihon when enabled in General settings |
| ⇧⌘I | Toggle incognito reading |
| ⇧⌘R | Resume the most recent unfinished series |
| ⇧⌘E | Manage extensions |
| ⌘T | Browse page thumbnails and bookmarks |
| ⌘L or Esc | Go to the library / close controls or return to the previous view |
| ← / → | Turn according to reading direction |
| Space / ⇧Space or ↓ / ↑ | Advance / go back, scrolling within a tall page first |
| ⌘] / ⌘[ | Next / previous chapter |
| Home / End | First / last page |
| ⌘G | Jump to a page |
| ⌘B | Toggle a bookmark |
| ⌘I | Chapters and saved pages |
| ⌘1 / ⌘2 / ⌘3 | Two pages / single page / long strip |
| ⌘4 / ⌘5 | Paged vertically / long strip with gaps |
| ⇧⌘D / ⇧⌘P | Reverse direction / shift pairing |
| ⌘= / ⌘− / ⌘0 | Zoom in / out / reset |
| ⇧⌘H / ⌃⌘F | Hide controls / toggle full screen |
| ⌘, / ⌘/ | Settings / keyboard shortcuts |

## Library and downloads

Use the **Collections** menu in the Library toolbar to switch between populated collections.
Choose **More → Show collections** to pick which ones appear. **More** also has shortcuts
to the download queue, statistics, catalogs and extension stores.

Right-click a cover to assign categories or mark it read. Set a folder check interval in
Settings to discover new chapters while the app is running. **Catalogs** accepts HTTPS links
to public OPDS 1 catalogs and supported book files. No sources are bundled. Use content
you have permission to read. For manual tracking, open a followed series and choose **Tracking**.

Select **Follow** on an extension title to save it without downloading chapters. Its cover stays
available offline once loaded. Use the library view switcher for a grid or list and Display Options
to change cover size. Open a followed title from Library
to add notes and categories, check new releases or change sources. Chapter actions apply to selected
rows or to all filtered results when there is no selection. Use **Settings → General** to queue
upcoming chapters while reading. Right-click a completed download to export a CBZ.

Use the pin button or ⇧⌘L in the reader to keep a separate layout, direction,
pairing and scale. Disable it to return to your defaults. Incognito reading preserves the previous
reading position and history. It still saves explicit bookmarks and downloaded files.

## Extensions

Open **Extensions** with ⇧⌘E. Select **Download & Enable Extensions** if prompted. Mihon verifies
the 330 MB [Suwayomi Server v2.4.2373](https://github.com/Suwayomi/Suwayomi-Server/releases/tag/v2.4.2373)
download and extracts its helper and private Java runtime. The native reader works independently.
The helper listens on this Mac only, requires per-launch authentication and stops on normal quit.

1. In **Browse → Extensions**, open **⋮ → Extension stores**. Click **+ Add**, choose **Use Keiyoushi**
   or paste a trusted HTTPS store index, then click **Add**. Mihon and Tachiyomi store links
   open the same dialog for review.
2. Click a store card to browse its extensions. **All Extensions** clears the store filter.
   Search by name or choose **⋮ → Filter** for languages. Click the download arrow and confirm
   **Install**. The menu also lets you refresh the list or install compatible local APK and JAR files.
3. After installation, select a source in **Sources** or choose **Open** on the installed extension.
   For multilingual extensions, choose the language from the **Open** menu. Open a title and choose **Read**
   to open the first unread chapter or **Resume** to pick up where you left off. The reader opens
   when your starting page is ready and saves the remaining pages while you read. Choose a chapter’s
   download button to save it for later.
4. Reopen downloaded chapters from Library even without the helper or a network connection.

Use the filter button beside chapter search to change **Filter**, **Sort** and **Display**.
Choices are saved for this manga. **Use as Default** applies them to other manga without
custom settings, except for the translation group. **Reset to Default** clears this manga’s
custom settings. Press ⌘R to refresh older followed titles for new chapter numbers and dates.

Use the download menu next to the filter button to save the next 1, 5, 10 or 25 unread
chapters, or choose unread, bookmarked or all chapters. Downloads respect your filters
and selection and follow the source’s reading order regardless of the displayed sort.
Saved and queued chapters are skipped. Use **Actions** to select all, invert your selection,
change read marks or add and remove bookmarks.

Under **Settings → Extensions**, select the Safe, Mixed and 18+ labels you want to browse.
New installations show Safe by default. Installed packages stay listed for maintenance even
when their sources are hidden. These labels come from extension authors and can be incomplete.
Use **Hide entries already in library** to filter followed titles out of catalogs and global
search. Source migration still shows all matches.

Extensions execute third-party code with your account’s permissions. Only use repositories
and files you trust. Adding a repository lists its extensions without installing them.
Prefer repository packages when available.
Some APK conversions, Android-only features and sources requiring a browser challenge may
fail. If a catalog won't load, use **Retry** or **Open Website** when available. The website opens
inside Mihon and uses its own session. Reading there doesn't add chapters to the offline library.
Click **Reload Chapter** on an unavailable page or in the reader toolbar, or press ⌘R.
Mihon keeps your place, checks the files on your Mac and retries missing pages from the
source. Turn off Downloaded Only to allow online retries.
The JSON library backup excludes extension packages and the helper database.

Library data and downloads live in `~/Library/Application Support/MihonMac/`. **File → Back Up Library**
saves paths, history, bookmarks, categories and reading settings as JSON. Back up the actual
books separately. Restore replaces library data and expects the original paths. This format
is specific to the Mac version. **Settings → General** offers seven rolling daily backups in the
app’s Daily Backups folder. These are local copies. Keep a separate backup for recovery after a disk failure.

**File → Import Android Backup** merges a .tachibk backup into your current library. Install matching
extensions and press ⌘R to reconnect the imported series. See the [feature comparison](ANDROID-FEATURES.md)
for the list of imported fields.

## Credits

Based on Mihon, copyright 2015 Javier Tomás and 2024 Mihon Open Source Project.
The app icon uses the original Mihon logo. Distributed under the [Apache License 2.0](LICENSE).
