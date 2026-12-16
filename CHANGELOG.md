# Mihon for Mac

## Unreleased

- Kept unread new chapters in Updates when viewing a manga page (with an indigo new-chapter dot in the chapter list), added seamless infinite scroll in Browse sources, upgraded the Download Queue sheet with cover thumbnails and live reorder/cancel actions (including Cancel All for Manga), added cursor auto-hide during immersive reading, pre-decoded page 1 of streamed adjacent chapters for instant transitions, and added a quick Open Manga button on History entries.
- Clicking any online or local chapter now opens the reader immediately on a black loading screen while pages load in the background (press `Esc` or `< Library` to cancel at any time).
- Visual polish pass verified against live macOS window captures: multi-row wrapping genre tags (`FlowLayout`), vibrant accent progress bars and glowing `Resume` button, softer macOS-native row highlight and balanced titlebar/header in Studio 3-Pane, trailing fade on overflowing category tabs, no duplicate sidebar categories when category tabs are shown, distinct indigo badges for new updates, and mini cover thumbnails in the `⌘K` Quick Switcher.
- Added Long Strip lookahead page prefetching for smoother webtoon scrolling, live page scrubbing preview above the reader slider, `⌘ + Scroll Wheel` smooth zooming, missing chapter gap indicators and reading progress bars on manga pages, direct Check for Updates / Download Unread / Mark All Read / Remove actions in Library context menus, and `⌘1`–`⌘5` shelf navigation shortcuts.
- Added a Quick Switcher (`⌘K`) to jump straight to any manga, shelf, interface style, or library action, added custom cover support and visible personal notes on manga pages, added Share links, expanded Reading Statistics with completion percentage and top genres/sources, added single-key reader shortcuts (`J`/`K`, `[`/`]`, `M`, `F`), and removed redundant toolbar/menu/footer options across Reader, Library, More, and Manga pages.
- Removed the separate "Remember layout for this series" pin button and duplicate reading mode dropdown from the reader toolbar, hid the extra dropdown chevron on the `•••` options menu, and made the reader always remember each series' layout automatically.
- Added more Android Mihon features and performance optimizations: delete downloaded chapters (individually, in bulk, or automatically after reading / marking as read), Smart Update filters (skip unread, not started, or completed series), default category when adding to Library, mark duplicate chapter releases as read, Updates multi-select and Download All New, Last Used Source and In-Library badges in Browse and Global Search, Search Globally from Library, and a Storage & Cache manager. Removed main-thread disk lookups during page turns, cover display, and chapter filtering.
- Added three switchable interface styles—Floating Glass (sidebar), Floating Dock (full-width with bottom Liquid Glass dock and 2-column manga split) and Studio 3-Pane (slim icon rail, library list and live chapter pane)—under Settings → General, Library Settings → Display, More and the Library menu, and optimized library sorting and view code for faster rendering.
- Added Android Mihon Library features: Filter/Sort/Display popover (Downloaded, Unread, Started, Bookmarked, Completed filters; 7 sort modes including Random; Compact, Comfortable, Cover-only and List display modes; overlay badge toggles), category tabs and category manager (create, rename, reorder, delete), Library multi-select bottom action bar, Open Random Entry, and full-window inline manga pages when opening library entries.
- Separated Library, Updates and History to match Android Mihon: reading an online manga no longer adds it to Library automatically, Updates now shows only newly released chapters for manga in your Library grouped by date, and Add to Library buttons are available in Browse, History, Continue Reading and the reader toolbar.
- Grouped chapters of the same manga together in both Grid and List library views, removed the duplicate Continue Reading banner from Library, added an Android-style local manga chapter page when opening a series, and cleaned up List view icons and progress bars.
- Condensed the Mac interface and redesigned the manga chapter screen to match Android Mihon, with a blurred cover header, author/status/genre metadata, quick action row, clean clickable chapter rows with a single download indicator, multi-select bottom bar, and a floating Start/Resume button.
- Fixed sidebar buttons (Library, Browse, Catalogs and More) not responding when clicked and enlarged click targets for floating reader and extension buttons.
- Redesigned the Mac interface with a native macOS sidebar, unified Liquid Glass toolbar and floating reader controls, hover states, instant cached covers and background library saving for faster scrolling and navigation.
- Paged reading now supports interactive swipe and click-drag page turns with Android’s transition animations (Basic, Page flip, Stack, Cube, Fade and None) in Reader Settings, with smooth animation across chapter transitions and no spinner flash on prefetched pages.
- Switching chapters now works just like the Android app: scroll or turn directly through inline chapter transition pages into the next or previous chapter without a countdown or popup. Upcoming chapters preload as you near the end, missing-chapter gaps show a warning, and you can hide transition pages between adjacent chapters in Reader Settings.
- Older downloads can now find and open the next chapter. The reader tells you when you’re on the latest chapter and lets you check again.
- The next chapter opens automatically after the final page or the bottom of a long strip. Click the countdown to open it now, or choose Stay to keep reading.
- Click Reload Chapter on an unavailable page or in the reader toolbar, or press ⌘R. Mihon retries missing pages without losing your place.
- Open, search and bookmark online chapters from the reader sidebar. Going back can now download a previous chapter and open its last page.
- Follow your saved chapter filters and sort order while reading and downloading ahead. Reader Settings lets you skip duplicate releases and stay with the same translation group when possible.

- Inverted horizontal and vertical scrolling for page turns, zoomed pages and long strips, with or without Natural Scrolling.

- Save chapter filters, sorting and display choices for each manga, or use them as defaults. See chapter numbers, upload dates and your place in a chapter. Android backups now bring over chapter numbers, dates and translation groups.
- Download the next 1, 5, 10 or 25 unread chapters, all unread chapters or your bookmarks. Select all chapters, invert a selection or remove several bookmarks at once.

- Library, Updates and History now show the same manga covers and share your grid, list and cover size choices. Downloaded manga keep their covers offline. Older downloads can recover missing covers from the extension helper.

- Mihon loads the next chapter when you reach the last page. Keep turning pages or scroll down again at the bottom of a long strip to continue. Change when online chapters download in General settings.

- See manga covers in Browse, Following, search and chapter details. Followed covers stay available offline. Change cover size or switch to a list in the library.
- Start or resume a series above its chapter list, and see a preview beside each downloaded chapter.

- Start an online chapter as soon as your first or saved page is ready. The remaining pages download while you read.

- Read one page at a time by default, with smooth turns in your reading direction. Two Pages is still available in the reader.

- Select Safe, Mixed and 18+ extension labels separately, and choose whether to filter installed sources. New installations still show Safe sources by default.

- Hide titles you already follow when browsing or searching sources. Switch the filter off to reveal the same results instantly.

- History now groups the latest chapter per series by day. Clear a single chapter, a series or all history while keeping progress and bookmarks.

- Read in five modes, including vertical page turns, a seamless long strip and a long strip with adjustable gaps.
- Use the reader’s gear to change click zones, crop margins, split or rotate wide pages, move the page slider to the side and customize colors.
- Use the arrow keys or Space to scroll through tall panels without skipping the bottom of a page.

- Fixed a blank Extension stores screen. Open Browse → Extensions → ⋮ → Extension stores, then click a store to see its extensions.
- Find Sources, Extensions and Migrate together under Browse, with the download queue, statistics and settings under More.

- Optionally lock Mihon at launch, when the display sleeps, or with ⇧⌘K. Unlock with Touch ID or your Mac password.

- Turn on daily backups in General settings to keep the last seven library snapshots on your Mac.

- Remember layout, direction, first-page pairing and scaling for individual series with the pin button or ⇧⌘L.

- Download up to five chapters ahead while reading followed series. Open Downloads with ⌘J and resume a paused queue when you choose.
- Right-click a complete source download to export a CBZ file.

- Open Tracking on a followed series to connect an account, link a title and update your chapter, status or score.

- Import followed series, categories, notes, chapter bookmarks and reading progress from Android .tachibk backups. Refresh with the matching extension installed to reconnect.

- Use ⇧⌘I for incognito reading. See reading time and library totals or clear history in the sidebar’s Settings menu.
- Adjust brightness, turn on grayscale or inverted colors, skip finished chapters and use a page as a chapter cover. Right-click a page to share it.

- Pin sources, search across visible sources and change the source for a followed series. Notes, categories and uniquely matched chapter marks move with it.

- Follow a series without downloading it. Check for new chapters with ⌘R or set a schedule while Mihon is open.
- Add notes and categories, filter chapters by reading status or translation group, and bookmark or mark several chapters at once.
- Queue chapters for offline reading, pause, reorder and retry downloads, or download new releases automatically for a series.

- See source logos in the extension catalog and your installed sources.
- Open an installed extension directly or choose its language from the Open menu.
- Retry a source that won’t load, or open its website inside Mihon for sites that need a browser.
- Click a repository to browse its extensions. Choose All Extensions to see every repository again.
- Collections and sources appear when they have content. Choose which collections to show, open catalogs and manage repositories from the sidebar’s Settings menu.
- Clear filters when a search finds nothing, or retry a chapter list that didn’t load.
- Add the Keiyoushi repository with one click in Extensions → Repositories.

## 0.2.0

- Resume recent series from the library, browse page thumbnails and use compact reading controls.
- Add trusted extension repositories, manage compatible sources and save chapters for offline reading.

## 0.1.0

- Open comic archives, PDFs and image folders from Finder, or drop them into the library.
- Read two pages side by side by default. Wide artwork fills a spread on its own.
- Switch reading direction, page pairing, single-page view or continuous scrolling.
- Turn pages, zoom, jump between chapters and bookmark pages from the keyboard.
- Organize chapters with favorites and categories, resume reading and check folders for new chapters.
- Browse OPDS catalogs, download books for offline reading and back up the library.
