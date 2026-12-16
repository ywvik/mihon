import SwiftUI

@main
struct MihonApp: App {
    @State private var model = LibraryModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Mihon", id: "library") {
            Group {
                if model.privacy.locked { LockedLibrary(privacy: model.privacy) }
                else { RootView(model: model) }
            }
            .frame(minWidth: 760, minHeight: 510)
            .onAppear {
                delegate.model = model
                NSApp.setActivationPolicy(.regular)
                NSApp.activate()
                model.refreshIfDue()
            }
            .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in
                model.refreshIfDue()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in
                model.privacy.lock()
            }
            .onChange(of: model.privacy.locked) {
                if model.privacy.locked { model.autoplay = false }
            }
            .onOpenURL { url in
                guard !model.privacy.locked else { return }
                if url.isFileURL { model.add([url]) }
                else if let address = try? ExtensionStore.address(url.absoluteString) {
                    model.close()
                    model.shelf = .extensions
                    model.extensions.manageStores(address: address)
                }
            }
            .preferredColorScheme(model.scheme)
        }
        .defaultSize(width: 1180, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            if !model.privacy.locked { ReaderCommands(model: model) }
        }

        Settings {
            if model.privacy.locked { LockedLibrary(privacy: model.privacy).frame(width: 460, height: 320) }
            else { SettingsView(model: model).preferredColorScheme(model.scheme) }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: LibraryModel?
    func applicationWillTerminate(_ notification: Notification) {
        model?.pauseDownloads()
        model?.extensions.stop()
        model?.save()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension LibraryModel {
    var scheme: ColorScheme? {
        switch library.preferences.appearance {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if openingChapter != nil && active == nil && event.keyCode == 53 &&
            NSApp.keyWindow == NSApp.mainWindow && NSApp.keyWindow?.attachedSheet == nil {
            cancelOpening()
            return true
        }
        guard active != nil, NSApp.keyWindow == NSApp.mainWindow, NSApp.keyWindow?.attachedSheet == nil,
              !(NSApp.keyWindow?.firstResponder is NSTextView) else { return false }
        let modifiers = event.modifierFlags.intersection([.control, .command, .option, .shift])
        // The File menu can retain the library’s disabled shortcut until it next opens.
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "r" {
            if !event.isARepeat { reloadChapter() }
            return true
        }
        guard modifiers.subtracting(.shift).isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123, 124:
            arrow(right: event.keyCode == 124, skipChapter: shift)
        case 49: advance(shift ? -1 : 1)
        case 126, 116: advance(-1)
        case 125, 121: advance(1)
        case 115: go(0)
        case 119: go((document?.pages.count ?? 1) - 1)
        case 53:
            if immersive { immersive = false } else { close() }
        default:
            guard !shift, let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
            switch chars {
            case "j": advance(1)
            case "k": advance(-1)
            case "[": chapter(-1)
            case "]": chapter(1)
            case "m": bookmark(page)
            case "f": immersive.toggle()
            default: return false
            }
        }
        return true
    }
}

struct ReaderCommands: Commands {
    @Bindable var model: LibraryModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Quick Switcher…") { model.showQuickSwitcher = true }.keyboardShortcut("k")
            Button("Extensions…") { model.close(); model.openExtensions() }.keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Add Manga…") { model.choose() }.keyboardShortcut("o")
            Button("Back to Library") {
                model.close()
                model.shelf = .library
                model.selectedSeries = nil
                model.selectedFollowedKey = nil
                model.query = ""
            }.keyboardShortcut("l")
            Button("Continue Reading") {
                if let recent = model.recentSeries.first { model.open(recent.id) }
            }.keyboardShortcut("r", modifiers: [.shift, .command]).disabled(model.recentSeries.isEmpty)
            if model.active != nil {
                Button("Reload Chapter") { model.reloadChapter() }
                    .keyboardShortcut("r").disabled(!model.canReloadChapter)
            } else {
                Button("Check for New Chapters") { model.checkUpdates() }
                    .keyboardShortcut("r").disabled(!model.canCheck)
            }
            Divider()
            Toggle("Incognito Reading", isOn: $model.incognito).keyboardShortcut("i", modifiers: [.command, .shift])
            if model.privacy.enabled {
                Button("Lock Mihon") { model.privacy.lock() }.keyboardShortcut("k", modifiers: [.shift, .command])
            }
            Button("Downloads…") { model.showDownloads = true }
                .keyboardShortcut("j").disabled(model.library.queue?.isEmpty != false)
            Button("Back Up Library…") { model.backup() }
            Button("Restore Library…") { model.restore() }
            Button("Import Android Backup…") { model.importAndroidBackup() }.disabled(model.importing)
        }
        CommandMenu("Navigate") {
            let destinations: [(Shelf, String, KeyEquivalent)] = [
                (.library, "Library", "1"),
                (.updates, "Updates", "2"),
                (.history, "History", "3"),
                (.extensions, "Browse", "4"),
                (.more, "More", "5"),
            ]
            ForEach(destinations, id: \.0) { shelf, label, key in
                Button(label) { model.navigate(to: shelf) }
                    .keyboardShortcut(key)
            }
            .disabled(model.active != nil)
        }
        CommandMenu("Reader") {
            Group {
                Button("Advance") { model.advance(1) }.keyboardShortcut(.space, modifiers: [])
                Button("Go Back") { model.advance(-1) }.keyboardShortcut(.space, modifiers: .shift)
                Button("Next Chapter") { model.chapter(1) }.keyboardShortcut("]")
                Button("Previous Chapter") { model.chapter(-1) }.keyboardShortcut("[")
                Button("Page Overview") { model.showPages = true }.keyboardShortcut("t")
                Button("Go to Page…") { model.jump = true }.keyboardShortcut("g")
                Button("Toggle Bookmark") { model.bookmark(model.page) }.keyboardShortcut("b")
                Button("Show Chapters") { model.showChapters.toggle() }.keyboardShortcut("i")
                Divider()
                ForEach(Array(Layout.allCases.enumerated()), id: \.offset) { index, layout in
                    Button(layout.title) { model.readerLayout.select(layout) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                Button("Reverse Direction") { model.readerLayout.rtl.toggle() }
                    .disabled(!model.readerLayout.layout.isHorizontal)
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Shift Page Pairing") { model.readerLayout.soloCover.toggle() }.keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Zoom In") { model.magnify(1.2) }.keyboardShortcut("=")
                Button("Zoom Out") { model.magnify(1 / 1.2) }.keyboardShortcut("-")
                Button("Reset Zoom") { model.zoom = 1 }.keyboardShortcut("0")
                Button("Hide or Show Controls") { model.immersive.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
            }
            .disabled(model.active == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.showHelp = true }.keyboardShortcut("/", modifiers: .command)
        }
    }
}

struct RootView: View {
    @Bindable var model: LibraryModel
    @State private var monitor: Any?
    @State private var dragging = false

    var body: some View {
        ZStack {
            if let book = model.document, let item = model.current {
                ReaderView(model: model, item: item, document: book)
                    .id(model.readerSession)
            } else if let opening = model.openingChapter {
                ReaderLoadingView(model: model, opening: opening)
            } else {
                LibraryView(model: model)
            }
            if (model.loading && model.openingChapter == nil) || model.importing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    if model.waitingForChapter != nil {
                        Text("Opening chapter…")
                        Button("Cancel") { model.cancelChapterWait() }
                            .controlSize(.small)
                    } else {
                        Text(model.loading ? "Opening manga…" : "Scanning library…")
                        if model.loading {
                            Button("Cancel") { model.close() }
                                .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .liquidGlass(in: Capsule())
            }
            if dragging {
                RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, style: .init(lineWidth: 4, dash: [10]))
                    .padding().allowsHitTesting(false)
            }
        }
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                model.handleKey(event) ? nil : event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            model.save()
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            model.add(files)
            return !files.isEmpty
        } isTargeted: { dragging = $0 }
        .alert("Mihon", isPresented: Binding(get: { model.error != nil }, set: { _ in model.error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .sheet(isPresented: $model.showDownloads) { DownloadList(model: model) }
        .sheet(isPresented: $model.showStorage) { StorageSheet(model: model) }
        .sheet(isPresented: $model.showQuickSwitcher) { QuickSwitcherSheet(model: model) }
        .sheet(isPresented: $model.showHelp) { ShortcutView() }
    }
}

struct ReaderLoadingView: View {
    @Bindable var model: LibraryModel
    let opening: OpeningChapter

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                Text(model.extensions.work ?? "Loading chapter…")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .environment(\.colorScheme, .dark)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(opening.title)
        .navigationSubtitle(opening.series)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.cancelOpening() } label: { Label("Library", systemImage: "chevron.backward") }
                    .help("Back to library (Esc)")
            }
        }
    }
}

struct ShortcutView: View {
    @Environment(\.dismiss) var dismiss
    private let shortcuts = [
        ("Quick switcher", "⌘ K"), ("Switch shelf (Library–More)", "⌘ 1 – 5"), ("Downloads", "⌘ J"), ("Toggle incognito reading", "⇧ ⌘ I"), ("Add manga or folders", "⌘ O"), ("Extensions", "⇧ ⌘ E"), ("Back to library", "⌘ L"), ("Continue reading", "⇧ ⌘ R"), ("Reload chapter or check library for updates", "⌘ R"),
        ("Turn in reading direction", "←  /  →"), ("Advance or go back", "↓ / ↑ · J / K · Space / ⇧ Space"),
        ("Next or previous chapter", "]  /  [  ·  ⌘ ]  /  ⌘ ["), ("First or last page", "Home  /  End"),
        ("Page overview", "⌘ T"), ("Go to page", "⌘ G"), ("Toggle bookmark", "M  /  ⌘ B"), ("Chapters and bookmarks", "⌘ I"),
        ("Two pages, single, long strip", "⌘ 1  /  2  /  3"), ("Vertical pages, strip with gaps", "⌘ 4  /  5"), ("Reverse reading direction", "⇧ ⌘ D"),
        ("Shift page pairing", "⇧ ⌘ P"), ("Zoom in, out, reset", "⌘ Scroll · ⌘ = / − / 0"),
        ("Hide controls", "F  /  ⇧ ⌘ H"), ("Full screen", "⌃ ⌘ F"), ("Keyboard shortcuts", "⌘ /"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcuts").font(.title2.bold())
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(shortcuts, id: \.0) { row in
                        HStack {
                            Text(row.0)
                            Spacer()
                            Text(row.1).font(.system(.body, design: .rounded).weight(.semibold))
                        }
                    }
                }.padding(.trailing, 10)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 450, height: 465)
    }
}

struct SettingsView: View {
    @Bindable var model: LibraryModel
    var body: some View {
        TabView {
            Form {
                Section("General") {
                    Picker("Appearance", selection: $model.library.preferences.appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Interface style", selection: $model.library.displayOptions.interfaceStyle) {
                        ForEach(InterfaceStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if !model.categories.isEmpty {
                        Picker("Default category", selection: Binding(
                            get: { model.library.preferences.defaultCategory ?? "" },
                            set: { model.library.preferences.defaultCategory = $0.isEmpty ? nil : $0 }
                        )) {
                            Text("None").tag("")
                            ForEach(model.categories, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    Picker("Check library while Mihon is open", selection: $model.library.preferences.checkHours) {
                        Text("Manually").tag(0)
                        Text("Hourly").tag(1)
                        Text("Every 6 hours").tag(6)
                        Text("Daily").tag(24)
                    }
                    Toggle("Smart update: skip entries with unread chapters", isOn: Binding(
                        get: { model.library.preferences.skipUpdateWithUnread == true },
                        set: { model.library.preferences.skipUpdateWithUnread = $0 }
                    ))
                    Toggle("Smart update: skip entries not started", isOn: Binding(
                        get: { model.library.preferences.skipUpdateNotStarted == true },
                        set: { model.library.preferences.skipUpdateNotStarted = $0 }
                    ))
                    Toggle("Smart update: skip completed series", isOn: Binding(
                        get: { model.library.preferences.skipUpdateCompleted == true },
                        set: { model.library.preferences.skipUpdateCompleted = $0 }
                    ))
                }
                Section("Downloads & Storage") {
                    Picker("Download upcoming chapters", selection: $model.library.preferences.downloadAhead) {
                        Text("Off").tag(Int?.some(0))
                        Text("Near end of chapter").tag(Int?.none)
                        Text("1 chapter ahead").tag(Int?.some(1))
                        Text("2 chapters ahead").tag(Int?.some(2))
                        Text("5 chapters ahead").tag(Int?.some(5))
                    }
                    Toggle("Delete downloaded chapter after reading", isOn: Binding(
                        get: { model.library.preferences.removeAfterRead == true },
                        set: { model.library.preferences.removeAfterRead = $0 }
                    ))
                    Toggle("Delete downloaded chapter when marked as read", isOn: Binding(
                        get: { model.library.preferences.removeAfterMarkedRead == true },
                        set: { model.library.preferences.removeAfterMarkedRead = $0 }
                    ))
                    Button("Manage Storage & Cache…") { model.showStorage = true }
                }
                Section("Privacy & Backups") {
                    Toggle("Lock Mihon at launch and when the display sleeps", isOn: Binding(
                        get: { model.privacy.enabled }, set: { model.privacy.setEnabled($0) }
                    ))
                    if let message = model.privacy.message { Text(message).foregroundStyle(.orange) }
                    if model.privacy.enabled {
                        Text("Unlock with Touch ID or your Mac login password. Files and backups stay accessible in Finder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Back up the library daily", isOn: Binding(
                        get: { model.library.preferences.dailyBackups == true },
                        set: { model.library.preferences.dailyBackups = $0; model.backupIfDue() }
                    ))
                    if model.library.preferences.dailyBackups == true {
                        Text("Keeps seven local backups while Mihon is open. Books and extensions are excluded.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if FileManager.default.fileExists(atPath: model.backups.path) {
                        Button("Show Daily Backups in Finder") { NSWorkspace.shared.open(model.backups) }
                    }
                    ForEach(model.library.folders, id: \.self) { folder in
                        HStack {
                            Text(folder.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Stop Watching") { model.library.folders.removeAll { $0 == folder } }
                        }
                    }
                }
            }.formStyle(.grouped).tabItem { Label("General", systemImage: "gearshape") }
            ReaderPreferencesView(model: model, layout: $model.library.preferences.defaultLayout)
                .tabItem { Label("Reader", systemImage: "book") }
            ExtensionSettings(model: model)
                .tabItem { Label("Extensions", systemImage: "puzzlepiece.extension") }
        }.frame(width: 520, height: 420)
    }
}

private struct ExtensionSettings: View {
    @Bindable var model: LibraryModel
    @AppStorage(ContentFilter.key) private var contentFilter = ContentFilter.initial
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Sources") {
                Toggle("Hide entries already in library", isOn: $model.library.hideFollowed)
                Button("Extension Stores…") {
                    model.close()
                    model.shelf = .extensions
                    model.extensions.manageStores()
                    dismiss()
                }
            }
            Section {
                ContentFilterPicker(filter: $contentFilter)
            }
            Section {
                LabeledContent("Suwayomi", value: ExtensionRuntime.version)
                if model.extensions.api != nil {
                    Button("Stop Helper") { model.extensions.stop() }.disabled(model.extensions.busy)
                }
                Link("View source and license", destination: URL(string: "https://github.com/Suwayomi/Suwayomi-Server")!)
            } header: { Text("Extension Helper") } footer: {
                Text("The helper runs locally when you use extensions. Offline reading works without it.")
            }
        }.formStyle(.grouped)
    }
}
